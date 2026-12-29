import Foundation

/// 美元 / 百万文本 Token，标准档。官价依据和日期见 PRICING.md。
/// OpenAI https://developers.openai.com/api/docs/pricing.md
/// Anthropic https://platform.claude.com/docs/en/about-claude/pricing
/// Google https://aistudio.google.com/docs/pricing
public enum PriceTable {
    public static let checkedOn = "2026-12-29"

    public struct Rates: Equatable, Sendable {
        public var input, cacheWrite5m, cacheWrite1h, cacheRead, output: Double
    }

    public struct Price: Sendable {
        public var base: Rates
        /// 单次请求提示词超过 threshold 时整个请求按 rates 计。
        public var long: (threshold: Int, rates: Rates)?
        public var fastMultiplier: Double?
        /// 已公布的调价：from 之后的请求按这个价。
        public var later: (from: Date, rates: Rates)?

        public func cost(of tokens: TokenCounts, isFast: Bool, at date: Date = .distantPast,
                         usOnly: Bool = false) -> Double {
            let current = later.flatMap { date >= $0.from ? $0.rates : nil } ?? base
            let rates = long.flatMap { tokens.promptTotal > $0.threshold ? $0.rates : nil } ?? current
            let sum = Double(tokens.input) * rates.input
                + Double(tokens.cacheWrite5m) * rates.cacheWrite5m
                + Double(tokens.cacheWrite1h) * rates.cacheWrite1h
                + Double(tokens.cacheRead) * rates.cacheRead
                + Double(tokens.output) * rates.output
            return sum / 1_000_000 * (isFast ? fastMultiplier ?? 1 : 1) * (usOnly ? 1.10 : 1)
        }
    }

    public static func price(for model: String) -> Price? { table[ModelName.normalize(model)] }

    static func supportsUSOnly(_ model: String) -> Bool {
        guard model.hasPrefix("claude-") else { return false }
        let v = model.split(separator: "-").compactMap { Int($0) }
        guard let major = v.first else { return false }
        return major >= 5 || (major == 4 && v.count > 1 && v[1] >= 6)
    }

    // 全部调价日按 UTC 日界切换。切换只作用于该次请求，旧记录保留旧规则。
    static let argonEnd = Date(timeIntervalSince1970: 1_796_083_200)  // 2026-12-01
    static let flashChange = Date(timeIntervalSince1970: 1_798_761_600)  // 2027-01-01
    static let geminiWriteChange = Date(timeIntervalSince1970: 1_799_712_000)  // 2027-01-12

    /// Claude 的缓存写入：5 分钟档为输入价 1.25 倍，1 小时档 2 倍。
    private static func claude(_ input: Double, _ output: Double, read: Double, fast: Double? = nil) -> Price {
        Price(base: Rates(input: input, cacheWrite5m: input * 1.25, cacheWrite1h: input * 2,
                          cacheRead: read, output: output),
              fastMultiplier: fast)
    }

    private static func rates(_ input: Double, _ read: Double, _ write: Double?, _ output: Double) -> Rates {
        Rates(input: input, cacheWrite5m: write ?? input, cacheWrite1h: write.map { $0 * 2 } ?? input, cacheRead: read, output: output)
    }

    private static func openAI(_ short: Rates, long: Rates? = nil) -> Price {
        Price(base: short, long: long.map { (272_000, $0) })
    }

    // OpenAI 的两档写入价为 30m 与 12h。Codex 仅报告总写入时沿用默认 30m。
    // Gemini 4 仅对明确标记的写入数量使用新的倍率。
    private static func gemini4(_ input: Double, _ read: Double, _ output: Double) -> Price {
        var p = gemini(input, read, output)
        var next = p.base
        next.cacheWrite5m = input * 1.25
        next.cacheWrite1h = input * 1.25
        p.later = (geminiWriteChange, next)
        return p
    }
    private static func gemini(_ input: Double, _ read: Double, _ output: Double) -> Price {
        Price(base: rates(input, read, nil, output))
    }

    private static let table: [String: Price] = {
        var table: [String: Price] = [
            "claude-fable-5-2": claude(8, 40, read: 0.20, fast: 2),
            "claude-mythos-5-2": claude(8, 40, read: 0.20, fast: 2),
            "claude-fable-5-1": claude(10, 50, read: 0.25),
            "claude-mythos-5-1": claude(10, 50, read: 0.25),
            "claude-fable-5": claude(10, 50, read: 1),
            "claude-mythos-5": claude(10, 50, read: 1),
            "claude-opus-5-6": claude(4, 20, read: 0.20, fast: 2),
            "claude-opus-5-5": claude(4, 20, read: 0.20, fast: 2),
            "claude-opus-5": claude(5, 25, read: 0.50, fast: 2),
            "claude-opus-4-8": claude(5, 25, read: 0.50),
            "claude-opus-4-7": claude(5, 25, read: 0.50),
            "claude-opus-4-6": claude(5, 25, read: 0.50),
            "claude-opus-4-5": claude(5, 25, read: 0.50),
            "claude-opus-4-1": claude(15, 75, read: 1.50),
            "claude-opus-4": claude(15, 75, read: 1.50),
            "claude-sonnet-5-6": claude(2, 10, read: 0.10),
            "claude-sonnet-5-5": claude(2, 10, read: 0.10),
            "claude-sonnet-5": claude(2, 10, read: 0.20),
            "claude-sonnet-4-6": claude(3, 15, read: 0.30),
            "claude-sonnet-4-5": claude(3, 15, read: 0.30),
            "claude-sonnet-4": claude(3, 15, read: 0.30),
            "claude-haiku-4-5": claude(1, 5, read: 0.10),

            "gpt-6.3-astra": openAI(rates(8, 0.40, 10, 40), long: rates(16, 0.80, 20, 60)),
            "gpt-6.2-astra": openAI(rates(8, 0.40, 10, 40), long: rates(16, 0.80, 20, 60)),
            "gpt-6-astra": openAI(rates(10, 1, 12.5, 50), long: rates(20, 2, 25, 75)),
            "gpt-6.2-sol": openAI(rates(2, 0.10, 2.5, 10), long: rates(4, 0.20, 5, 15)),
            "gpt-6.1-sol": openAI(rates(2, 0.10, 2.5, 10), long: rates(4, 0.20, 5, 15)),
            "gpt-6-sol": openAI(rates(2, 0.20, 2.5, 10), long: rates(4, 0.40, 5, 15)),
            "gpt-6.1-terra": openAI(rates(1, 0.05, 1.25, 5), long: rates(2, 0.10, 2.5, 7.5)),
            "gpt-6-luna": openAI(rates(0.10, 0.01, 0.125, 0.50), long: rates(0.20, 0.02, 0.25, 0.75)),
            "gpt-5.6-sol": openAI(rates(5, 0.50, 6.25, 30), long: rates(10, 1, 12.5, 45)),
            "gpt-5.6-terra": openAI(rates(2, 0.20, 2.5, 12), long: rates(4, 0.40, 5, 18)),
            "gpt-5.6-luna": openAI(rates(0.20, 0.02, 0.25, 1.20), long: rates(0.40, 0.04, 0.50, 1.80)),
            "gpt-5.5": openAI(rates(5, 0.50, nil, 30), long: rates(10, 1, nil, 45)),
            "gpt-5.4": openAI(rates(2.5, 0.25, nil, 15), long: rates(5, 0.50, nil, 22.5)),
            "gpt-5.4-mini": openAI(rates(0.75, 0.075, nil, 4.5)),
            "gpt-5.4-nano": openAI(rates(0.20, 0.02, nil, 1.25)),
            "gpt-5.3-codex": openAI(rates(1.75, 0.175, nil, 14)),
            "gpt-5.2-codex": openAI(rates(1.75, 0.175, nil, 14)),
            "gpt-5.1-codex": openAI(rates(1.25, 0.125, nil, 10)),
            "gpt-5.2": openAI(rates(1.75, 0.175, nil, 14)),
            "gpt-5.1": openAI(rates(1.25, 0.125, nil, 10)),
            "gpt-5": openAI(rates(1.25, 0.125, nil, 10)),
            "gpt-5-codex": openAI(rates(1.25, 0.125, nil, 10)),
        ]
        var haiku = claude(0.10, 0.50, read: 0.01)
        haiku.long = (100_000, claude(0.50, 2.50, read: 0.05).base)
        table["claude-haiku-5-5"] = haiku

        var argon = gemini(2, 0.10, 10)
        argon.later = (argonEnd, gemini(4, 0.20, 20).base)
        table["gemini-4-argon"] = argon
        // trial 没有独立价目。由费用汇总单独列明折算，避免把试用价写成公开报价。
        table["gemini-4-carbon"] = gemini4(4, 0.20, 20)
        table["gemini-4-neon"] = gemini4(3, 0.15, 15)
        table["gemini-4-hydrogen"] = gemini4(1.5, 0.075, 7.5)
        table["gemini-helium"] = gemini4(1.5, 0.075, 7.5)
        table["gemini-3.5-flash-lite"] = gemini(0.30, 0.03, 2.5)
        table["gemini-3.1-flash-lite"] = gemini(0.25, 0.025, 1.5)
        table["gemini-3-flash-preview"] = gemini(0.50, 0.05, 3)
        table["gemini-2.5-flash-lite"] = gemini(0.10, 0.01, 0.40)
        var pro = gemini(2, 0.20, 12)
        pro.long = (200_000, rates(4, 0.40, nil, 18))
        table["gemini-3.1-pro-preview"] = pro
        // 3.8 / 3.6 Flash 在 2027-01-01（UTC）起翻倍。
        var flash = gemini(0.75, 0.075, 3.75)
        flash.later = (flashChange, rates(1.5, 0.15, nil, 7.5))
        table["gemini-3.8-flash"] = flash
        table["gemini-3.6-flash"] = flash
        return table
    }()
}
