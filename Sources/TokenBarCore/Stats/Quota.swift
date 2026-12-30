import Foundation

/// 额度来自服务端快照，不参与 Token 计数、费用或历史周期筛选。
public struct QuotaWindow: Hashable, Codable, Sendable {
    public let title: String
    public let remaining: Double?
    public let amount: Double?
    public let reset: Date?
    public let disabled: Bool

    public func expired(at now: Date) -> Bool { reset.map { $0 <= now } ?? false }

    public static func percentage(_ value: Double) -> String {
        if value > 0 && value < 0.1 { return "<0.1%" }
        if value > 99.9 && value < 100 { return ">99.9%" }
        return value.formatted(.number.precision(.fractionLength(0...1))) + "%"
    }

    public func short(at now: Date) -> String {
        if disabled { return "不可用" }
        if expired(at: now) { return "已过重置时间" }
        if let remaining { return "剩 " + Self.percentage(remaining) }
        if let amount { return "剩余额度 " + amount.formatted() }
        return "暂无数据"
    }

    static func duration(_ minutes: Int?, fallback: String) -> String {
        guard let m = minutes, m > 0 else { return fallback }
        if m % 1440 == 0 { return "\(m / 1440) 天" }
        if m % 60 == 0 { return "\(m / 60) 小时" }
        return "\(m) 分钟"
    }
}

public struct QuotaReport: Hashable, Codable, Sendable, Identifiable {
    public let provider: ProviderID
    public let bucket: String
    public let plan: String?
    public let observed: Date
    public let windows: [QuotaWindow]
    public var id: String { provider.rawValue + "/" + bucket }
    public func stale(at now: Date) -> Bool { now.timeIntervalSince(observed) >= 900 }

    public static func latest(_ items: [Self], at now: Date) -> [Self] {
        var chosen: [String: Self] = [:]
        for item in items where item.observed <= now && now.timeIntervalSince(item.observed) <= 8 * 86400 {
            if let existing = chosen[item.id], existing.observed > item.observed { continue }
            chosen[item.id] = item
        }
        let latestPlan = chosen.values.filter { $0.provider == .codex && $0.plan != nil }
            .max { $0.observed < $1.observed }?.plan
        return chosen.values.filter { item in
            if item.provider == .codex, let latestPlan, let plan = item.plan, plan != latestPlan { return false }
            return !item.windows.isEmpty
        }.sorted { a,b in
            let order = [ProviderID.codex, .claudeCode, .antigravity]
            return (order.firstIndex(of:a.provider) ?? 3, a.bucket == "codex" ? 0 : 1, a.bucket)
                < (order.firstIndex(of:b.provider) ?? 3, b.bucket == "codex" ? 0 : 1, b.bucket)
        }
    }

    // 限制展示和持久化的元数据，禁止把邮箱、路径、终端控制字符带入面板。
    static func label(_ raw: String?) -> String? {
        guard let s = raw?.trimmingCharacters(in:.whitespacesAndNewlines),
              !s.isEmpty, s.count <= 70, s.rangeOfCharacter(from:
              CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_. +()")).inverted) == nil else { return nil }
        return s
    }
    static func planLabel(_ raw: String?) -> String? {
        guard let s = label(raw) else { return nil }
        switch s.lowercased() {
        case "plus", "pro", "free", "go", "team", "business", "enterprise", "edu", "max", "ultra":
            return s.capitalized
        default: return s.replacingOccurrences(of: "_", with: " ")
        }
    }
}

private func validReset(_ n: Double?) -> Date? {
    guard let n, n.isFinite, n >= 1_500_000_000, n < 4_200_000_000 else { return nil }
    return Date(timeIntervalSince1970:n)
}

struct CodexLimits: Decodable {
    var limit_id: String?
    var limit_name: String?
    var plan_type: String?
    var primary: Window?
    var secondary: Window?
    struct Window: Decodable {
        var used_percent: Double?
        var window_minutes: Int?
        var resets_at: Double?
        func value(_ fallback: String) -> QuotaWindow? {
            guard let used = used_percent, (0...100).contains(used) else { return nil }
            let reset = validReset(resets_at)
            guard resets_at == nil || reset != nil else { return nil }
            return QuotaWindow(title: QuotaWindow.duration(window_minutes, fallback:fallback),
                               remaining: 100 - used, amount:nil, reset:reset, disabled:false)
        }
    }
    func report(at time: Date) -> QuotaReport? {
        let w = [primary?.value("主额度"), secondary?.value("次级额度")].compactMap { $0 }
        guard !w.isEmpty else { return nil }
        let bucket = QuotaReport.label(limit_id) ?? QuotaReport.label(limit_name) ?? "codex"
        return QuotaReport(provider:.codex, bucket:bucket, plan:QuotaReport.planLabel(plan_type),
                           observed:time, windows:w)
    }
}

/// 仅解析官方状态栏协议中的额度字段。原始标准输入不落盘。
public enum QuotaFeed {
    private struct Claude: Decodable {
        let rate_limits: Limits?
        struct Limits: Decodable {
            let five_hour: Window?
            let seven_day: Window?
            let spend_limit: Window?
        }
        struct Window: Decodable {
            let used_percentage: Double?
            let resets_at: Double?
            func value(_ label: String) -> QuotaWindow? {
                guard let used = used_percentage, (0...100).contains(used) else { return nil }
                let reset = validReset(resets_at)
                guard resets_at == nil || reset != nil else { return nil }
                return QuotaWindow(title:label, remaining:100-used, amount:nil, reset:reset, disabled:false)
            }
        }
    }
    private struct Google: Decodable {
        let quota: [String: Bucket]?
        let plan_tier: String?
        struct Bucket: Decodable {
            let id: String?
            let remaining_fraction: Double?
            let remaining_amount: Double?
            let reset_time: String?
            let reset_in_seconds: Double?
            let disabled: Bool?
            func value(_ label: String, now: Date) -> QuotaWindow? {
                var reset = reset_time.flatMap(ParsingSupport.date)
                if reset == nil, let seconds = reset_in_seconds, (0...366*86400.0).contains(seconds) {
                    reset = now.addingTimeInterval(seconds)
                }
                if reset == nil && (reset_time != nil || reset_in_seconds != nil) { return nil }
                let fraction = remaining_fraction.flatMap { (0...1).contains($0) ? $0 : nil }
                let amount = remaining_amount.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
                guard fraction != nil || amount != nil || disabled == true else { return nil }
                return QuotaWindow(title:label, remaining:fraction.map { $0*100 }, amount:amount,
                                   reset:reset, disabled:disabled ?? false)
            }
        }
    }

    private struct UsageResponse: Decodable {
        let status: String
        let num_turns: Int?
        let command: Command
        struct Command: Decodable {
            let name: String
            let data: Payload
        }
        struct Payload: Decodable {
            let groups: [Group]
            let plan_tier: String?
        }
        struct Group: Decodable { let buckets: [Google.Bucket] }
    }

    /// Only structured quota buckets are retained. Ignore response text and account metadata.
    public static func decodeUsage(_ data: Data, at now: Date) -> QuotaReport? {
        guard data.count <= 1024 * 1024,
              let result = try? JSONDecoder().decode(UsageResponse.self, from: data),
              result.status == "SUCCESS", result.command.name == "usage",
              (result.num_turns ?? 0) == 0 else { return nil }
        let payload = result.command.data
        var values = [String: QuotaWindow]()
        for group in payload.groups {
            for bucket in group.buckets {
                guard let id = QuotaReport.label(bucket.id), values[id] == nil, values.count < 64,
                      let window = bucket.value(bucketTitle(id), now: now) else { return nil }
                values[id] = window
            }
        }
        guard !values.isEmpty else { return nil }
        return QuotaReport(provider: .antigravity, bucket: "antigravity",
                           plan: QuotaReport.planLabel(payload.plan_tier), observed: now,
                           windows: values.keys.sorted().compactMap { values[$0] })
    }

    private static func bucketTitle(_ label: String) -> String {
        label.replacingOccurrences(of: "-weekly", with: " · 7 天")
            .replacingOccurrences(of: "-5h", with: " · 5 小时")
    }

    public static func decode(_ data: Data, provider: ProviderID, at now: Date) -> QuotaReport? {
        guard data.count <= 1024*1024 else { return nil }
        let decoder = JSONDecoder()
        if provider == .claudeCode, let limits = (try? decoder.decode(Claude.self, from:data))?.rate_limits {
            let w = [limits.five_hour?.value("5 小时"), limits.seven_day?.value("7 天"),
                     limits.spend_limit?.value("网关消费上限")].compactMap { $0 }
            guard !w.isEmpty else { return nil }
            return QuotaReport(provider:provider, bucket:"claude-code", plan:nil, observed:now, windows:w)
        }
        if provider == .antigravity, let obj = try? decoder.decode(Google.self, from:data), let quota = obj.quota {
            let windows = quota.keys.sorted().prefix(64).compactMap { key -> QuotaWindow? in
                guard let label = QuotaReport.label(key) else { return nil }
                let title = bucketTitle(label)
                return quota[key]?.value(title, now:now)
            }
            guard !windows.isEmpty else { return nil }
            return QuotaReport(provider:provider, bucket:"antigravity", plan:QuotaReport.planLabel(obj.plan_tier),
                               observed:now, windows:windows)
        }
        return nil
    }

    private static func latestFile(_ dir: URL, _ provider: ProviderID) -> QuotaReport? {
        let files = (try? FileManager.default.contentsOfDirectory(at:dir, includingPropertiesForKeys:nil)) ?? []
        for file in files.filter({ $0.pathExtension == "quota" && $0.lastPathComponent.hasPrefix(provider.rawValue + "-") })
            .sorted(by: { $0.lastPathComponent > $1.lastPathComponent }).prefix(5) {
            guard let size = FileSignature(path:file.path)?.size, size > 0, size <= 128*1024,
                  let data = try? Data(contentsOf:file),
                  let report = try? JSONDecoder().decode(QuotaReport.self, from:data),
                  report.provider == provider else { continue }
            return report
        }
        return nil
    }

    public static func load(_ dir: URL) -> [QuotaReport] {
        [ProviderID.claudeCode, .antigravity].compactMap { latestFile(dir, $0) }
    }

    public static func save(_ report: QuotaReport, to dir: URL) throws {
        let manager = FileManager.default
        try manager.createDirectory(at:dir, withIntermediateDirectories:true, attributes:[.posixPermissions:0o700])
        if let last = latestFile(dir,report.provider), last.plan == report.plan,
           last.windows.count == report.windows.count,
           zip(last.windows,report.windows).allSatisfy({ a,b in
               a.title == b.title && a.remaining == b.remaining && a.amount == b.amount &&
               a.disabled == b.disabled && abs((a.reset ?? .distantPast).timeIntervalSince(b.reset ?? .distantPast)) < 5
           }), report.observed.timeIntervalSince(last.observed) >= 0,
           report.observed.timeIntervalSince(last.observed) < 300 { return }
        let micro = Int64(report.observed.timeIntervalSince1970 * 1_000_000)
        let file = dir.appendingPathComponent("\(report.provider.rawValue)-\(micro)-\(UUID().uuidString).quota")
        try JSONEncoder().encode(report).write(to:file,options:.withoutOverwriting)
        try manager.setAttributes([.posixPermissions:0o600],ofItemAtPath:file.path)
    }
}
