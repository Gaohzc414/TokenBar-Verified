"""Read-only independent cross-check for the local v1/v1.1 data (Python 3.14+)."""
import datetime as dt
import sys, json, sqlite3
from collections import Counter
from pathlib import Path
from compression import zstd
H=Path.home()
def ts(t): return dt.datetime.fromisoformat(t).timestamp()
cache=json.loads((H/'Library/Application Support/TokenBar/cache.json').read_bytes())['files']
def legacy(r):
    u=r['u']
    return (978307200+r['t'],u['i']+u['o']+u['w']+u['h'],u['r'])
def vec(x):return tuple(x.get(k,0) for k in ('input_tokens','cached_input_tokens','cache_write_input_tokens','output_tokens','reasoning_output_tokens'))
def use(stamp,L):return (ts(stamp),L[0]-L[1]+L[3],L[1])
def insert(D,k,v):
    if k not in D or v[0]<D[k][0]:D[k]=v

old={}
for f in cache.values():
    for r in f["records"]:
        insert(old,(r['p'],r['s'] if r['l'] else '',r['k']),legacy(r))
# Independently count only the detailed responses in new-format streams. For
# mixed historic streams detect any unpaired snapshots before accepting totals.
details={};snapshots={};cc={};g={};summ={};parents={};unpaired=[]
c=Counter(); mirrorKeys=set()
for path,f in sorted(cache.items()):
    if f['provider']=='antigravity':continue
    p=Path(path)
    if not p.exists():p=Path(path+'.zst')
    if not p.exists():
        for r in f['records']:
            insert(snapshots,(r['s'],r['k']),legacy(r))
            c['cacheOnly']+=1
        continue
    usage=[];observed={};thread=None;parent=None
    with (zstd.open(p,'rb') if p.suffix=='.zst' else p.open('rb')) as stream:
        for i,line in enumerate(stream):
            if f['provider']=='claude-code':
                if b'"usage"' not in line: continue
                x=json.loads(line)
                if x.get('type')!='assistant':continue
                m=x['message'];u=m.get('usage')
                if not u or m.get('model')=='<synthetic>':continue
                cc[m['id'],x.get('requestId')]=(ts(x['timestamp']),u['input_tokens']+u['output_tokens']+u.get('cache_creation_input_tokens',0),u.get('cache_read_input_tokens',0))
                continue
            if not any(k in line[:240] for k in (b'"session_meta"',b'"token_count"',b'"token_usage_record"',b'"raw_response_completed"')):continue
            x=json.loads(line);q=x['payload'];t=x['type'];st=x['timestamp']
            if t=='session_meta' and not thread:
                thread=q.get('id') or q.get('session_id')
                parent=q.get('parent_thread_id')
            elif t=='token_usage_record':
                L=vec(q['usage']);rid=q['response_id']
                if rid in ('','resp_0'):rid=(path,i)
                insert(details,rid,use(st,L));usage.append(L)
            elif t=='event_msg' and q.get('type')=='raw_response_completed' and q.get('guardian'):
                insert(g,q['response_id'],use(st,vec(q['token_usage'])))
            elif t=='event_msg' and q.get('type')=='token_count' and q.get('info'):
                u=q['info'];T=vec(u['total_token_usage']);L=vec(u['last_token_usage'])
                if any(L):insert(observed,(T,L),use(st,L))
    if usage:
        for (T,L),v in observed.items():
            if L not in usage:unpaired.append((parent,T,L,v))
            else:mirrorKeys.add((thread,(T,L)))
            if parent:parents[parent,T,L]=1
    else:
        for k,v in observed.items():insert(snapshots,(thread,k),v)
print("old snapshots also covered in rich files",[(snapshots[k][1:]) for k in mirrorKeys.intersection(snapshots)])
snapshots={k:v for k,v in snapshots.items() if k not in mirrorKeys}
assert all(p and (p,t,l) in parents for p,t,l,_ in unpaired)
print('restored/snapshot mirrors',c['cacheOnly'],len(unpaired),sum(v[1] for *_,v in unpaired))
print('response/guardian/additional',len(details),len(g),len(set(g)-set(details)))
for k in g:details.setdefault(k,g[k])
# Compare both independent protobuf tables by response identifier, without reading message bodies.
def parse(buf):
    buf=memoryview(buf);i=0;result={}
    def var():
        nonlocal i
        v=0
        for j in range(0,70,7):
            b=buf[i];i+=1;v|=(b&127)<<j
            if b<128:return v
        raise ValueError
    while i<len(buf):
        tag=var();field=tag>>3;typ=tag&7
        if typ==0:v=var()
        elif typ==2:
            n=var();v=buf[i:i+n];i+=n
        elif typ in (1,5):i+=8 if typ==1 else 4;continue
        else:raise ValueError
        result[field]=v
    return result
def fromfield(m,k):return parse(m.get(k,b''))
def agval(u):return u.get(2,0)+u.get(3,0)+u.get(4,0),u.get(5,0)
gen={};steps={}
for d in ['antigravity','antigravity-cli','antigravity-ide']:
    for p in (H/'.gemini'/d/'conversations').glob('*.db'):
        wal=Path(str(p)+'-wal')
        if wal.exists() and wal.stat().st_size:raise RuntimeError('Active WAL; retry after stable checkpoint')
        db=sqlite3.connect(p.as_uri()+'?mode=ro&immutable=1',uri=True)
        for (b,) in db.execute('SELECT metadata FROM steps WHERE metadata IS NOT NULL'):
            s=parse(b);m=fromfield(s,9)
            if not m.get(11):continue
            t=fromfield(s,8) or fromfield(s,1)
            steps[bytes(m[11])]=(t[1]+t.get(2,0)/1e9,*agval(m))
        for (b,) in db.execute('SELECT data FROM gen_metadata'):
            m=fromfield(fromfield(parse(b),1),4)
            if not m.get(11):continue
            gen[bytes(m[11])]=agval(m)
        db.close()
assert all(steps[k][1:]==gen[k] for k in set(steps)&set(gen))
print('steps only, undated',len(set(steps)-set(gen)),len(set(gen)-set(steps)))
ag=list(steps.values())+[(0,*v) for k,v in gen.items() if k not in steps]
providers={'codex':list(details.values())+list(snapshots.values()),'claude-code':list(cc.values()),'antigravity':ag}
for cut in sys.argv[1:]:
    now=ts(cut);start=dt.datetime.fromisoformat(cut).replace(hour=0,minute=0,second=0,microsecond=0).timestamp()
    print(cut)
    for days in [1,7,30,0]:
        lo=start-(days-1)*86400 if days else 0
        prior=sum(r[1] for r in old.values() if lo<=r[0]<=now)
        sums={k:sum(r[1] for r in vs if lo<=r[0]<=now) for k,vs in providers.items()}
        actual=sum(sums.values());reads=sum(r[2] for vs in providers.values() for r in vs if lo<=r[0]<=now)
        print(days,prior,actual,actual-prior,sums,reads)
