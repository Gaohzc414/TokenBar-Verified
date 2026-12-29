import Foundation
import TokenBarCore

@main
struct Regression {
    static func main() async throws {
        try testPricing()
        let folder = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("test-" + UUID().uuidString)
        let dir = folder.appendingPathComponent("codex/sessions")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let batches = folder.appendingPathComponent("journal")
        let root = DataRoots.sandbox(folder)
        func store() -> UsageStore {
            UsageStore(providers: Providers.all, roots: root, cacheURL: batches)
        }
        let scanner = store()
        let day = "2026-12-28T01:00:"
        func event(_ type: String, _ body: String, _ second: String = "00") -> String {
            "{\"timestamp\":\"\(day)\(second).000Z\",\"type\":\"\(type)\",\"payload\":{\(body)}}\n"
        }
        func usage(_ n: Int) -> String {
            "{\"input_tokens\":\(100*n),\"cached_input_tokens\":\(60*n),\"output_tokens\":\(10*n),\"reasoning_output_tokens\":\(3*n)}"
        }
        func total(_ n: Int, _ s: String) -> String {
            event("event_msg", "\"type\":\"token_count\",\"info\":{\"total_token_usage\":\(usage(n)),\"last_token_usage\":\(usage(1))}",s)
        }
        func exact(_ id: String, _ s: String) -> String {
            event("token_usage_record","\"response_id\":\"\(id)\",\"usage\":\(usage(1))",s)
        }
        func guardian(_ id: String) -> String {
            event("event_msg","\"type\":\"raw_response_completed\",\"guardian\":{\"model\":\"review\"},\"response_id\":\"\(id)\",\"token_usage\":\(usage(1))","03")
        }
        func file(_ name: String, _ value: String) throws -> URL {
            let u = dir.appendingPathComponent(name+".jsonl")
            try Data(value.utf8).write(to:u,options:.withoutOverwriting)
            return u
        }
        func meta(_ name:String, parent: String = "") -> String {
            let owner = parent.isEmpty ? "" : ",\"parent_thread_id\":\"\(parent)\""
            return event("session_meta","\"id\":\"\(name)\"\(owner)")
        }
        func verify(_ value: ScanResult, _ count: Int) throws {
            guard value.records.count == count,
                  value.records.reduce(0, { $0 + $1.tokens.headline }) == 50 * count,
                  value.stats.failedFiles == 0 && !value.stats.saveFailed else {
                print("expected \(count), got \(value.records.count)")
                throw CocoaError(.fileReadCorruptFile)
            }
        }

        let main = try file("main", meta("parent") + total(1,"01") + total(1,"01"))
        try verify(await scanner.refresh(),1)
        let handle = try FileHandle(forWritingTo: main)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data((exact("A","01") + exact("A","01") + exact("B","02") +
            event("compacted","") + guardian("C") + guardian("D")).utf8))
        try handle.close()
        let appended = await scanner.refresh()
        try verify(appended,4)
        guard appended.records.filter({ $0.reviewed == true }).count == 2 else { throw CocoaError(.fileReadCorruptFile) }
        guard appended.stats.resumedFiles == 1 else { throw CocoaError(.fileReadCorruptFile) }
        _ = try file("child", meta("c1",parent:"parent") + exact("C","03") + total(1,"03") + total(2,"04"))
        _ = try file("inherited", meta("c2",parent:"parent") + total(2,"05"))
        _ = try file("different", meta("independent") + total(2,"05"))
        _ = try file("dummy", meta("placeholders") + exact("resp_0","06") + exact("resp_0","07"))
        _ = try file("empty", meta("estimate") + event("event_msg",
            "\"type\":\"token_count\",\"info\":{\"total_token_usage\":{\"total_tokens\":999},\"last_token_usage\":{\"total_tokens\":999}}"))
        let live = await scanner.refresh()
        try verify(live,8)
        let replay = await store().refresh()
        try verify(replay,8)
        guard replay.records.filter({ $0.reviewed == true }).count == 2 else { throw CocoaError(.fileReadCorruptFile) }
        guard replay.records == live.records, replay.stats.parsedFiles == 0, replay.stats.unclassified == 1 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        print("PASS repeated totals, append, delayed mirrors, equal usages, compaction, Guardian, inheritance, placeholder IDs, estimates, journal replay")
    }
}

private func testPricing() throws {
    func date(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }
    func check(_ model: String, _ u: TokenCounts, _ expected: Double,
               at: String = "2026-12-29T00:00:00Z", fast: Bool = false, us: Bool = false) throws {
        guard let price = PriceTable.price(for: model),
              abs(price.cost(of: u, isFast: fast, at: date(at), usOnly: us) - expected) < 1e-10 else {
            print("FAIL", model, expected)
            throw CocoaError(.fileReadCorruptFile)
        }
    }
    try check("gpt-6.3-astra", TokenCounts(input: 2000, output: 1000, cacheRead: 270000), 0.164)
    try check("gpt-6.3-astra", TokenCounts(input: 2001, output: 1000, cacheRead: 270000), 0.308016)
    try check("gpt-6.2-sol", TokenCounts(cacheWrite5m: 1000, cacheWrite1h: 2000), 0.0125)
    try check("gpt-5.2-codex", TokenCounts(input: 1000, cacheRead: 1000), 0.001925)
    try check("gpt-5.1-codex", TokenCounts(output: 1000), 0.01)
    try check("claude-sonnet-5-6", TokenCounts(input: 1000, output: 1000, cacheRead: 1000,
          cacheWrite5m: 1000, cacheWrite1h: 1000), 0.0186)
    try check("claude-opus-5-6", TokenCounts(output: 1000), 0.044, fast: true, us: true)
    try check("claude-haiku-5-5", TokenCounts(cacheRead: 100000), 0.001)
    try check("claude-haiku-5-5", TokenCounts(input: 1, cacheRead: 100000), 0.0050005)
    try check("gemini-3.1-pro-preview", TokenCounts(input: 200000), 0.4)
    try check("gemini-3.1-pro-preview", TokenCounts(input: 200001), 0.800004)
    let million = TokenCounts(input: 1000000)
    try check("gemini-4-argon", million, 2, at: "2026-11-30T23:59:59Z")
    try check("gemini-4-argon", million, 4, at: "2026-12-01T00:00:00Z")
    try check("gemini-3.8-flash", million, 0.75, at: "2026-12-31T23:59:59Z")
    try check("gemini-3.8-flash", million, 1.5, at: "2027-01-01T00:00:00Z")
    try check("gemini-4-neon", TokenCounts(cacheWrite5m: 1000000), 3, at: "2027-01-11T23:59:59Z")
    try check("gemini-4-neon", TokenCounts(cacheWrite5m: 1000000), 3.75, at: "2027-01-12T00:00:00Z")
    let now = date("2026-11-29T10:00:00Z")
    func row(_ name: String, _ p: ProviderID, _ kind: Evidence?) -> UsageRecord {
        var r = UsageRecord(provider:p, timestamp:now, model:name, sessionID:"test", dedupKey:name, tokens:million)
        r.evidence = kind
        return r
    }
    let s = Aggregator.summarize([
        row("gpt-5.6-luna", .codex, .response), row("gpt-5.6-luna", .codex, .guardian),
        row("codex-auto-review", .codex, nil), row("unlisted", .codex, .response),
        row("gemini-4-argon-trial", .antigravity, .generation)
    ], period:.all, now:now, calendar:.current)
    guard s.cost == 2.4, s.trialCost == 2, s.reviewCount == 2, s.reviewListPrice == 0.4,
          s.unpricedCount == 1, s.totals.headline == 5000000,
          s.byModel.reduce(0.0, { $0 + $1.cost }) == s.cost,
          TokenFormatter.cost(2155.464).hasSuffix(".46") else { throw CocoaError(.fileReadCorruptFile) }
    print("PASS pricing, tier boundaries, dated rates, free reviews, trial proxy, unknown price, two decimals")
}
