import Foundation

public struct ClaudeCodeProvider: LineLogProvider {
    public let id = ProviderID.claudeCode
    public let displayName = "Claude Code"
    public let parserVersion = 2
    public init() {}

    public func makeParser(for file: SourceFile, resuming state: ParserState?) -> any LineParser {
        var state = state ?? ParserState()
        if state.sessionID == nil {
            state.sessionID = file.url.deletingPathExtension().lastPathComponent
        }
        return ClaudeLineParser(state: state)
    }
}

/// 只声明需要的字段；正文内容不会被解码成任何对象。
private struct ClaudeLine: Decodable {
    var timestamp: String?
    var sessionId: String?
    var requestId: String?
    var model: String?
    var message: Message?

    struct Message: Decodable {
        var id: String?
        var model: String?
        var usage: Usage?

        enum CodingKeys: String, CodingKey { case id, model, usage }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = c.lenient(String.self, .id)
            model = c.lenient(String.self, .model)
            usage = c.lenient(Usage.self, .usage)
        }
    }

    struct Usage: Decodable {
        var tokens: TokenCounts
        var speed: String?
        var geo: String?

        enum CodingKeys: String, CodingKey {
            case input_tokens, output_tokens, cache_read_input_tokens, cache_creation_input_tokens, cache_creation, speed, inference_geo
        }

        enum CacheKeys: String, CodingKey { case ephemeral_5m_input_tokens, ephemeral_1h_input_tokens }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let total = c.count(.cache_creation_input_tokens)
            var write5m = total
            var write1h = 0
            if let split = try? c.nestedContainer(keyedBy: CacheKeys.self, forKey: .cache_creation) {
                let five = split.count(.ephemeral_5m_input_tokens)
                let hour = split.count(.ephemeral_1h_input_tokens)
                if five + hour > 0 {
                    write1h = hour
                    // 明细之和小于总数时，差额按 5 分钟档计。
                    write5m = max(five, total - hour)
                }
            }
            tokens = TokenCounts(input: c.count(.input_tokens), output: c.count(.output_tokens),
                                 cacheRead: c.count(.cache_read_input_tokens),
                                 cacheWrite5m: write5m, cacheWrite1h: write1h)
            speed = c.lenient(String.self, .speed)
            geo = c.lenient(String.self, .inference_geo)
        }
    }
}

struct ClaudeLineParser: LineParser {
    private(set) var state: ParserState
    private let decoder = JSONDecoder()

    init(state: ParserState) { self.state = state }

    mutating func parse(_ line: Data) -> LineResult {
        guard ParsingSupport.contains(line, "\"usage\"") else { return .ignored }
        guard let entry = try? decoder.decode(ClaudeLine.self, from: line) else { return .malformed }
        guard let message = entry.message, let usage = message.usage else { return .ignored }
        guard let stamp = entry.timestamp.flatMap(ParsingSupport.date) else { return .malformed }
        let model = message.model ?? entry.model ?? "unknown"
        if model == "<synthetic>" || usage.tokens.isZero { return .ignored }

        let session = entry.sessionId ?? state.sessionID ?? "unknown"
        let key: String
        if let id = message.id {
            key = "\(id)|\(entry.requestId ?? "")"
        } else {
            let t = usage.tokens
            key = "\(session)|\(stamp.timeIntervalSince1970)|\(t.input),\(t.output),\(t.cacheRead),\(t.cacheWrite)"
        }
        var record = UsageRecord(provider: .claudeCode, timestamp: stamp, model: model, sessionID: session,
                                   dedupKey: key, tokens: usage.tokens, isFast: usage.speed == "fast")
        if usage.geo?.lowercased() == "us" { record.usOnly = true }
        return .record(record)
    }
}
