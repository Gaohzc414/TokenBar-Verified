import Foundation

public struct Share: Identifiable, Equatable, Sendable {
    public var id: String
    public var label: String
    public var provider: ProviderID
    public var tokens: TokenCounts
    public var cost: Double
    public var missingPrices: Bool
    public var reviewCount: Int
    public var requests: Int
    /// 占当前周期总量（不含缓存读取）的比例。
    public var fraction: Double
}

public struct Summary: Equatable, Sendable {
    public var totals = TokenCounts()
    public var sessions = 0
    public var cost = 0.0
    public var reviewCount = 0
    public var reviewTokens = 0
    public var reviewListPrice = 0.0
    public var trialCount = 0
    public var trialCost = 0.0
    public var unpricedCount = 0
    public var unpricedTokens = 0
    /// 没有单价、因此未计入费用的型号。
    public var unpricedModels: [String] = []
    public var byProvider: [Share] = []
    public var byModel: [Share] = []
    public init() {}
}

public struct DayUsage: Identifiable, Equatable, Sendable {
    public var day: Date
    public var provider: ProviderID
    public var tokens: Int
    public var id: String { "\(day.timeIntervalSince1970)-\(provider.rawValue)" }
}

public enum Aggregator {
    private struct Bucket {
        var provider: ProviderID
        var tokens = TokenCounts()
        var cost = 0.0
        var requests = 0
        var reviewCount = 0
        var missingPrices = false
    }

    public static func summarize(_ records: [UsageRecord], period: Period, now: Date, calendar: Calendar) -> Summary {
        let start = period.start(now: now, calendar: calendar)
        var summary = Summary()
        var providers: [String: Bucket] = [:]
        var models: [String: Bucket] = [:]
        var sessions: Set<String> = []
        var unpriced: Set<String> = []
        var known: [String: (model: String, price: PriceTable.Price?)] = [:]

        for record in records {
            if record.undated == true {
                guard period == .all else { continue }
            } else if record.timestamp > now || (start.map { record.timestamp < $0 } ?? false) {
                continue
            }
            let (model, price) = known[record.model] ?? {
                let name = ModelName.normalize(record.model)
                let lookup = name == "gemini-4-argon-trial" ? "gemini-4-argon" : name
                let entry = (model: name, price: PriceTable.price(for: lookup))
                known[record.model] = entry
                return entry
            }()
            let review = record.provider == .codex && (record.evidence == .guardian ||
                record.reviewed == true || model == "codex-auto-review")
            let trial = model == "gemini-4-argon-trial"
            let needsDate = price?.later.map { next in
                guard let base = price?.base else { return true }
                return base.input != next.rates.input || base.output != next.rates.output ||
                    base.cacheRead != next.rates.cacheRead || record.tokens.cacheWrite > 0
            } ?? false
            let missing = !review && (price == nil || (record.undated == true && needsDate))
            let calculated = price?.cost(of: record.tokens, isFast: record.isFast, at: record.timestamp,
                                         usOnly: record.provider == .claudeCode && record.usOnly == true && PriceTable.supportsUSOnly(model)) ?? 0
            let cost = (review || missing) ? 0 : calculated
            if review {
                // ChatGPT 登录口径。不能将普通 Luna 请求按模型名一律免计。
                summary.reviewCount += 1
                summary.reviewTokens += record.tokens.headline
                summary.reviewListPrice += calculated
            } else if missing {
                summary.unpricedCount += 1
                summary.unpricedTokens += record.tokens.headline
                unpriced.insert(model)
            } else if trial {
                summary.trialCount += 1
                summary.trialCost += cost
            }

            summary.totals += record.tokens
            summary.cost += cost
            sessions.insert(record.provider.rawValue + "/" + record.sessionID)

            var byProvider = providers[record.provider.rawValue] ?? Bucket(provider: record.provider)
            byProvider.tokens += record.tokens
            byProvider.cost += cost
            byProvider.requests += 1
            if review { byProvider.reviewCount += 1 }
            if missing { byProvider.missingPrices = true }
            providers[record.provider.rawValue] = byProvider

            var byModel = models[model] ?? Bucket(provider: record.provider)
            byModel.tokens += record.tokens
            byModel.cost += cost
            byModel.requests += 1
            if review { byModel.reviewCount += 1 }
            if missing { byModel.missingPrices = true }
            models[model] = byModel
        }

        summary.sessions = sessions.count
        summary.unpricedModels = unpriced.sorted()
        let total = summary.totals.headline

        func shares(_ buckets: [String: Bucket], label: (String) -> String) -> [Share] {
            buckets.map { key, bucket in
                Share(id: key, label: label(key), provider: bucket.provider, tokens: bucket.tokens, cost: bucket.cost,
                      missingPrices: bucket.missingPrices, reviewCount: bucket.reviewCount, requests: bucket.requests,
                      fraction: total > 0 ? Double(bucket.tokens.headline) / Double(total) : 0)
            }
            .sorted { ($0.tokens.headline, $1.id) > ($1.tokens.headline, $0.id) }
        }
        summary.byProvider = shares(providers) { $0 }
        summary.byModel = shares(models) { ModelName.display($0) }
        return summary
    }

    /// 最近 days 天、按工具拆分的每日总量；没有用量的日子补 0。
    public static func dailyTrend(_ records: [UsageRecord], providers: [ProviderID], days: Int = 7,
                                  now: Date, calendar: Calendar) -> [DayUsage] {
        let today = calendar.startOfDay(for: now)
        let window = (0..<days).reversed().compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }
        var totals: [Date: [ProviderID: Int]] = [:]
        for record in records where record.undated != true && record.timestamp <= now && window.first.map({ record.timestamp >= $0 }) ?? false {
            totals[calendar.startOfDay(for: record.timestamp), default: [:]][record.provider, default: 0]
                += record.tokens.headline
        }
        return window.flatMap { day in
            providers.map { DayUsage(day: day, provider: $0, tokens: totals[day]?[$0] ?? 0) }
        }
    }
}
