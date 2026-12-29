import Foundation

enum Deduplicator {
    private struct Key: Hashable {
        var provider: ProviderID
        var scope: String
        var fingerprint: String
    }

    /// parents：会话 id → 它分叉自的会话 id。
    static func deduplicate(_ records: some Sequence<UsageRecord>, parents: [String: String], threads: [String: String] = [:]) -> [UsageRecord] {
        var roots: [String: String] = [:]
        func root(of session: String) -> String {
            if let known = roots[session] { return known }
            var current = session
            var seen: Set<String> = [session]
            while let parent = parents[current], seen.insert(parent).inserted { current = parent }
            roots[session] = current
            return current
        }

        var guardianIDs = Set<String>()
        var best: [Key: UsageRecord] = [:]
        for record in records {
            if record.provider == .codex && record.evidence == .guardian { guardianIDs.insert(record.dedupKey) }
            let key = Key(provider: record.provider,
                          scope: record.lineageScoped ? root(of: record.sessionID) : "",
                          fingerprint: record.dedupKey)
            if let existing = best[key], !prefers(record, over: existing) { continue }
            best[key] = record
        }
        let selected = best.values.sorted {
            ($0.timestamp, $0.sessionID, $0.dedupKey) < ($1.timestamp, $1.sessionID, $1.dedupKey)
        }
        var result = reconcile(selected, threads: threads)
        for i in result.indices where result[i].provider == .codex && guardianIDs.contains(result[i].dedupKey) {
            result[i].reviewed = true
        }
        return result
    }

    private struct Signature: Hashable {
        let session: String
        let tokens: TokenCounts
        let reasoning: Int
        init(_ row: UsageRecord, session: String? = nil) {
            self.session = session ?? row.sessionID
            tokens = row.tokens
            reasoning = row.reasoning ?? Int(row.dedupKey.split(separator: ",").last ?? "") ?? 0
        }
    }

    // 三种事件经常描述同一次响应。精确响应先按真实 ID 去重，再消费对应的
    // token_count，每个明细只匹配一次。相同用量、不同响应 ID 的两次调用都保留。
    private static func reconcile(_ rows: [UsageRecord], threads: [String: String]) -> [UsageRecord] {
        var counts: [Signature: [Int]] = [:]
        var familyKeys: Set<Key> = []
        var consumed: Set<Int> = []
        var detailed: [Int] = []
        var external: [Int] = []
        for (i, r) in rows.enumerated() where r.provider == .codex {
            if !r.lineageScoped {
                if r.evidence == .guardian { external.append(i) } else { detailed.append(i) }
                continue
            }
            // parent_thread_id 只用于识别带历史累计值的首条快照。
            // 普通兄弟线程不共享去重范围，不能因用量碰巧相同而合并。
            if let parent = threads[r.sessionID] {
                let k = Key(provider: .codex, scope: parent, fingerprint: r.dedupKey)
                if r.evidence == .carried && familyKeys.contains(k) {
                    consumed.insert(i)
                    continue
                }
                familyKeys.insert(k)
            }
            familyKeys.insert(Key(provider: .codex, scope: r.sessionID, fingerprint: r.dedupKey))
            counts[Signature(r), default: []].append(i)
        }

        var corrected = rows
        for i in detailed + external {
            let d = rows[i]
            var candidates = (counts[Signature(d)] ?? []).filter { !consumed.contains($0) }
            if d.evidence == .guardian {
                // 兼容子会话只写 token_count、父会话写 Guardian 明细的过渡格式。
                candidates = threads.filter { $0.value == d.sessionID }.flatMap { session, _ in
                    (counts[Signature(d, session: session)] ?? []).filter {
                        !consumed.contains($0) && abs(rows[$0].timestamp.timeIntervalSince(d.timestamp)) <= 5
                        && (rows[$0].model == d.model || rows[$0].model == "codex-auto-review")
                    }
                }
                if candidates.count != 1 { continue }
            }
            let prefix = d.cumulative.map { $0.map(String.init).joined(separator: ",") + "," }
            func score(_ j: Int) -> (Int, Double) {
                let matched = prefix.map { rows[j].dedupKey.hasPrefix($0) } ?? false
                return (matched ? 0 : 1, abs(rows[j].timestamp.timeIntervalSince(d.timestamp)))
            }
            if let j = candidates.min(by: { score($0) < score($1) }) {
                consumed.insert(j)
                if d.model == "unknown" { corrected[i].model = rows[j].model }
            }
        }
        return corrected.indices.compactMap { consumed.contains($0) ? nil : corrected[$0] }
    }

    /// 合并同一文件内的重复记录（流式写入会把一条回复写成多行），缩小缓存；保持原顺序。
    static func compact(_ records: [UsageRecord]) -> [UsageRecord] {
        var positions: [String: Int] = [:]
        var result: [UsageRecord] = []
        result.reserveCapacity(records.count)
        for record in records {
            if let index = positions[record.dedupKey] {
                if prefers(record, over: result[index]) { result[index] = record }
            } else {
                positions[record.dedupKey] = result.count
                result.append(record)
            }
        }
        return result
    }

    /// 输出更多者优先（流式写入的最后状态），其次时间更早者（原始记录而非复制品）。
    private static func prefers(_ a: UsageRecord, over b: UsageRecord) -> Bool {
        if (a.undated == true) != (b.undated == true) { return b.undated == true }
        if a.evidence == .response && b.evidence != .response { return true }
        if b.evidence == .response && a.evidence != .response { return false }
        if a.tokens.output != b.tokens.output { return a.tokens.output > b.tokens.output }
        if a.timestamp != b.timestamp { return a.timestamp < b.timestamp }
        return a.sessionID < b.sessionID
    }
}
