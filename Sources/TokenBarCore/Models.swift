import Foundation

/// 工具来源。用字符串包装而不是 enum，新增 Provider 时不用改这里。
public struct ProviderID: RawRepresentable, Hashable, Codable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }

    public static let claudeCode = ProviderID(rawValue: "claude-code")
    public static let codex = ProviderID(rawValue: "codex")
    public static let antigravity = ProviderID(rawValue: "antigravity")
}

public struct TokenCounts: Hashable, Codable, Sendable {
    /// 不含任何缓存部分的输入。
    public var input: Int
    /// 含 reasoning。
    public var output: Int
    public var cacheRead: Int
    public var cacheWrite5m: Int
    public var cacheWrite1h: Int

    public init(input: Int = 0, output: Int = 0, cacheRead: Int = 0, cacheWrite5m: Int = 0, cacheWrite1h: Int = 0) {
        self.input = input
        self.output = output
        self.cacheRead = cacheRead
        self.cacheWrite5m = cacheWrite5m
        self.cacheWrite1h = cacheWrite1h
    }

    public var cacheWrite: Int { cacheWrite5m + cacheWrite1h }
    /// 菜单栏与占比使用的“总量”：不含缓存读取。
    public var headline: Int { input + output + cacheWrite }
    /// 单次请求的提示词长度，用于长上下文计价档位。
    public var promptTotal: Int { input + cacheRead + cacheWrite }
    public var isZero: Bool { headline == 0 && cacheRead == 0 }

    public static func + (a: TokenCounts, b: TokenCounts) -> TokenCounts {
        TokenCounts(input: a.input + b.input, output: a.output + b.output, cacheRead: a.cacheRead + b.cacheRead,
                    cacheWrite5m: a.cacheWrite5m + b.cacheWrite5m, cacheWrite1h: a.cacheWrite1h + b.cacheWrite1h)
    }

    public static func += (a: inout TokenCounts, b: TokenCounts) { a = a + b }

    enum CodingKeys: String, CodingKey {
        case input = "i", output = "o", cacheRead = "r", cacheWrite5m = "w", cacheWrite1h = "h"
    }
}

public enum Evidence: String, Codable, Sendable {
    case response, guardian, completed, carried, step, generation
}

public struct UsageRecord: Hashable, Codable, Sendable {
    public var provider: ProviderID
    public var timestamp: Date
    public var model: String
    public var sessionID: String
    /// 去重指纹。
    public var dedupKey: String
    /// true 时指纹只在同一“分叉谱系”内比较（Codex），false 时在整个 Provider 内比较。
    public var lineageScoped: Bool
    public var tokens: TokenCounts
    public var isFast: Bool
    public var usOnly: Bool?
    public var reviewed: Bool?
    /// v1 缓存没有这些字段。nil 表示普通旧格式用量。
    public var evidence: Evidence?
    public var reasoning: Int?
    public var undated: Bool?
    public var cumulative: [Int]?

    public init(provider: ProviderID, timestamp: Date, model: String, sessionID: String, dedupKey: String,
                lineageScoped: Bool = false, tokens: TokenCounts, isFast: Bool = false) {
        self.provider = provider
        self.timestamp = timestamp
        self.model = model
        self.sessionID = sessionID
        self.dedupKey = dedupKey
        self.lineageScoped = lineageScoped
        self.tokens = tokens
        self.isFast = isFast
    }

    enum CodingKeys: String, CodingKey {
        case provider = "p", timestamp = "t", model = "m", sessionID = "s", dedupKey = "k"
        case lineageScoped = "l", tokens = "u", isFast = "f", usOnly = "us", reviewed = "review"
        case evidence = "e", reasoning = "b", undated = "d", cumulative = "c"
    }
}
