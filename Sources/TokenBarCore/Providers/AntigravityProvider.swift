import Foundation

/// Google Antigravity：每个会话一个 SQLite 库。
///
/// 字段没有官方文档，参照社区实现并用一个真实库的结构和数值核对过（2026-12-28）：
/// - gen_metadata.data → 1（对话）→ 4（用量）：2 未缓存输入、3 总输出（= 9 思考 + 10 正文）、
///   4 缓存写入、5 缓存读取、11 响应 id。字段 1 是模型编号，不是 token 数。
/// - 对话 → 19 型号、21 显示名、17 → 2 各次尝试的用量（通常就是主记录的镜像）。
/// - 时间在 steps.metadata：8 完成时间、1 开始时间，按 9.11 响应 id 关联，不能按行号。
/// 对话 → 2 是正文，从不解析。
public struct AntigravityProvider: DatabaseProvider {
    public let id = ProviderID.antigravity
    public let displayName = "Antigravity"
    public let parserVersion = 2
    public init() {}

    public func discoverFiles(in roots: DataRoots) -> [SourceFile] {
        (roots.directories[id] ?? []).flatMap { root in
            let names = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
            return names.filter { $0.hasSuffix(".db") }.sorted().map { name in
                var file = SourceFile(url: root.appendingPathComponent(name))
                // 新数据可能只在 -wal 里，它变了也要重读。
                file.companions = [URL(fileURLWithPath: file.url.path + "-wal")]
                return file
            }
        }
    }

    public func read(_ file: SourceFile) throws -> DatabaseReading {
        let database = try SQLiteReader(url: file.url)
        var tables: Set<String> = []
        try database.rows("SELECT name FROM sqlite_master WHERE type='table' AND name IN ('gen_metadata','steps')") {
            tables.insert(String(decoding: $0.blob(0), as: UTF8.self))
        }

        let session = file.url.deletingPathExtension().lastPathComponent
        var result = DatabaseReading()
        var times: [String: Date] = [:]
        var steps: [String: (TokenCounts, Int?)] = [:]
        var aliases: [Int: Set<String>] = [:]
        var records: [String: UsageRecord] = [:]

        func collect(_ id: String, _ t: Date?, _ model: String, _ tokens: TokenCounts, _ source: Evidence) {
            guard !tokens.isZero else { return }
            var r = UsageRecord(provider: .antigravity, timestamp: t ?? .distantPast,
                                model: model, sessionID: session, dedupKey: id, tokens: tokens)
            r.evidence = source
            if t == nil { r.undated = true }
            if let other = records[id] {
                if other.undated != true && t == nil { return }
                if (other.undated == true) == (t == nil) {
                    // 完整主记录优先。重试镜像和步骤表均不能叠加到同一个 ID。
                    if other.tokens.output > tokens.output { return }
                    if other.tokens.output == tokens.output && other.tokens.promptTotal >= tokens.promptTotal { return }
                }
            }
            records[id] = r
        }

        if tables.contains("steps") {
            try database.rows("SELECT metadata FROM steps WHERE metadata IS NOT NULL ORDER BY idx") { row in
                guard let step = ProtoMessage(row.blob(0)), let usage = step.message(9),
                      let id = usage.string(11) else { return }
                if let t = Self.date(step.message(8)) ?? Self.date(step.message(1)) { times[id] = t }
                let tokens = Self.tokens(usage)
                if !tokens.isZero, (steps[id]?.0.output ?? 0) <= tokens.output {
                    steps[id] = (tokens, usage.count(1))
                }
            }
        }

        if tables.contains("gen_metadata") {
            try database.rows("SELECT idx, data FROM gen_metadata ORDER BY idx") { row in
                let data = row.blob(1)
                guard !data.isEmpty else { return }
                guard let root = ProtoMessage(data), let chat = root.message(1) else {
                    result.skipped += 1
                    return
                }
                let primary = chat.message(4)
                let attempts = chat.messages(17).compactMap { $0.message(2) }
                let primaryID = primary?.string(11)
                let fallback = primaryID.flatMap { times[$0] } ?? Self.date(chat.message(9)?.message(4))
                func accept(_ usage: ProtoMessage, id: String) {
                    let model = Self.model(chat: chat, usage: usage)
                    if let code = usage.count(1), model != "unknown" {
                        aliases[code, default: []].insert(model)
                    }
                    collect(id, times[id] ?? fallback, model, Self.tokens(usage), .generation)
                }
                if let primary {
                    let mirrored = attempts.filter { Self.tokens($0) == Self.tokens(primary) }.compactMap { $0.string(11) }
                    let id = primaryID ?? mirrored.first ?? "\(session)|\(row.int(0))"
                    accept(primary, id: id)
                }
                for u in attempts {
                    if let id = u.string(11) { accept(u, id: id) }
                }
            }
        }
        // 只对同一库内唯一映射的型号编号推断名称；缺时间只进「全部」。
        for (id, value) in steps {
            let model = value.1.map { code -> String in
                if let names = aliases[code], names.count == 1, let name = names.first { return name }
                return "antigravity-model-\(code)"
            } ?? "unknown"
            collect(id, times[id], model, value.0, .step)
        }
        result.records = records.values.sorted { ($0.timestamp, $0.dedupKey) < ($1.timestamp, $1.dedupKey) }
        return result
    }

    private static func tokens(_ u: ProtoMessage) -> TokenCounts {
        TokenCounts(input: u.count(2) ?? 0,
                    output: max(u.count(3) ?? 0, (u.count(9) ?? 0) + (u.count(10) ?? 0)),
                    cacheRead: u.count(5) ?? 0, cacheWrite5m: u.count(4) ?? 0)
    }

    /// 型号优先；型号查不到单价而显示名查得到时（如别名型号）用显示名。
    private static func model(chat: ProtoMessage, usage: ProtoMessage) -> String {
        let slug = chat.string(19)
        let label = chat.string(21).map(ModelName.fromLabel)
        if let slug, PriceTable.price(for: slug) != nil { return slug }
        if let label, PriceTable.price(for: label) != nil { return label }
        return slug ?? label ?? (chat.count(3) ?? usage.count(1)).map { "antigravity-model-\($0)" } ?? "unknown"
    }

    /// protobuf Timestamp：1 秒，2 纳秒。
    private static func date(_ stamp: ProtoMessage?) -> Date? {
        guard let seconds = stamp?.count(1), (1_500_000_000...4_100_000_000).contains(seconds) else { return nil }
        return Date(timeIntervalSince1970: Double(seconds) + Double(stamp?.count(2) ?? 0) / 1e9)
    }
}
