import Foundation

/// 与菜单共用扫描和汇总代码，核验模式不会写缓存、偏好设置或输出会话标识。
public enum Audit {
    public static func run(roots: DataRoots, cache: URL, legacy: URL?, args: [String]) async -> Int32 {
        var cutoff = Date()
        if let arg = args.first {
            guard let date = ParsingSupport.date(arg) else { print("Expected ISO 8601 date"); return 2 }
            cutoff = date
        }
        let store = UsageStore(providers: Providers.all, roots: roots, cacheURL: cache,
                               legacyURL: legacy, readOnly: true)
        let result = await store.refresh()
        let stats = result.stats
        let f = stats.filesByProvider
        print("files codex=\(f[.codex] ?? 0) claude=\(f[.claudeCode] ?? 0) ag=\(f[.antigravity] ?? 0)")
        print("failed=\(stats.failedFiles) skipped=\(stats.skippedLines) undated=\(stats.undated) contextOnly=\(stats.unclassified) gaps=\(stats.ambiguousGaps)")
        print("cutoff=\(cutoff.timeIntervalSince1970)")
        let first = totals(result.records, cutoff)
        for line in first { print(line) }
        let again = await store.refresh()
        let stable = first == totals(again.records, cutoff)
        print("repeat=\(stable) failed=\(again.stats.failedFiles)")
        return stable && stats.failedFiles == 0 && again.stats.failedFiles == 0 ? 0 : 1
    }

    private static func totals(_ data: [UsageRecord], _ now: Date) -> [String] {
        let cal = Calendar.current
        var lines: [String] = []
        for p in Period.allCases {
            let s = Aggregator.summarize(data, period: p, now: now, calendar: cal)
            let detail = String(format: "usd=%.8f proxy=%.8f reviewList=%.8f", locale: Locale(identifier: "en_US_POSIX"),
                                s.cost, s.trialCost, s.reviewListPrice)
            lines.append("price \(p.rawValue) \(detail) review=\(s.reviewCount) trial=\(s.trialCount) unknown=\(s.unpricedCount)")
            let counts = s.byProvider.sorted { $0.id < $1.id }.map { "\($0.id)=\($0.tokens.headline)" }
            lines.append("\(p.rawValue) \(s.totals.headline) " + counts.joined(separator: " ") + " cacheRead=\(s.totals.cacheRead)")
        }
        let rows = data.filter { $0.undated == true || $0.timestamp <= now }
        for e in [Evidence.response, .guardian, .completed, .step] {
            let a = rows.filter { $0.evidence == e }
            lines.append("\(e.rawValue) n=\(a.count) tokens=\(a.reduce(0) { $0 + $1.tokens.headline })")
        }
        return lines
    }
}
