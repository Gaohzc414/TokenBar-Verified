import Foundation

public struct CodexProvider: LineLogProvider {
    public let id = ProviderID.codex
    public let displayName = "Codex"
    public let parserVersion = 3
    public let readsCompressedFiles = true
    public init() {}

    public func makeParser(for file: SourceFile, resuming state: ParserState?) -> any LineParser {
        CodexLineParser(state: state ?? ParserState(), fallbackSessionID: URL(fileURLWithPath: file.key)
            .deletingPathExtension().lastPathComponent)
    }
}

private struct CodexLine: Decodable {
    var timestamp: String?
    var type: String?
    var payload: Payload?

    struct Payload: Decodable {
        var type: String?
        var id: String?
        var session_id: String?
        var forked_from_id: String?
        var model: String?
        var info: Info?
        var rate_limits: CodexLimits?
        var parent_thread_id: String?
        var response_id: String?
        var usage: Usage?
        var token_usage: Usage?
        var thread_token_usage: Usage?
        var guardian: Guardian?
        struct Guardian: Decodable { var model: String? }

        enum CodingKeys: String, CodingKey { case type, id, session_id, forked_from_id, model, info, rate_limits
            case parent_thread_id, response_id, usage, token_usage, guardian, thread_token_usage
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            type = c.lenient(String.self, .type)
            id = c.lenient(String.self, .id)
            session_id = c.lenient(String.self, .session_id)
            forked_from_id = c.lenient(String.self, .forked_from_id)
            model = c.lenient(String.self, .model)
            info = c.lenient(Info.self, .info)
            rate_limits = c.lenient(CodexLimits.self, .rate_limits)
            parent_thread_id = c.lenient(String.self, .parent_thread_id)
            response_id = c.lenient(String.self, .response_id)
            usage = c.lenient(Usage.self, .usage)
            token_usage = c.lenient(Usage.self, .token_usage)
            guardian = c.lenient(Guardian.self, .guardian)
            thread_token_usage = c.lenient(Usage.self, .thread_token_usage)
        }
    }

    struct Info: Decodable {
        var total_token_usage: Usage?
        var last_token_usage: Usage?
    }

    struct Usage: Decodable {
        var input: Int
        var cached: Int
        var cacheWrite: Int
        var output: Int
        var reasoning: Int
        var reportedTotal: Int

        enum CodingKeys: String, CodingKey {
            case input_tokens, cached_input_tokens, cache_write_input_tokens, output_tokens, reasoning_output_tokens, total_tokens
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            input = c.count(.input_tokens)
            cached = c.count(.cached_input_tokens)
            cacheWrite = c.count(.cache_write_input_tokens)
            output = c.count(.output_tokens)
            reasoning = c.count(.reasoning_output_tokens)
            reportedTotal = c.count(.total_tokens)
        }

        var vector: [Int] { [input, cached, cacheWrite, output, reasoning] }
    }
}

struct CodexLineParser: LineParser {
    private(set) var state: ParserState
    let fallbackSessionID: String
    private let decoder = JSONDecoder()

    init(state: ParserState, fallbackSessionID: String) {
        self.state = state
        self.fallbackSessionID = fallbackSessionID
    }

    mutating func parse(_ line: Data) -> LineResult {
        let isUsage = ParsingSupport.contains(line, "\"token_count\"")
        guard isUsage || ParsingSupport.contains(line, "\"token_usage_record\"")
                || ParsingSupport.contains(line, "\"raw_response_completed\"") || ParsingSupport.contains(line, "\"turn_context\"")
                || ParsingSupport.contains(line, "\"session_meta\"") else { return .ignored }
        guard let entry = try? decoder.decode(CodexLine.self, from: line) else { return .malformed }

        switch entry.type {
        case "session_meta":
            // 分叉会话会复制父会话的历史（可能连同父会话的 session_meta），只认第一条。
            if state.sessionID == nil, let id = entry.payload?.id ?? entry.payload?.session_id {
                state.sessionID = id
                state.parentSessionID = entry.payload?.forked_from_id
                state.parentThreadID = entry.payload?.parent_thread_id
            }
            return .ignored
        case "turn_context":
            if let model = entry.payload?.model { state.model = model }
            return .ignored
        case "token_usage_record":
            return response(entry, kind: .response)
        case "event_msg":
            if entry.payload?.type == "raw_response_completed" {
                return response(entry, kind: entry.payload?.guardian == nil ? .completed : .guardian)
            }
            guard entry.payload?.type == "token_count" else { return .ignored }
            // info 为空或累计用量不变时，额度本身仍可能变化。
            if let stamp = entry.timestamp.flatMap(ParsingSupport.date),
               let update = entry.payload?.rate_limits?.report(at: stamp) {
                var current = state.quotas ?? []
                if let i = current.firstIndex(where: { $0.id == update.id }) {
                    if current[i].observed <= stamp { current[i] = update }
                } else { current.append(update) }
                state.quotas = current
            }
            return usageRecord(entry)
        default:
            return .ignored
        }
    }

    private static func counts(_ delta: [Int]) -> TokenCounts {
        let cached = min(delta[1], delta[0])
        let written = min(delta[2], delta[0] - cached)
        return TokenCounts(input: delta[0] - cached - written, output: delta[3],
                           cacheRead: cached, cacheWrite5m: written)
    }

    // 独立保存请求明细。汇总时再和 token_count、父会话中的镜像一对一配对；
    // 即使两条记录分两次刷新到达，结果仍与一次全量读相同。
    private func response(_ entry: CodexLine, kind: Evidence) -> LineResult {
        guard let p = entry.payload, let usage = p.usage ?? p.token_usage else { return .ignored }
        guard let stamp = entry.timestamp.flatMap(ParsingSupport.date) else { return .malformed }
        let tokens = Self.counts(usage.vector)
        guard !tokens.isZero else { return .ignored }
        let id = p.response_id ?? ""
        let session = state.sessionID ?? fallbackSessionID
        let key: String
        if ["", "resp_0", "unknown", "null", "none", "0", "-"].contains(id.lowercased()) {
            // 部分旧日志把不同的请求都标为 resp_0。
            let signature = (p.thread_token_usage?.vector ?? []) + usage.vector
            key = "local|\(session)|\(stamp.timeIntervalSince1970)|" + signature.map(String.init).joined(separator: ",")
        } else {
            key = "response|" + id
        }
        let model = p.guardian?.model ?? p.model ?? (kind == .guardian ? "codex-auto-review" : state.model ?? "unknown")
        var result = UsageRecord(provider: .codex, timestamp: stamp, model: model, sessionID: session,
                                 dedupKey: key, tokens: tokens)
        result.evidence = kind
        result.reasoning = usage.reasoning
        result.cumulative = p.thread_token_usage?.vector
        return .record(result)
    }

    private mutating func usageRecord(_ entry: CodexLine) -> LineResult {
        guard let info = entry.payload?.info else { return .ignored }
        let total = info.total_token_usage
        let last = info.last_token_usage
        guard total != nil || last != nil else { return .malformed }
        guard let stamp = entry.timestamp.flatMap(ParsingSupport.date) else { return .malformed }
        let previous = state.previousTotals
        let zero = [0, 0, 0, 0, 0]
        // 仅有 total_tokens 的上下文估算没有输入、缓存或输出明细，不能补作新请求。
        if total?.vector == zero, last?.vector ?? zero == zero, (total?.reportedTotal ?? 0) > 0 {
            state.unknownTotals = (state.unknownTotals ?? 0) + 1
            return .ignored
        }
        if let total {
            if total.vector == previous { return .ignored }
            state.previousTotals = total.vector
        }
        let diff = total.map { zip($0.vector, previous ?? zero).map { $0 - $1 } }
        let delta: [Int]
        if let last {
            delta = last.vector
            if previous != nil, let diff, diff != delta,
               zip(diff, delta).allSatisfy({ $0 >= $1 }), delta != zero {
                // 可能是断档，也可能是跨进程恢复。只记诊断，不凭差额编造请求。
                state.ambiguousGaps = (state.ambiguousGaps ?? 0) + 1
            }
        } else if let diff, let total {
            delta = diff.contains(where: { $0 < 0 }) ? total.vector : diff
        } else { return .ignored }
        let tokens = Self.counts(delta)
        if tokens.isZero { return .ignored }
        let session = state.sessionID ?? fallbackSessionID
        let key: String
        if let total {
            key = (total.vector + delta).map(String.init).joined(separator: ",")
        } else {
            key = "\(stamp.timeIntervalSince1970)|" + delta.map(String.init).joined(separator: ",")
        }
        var row = UsageRecord(provider: .codex, timestamp: stamp, model: state.model ?? "unknown",
                              sessionID: session, dedupKey: key, lineageScoped: true, tokens: tokens)
        row.reasoning = delta[4]
        if previous == nil, let total, total.vector != delta, state.parentThreadID != nil {
            row.evidence = .carried
        }
        return .record(row)
    }
}
