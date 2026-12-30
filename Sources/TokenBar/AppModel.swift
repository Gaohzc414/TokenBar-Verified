import AppKit
import Observation
import TokenBarCore

@MainActor @Observable
final class AppModel {
    static let intervals: [(seconds: Int, title: String)] = [
        (0, "关闭"), (30, "30 秒"), (60, "1 分钟"), (300, "5 分钟"), (900, "15 分钟"),
    ]

    var period: Period {
        didSet { defaults.set(period.rawValue, forKey: "period"); recompute() }
    }
    var refreshInterval: Int {
        didSet { defaults.set(refreshInterval, forKey: "refreshInterval"); scheduleTimer() }
    }
    var showCost: Bool {
        didSet { defaults.set(showCost, forKey: "showCost") }
    }

    private(set) var quotas: [QuotaReport] = []
    var showQuotas = false {
        didSet { if showQuotas { requestQuota(.panel) } }
    }
    private(set) var summary = Summary()
    private(set) var todaySummary = Summary()
    private(set) var trend: [DayUsage] = []
    private(set) var stats = ScanStats()
    private(set) var lastUpdated: Date?
    private(set) var isRefreshing = false
    private(set) var launchAtLogin = false
    private(set) var launchError: String?

    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored private var records: [UsageRecord] = []
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var refreshAgain = false
    @ObservationIgnored private let config: AppConfig
    @ObservationIgnored private let store: UsageStore
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let launchAgent: LaunchAgent?

    let providerNames: [ProviderID: String] = Dictionary(
        uniqueKeysWithValues: Providers.all.map { ($0.id, $0.displayName) })

    init(config: AppConfig) {
        self.config = config
        // 缓存可能有十几 MB，编码时每分钟重写一次太浪费。
        store = UsageStore(providers: Providers.all, roots: config.roots, cacheURL: config.cacheURL,
                           saveInterval: .seconds(300), legacyURL: config.legacyURL, readOnly: config.isSandbox, quotaURL: config.quotaURL)
        // 模拟运行不改动真实的偏好设置。
        defaults = config.isSandbox ? UserDefaults(suiteName: "local.tokenbar.verified.sim.\(UUID().uuidString)")! : .standard
        if !config.isSandbox, let old = UserDefaults(suiteName: "local.tokenbar.app") {
            var inherited: [String: Any] = [:]
            for key in ["period", "refreshInterval", "showCost"] { inherited[key] = old.object(forKey: key) }
            defaults.register(defaults: inherited)
        }
        onlineQuota = !config.isSandbox && (defaults.object(forKey: "antigravityOnlineQuota") as? Bool
            ?? Self.hasTokenBarAdapter())
        period = defaults.string(forKey: "period").flatMap(Period.init) ?? .today
        refreshInterval = defaults.object(forKey: "refreshInterval") as? Int ?? 60
        showCost = defaults.object(forKey: "showCost") as? Bool ?? true

        // 只有从 .app 启动且使用真实数据时才允许改开机自启。
        if !config.isSandbox, Bundle.main.bundleURL.pathExtension == "app", let executable = Bundle.main.executablePath {
            let directory = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents")
            launchAgent = LaunchAgent(directory: directory, executablePath: executable)
            launchAtLogin = launchAgent?.isEnabled ?? false
        } else {
            launchAgent = nil
        }
    }

    var onlineQuota: Bool {
        didSet {
            defaults.set(onlineQuota, forKey: "antigravityOnlineQuota")
            quotaMessage = nil
            scheduleQuotaTimer()
            if onlineQuota { requestQuota(.manual) }
        }
    }
    private(set) var quotaMessage: String?
    private(set) var quotaGate = QuotaQueryGate()
    @ObservationIgnored private var quotaTimer: Timer?
    @ObservationIgnored private var lastQuery: QuotaReport?

    private static func hasTokenBarAdapter() -> Bool {
        let file = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".gemini/antigravity-cli/settings.json")
        guard let data = try? Data(contentsOf: file),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let status = json["statusLine"] as? [String: Any],
              let command = status["command"] as? String else { return false }
        return command.contains("/TokenBar Verified.app/Contents/MacOS/TokenBar")
            && command.contains("--capture-quota antigravity")
    }

    private func scheduleQuotaTimer() {
        quotaTimer?.invalidate()
        quotaTimer = nil
        guard onlineQuota, !config.isSandbox else { return }
        let timer = Timer(timeInterval: 300, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.requestQuota(.periodic) }
        }
        RunLoop.main.add(timer, forMode: .common)
        quotaTimer = timer
    }

    func requestQuota(_ trigger: QuotaQueryGate.Trigger) {
        guard quotaGate.begin(trigger, now: now, enabled: onlineQuota && !config.isSandbox) else { return }
        quotaMessage = nil
        Task {
            defer { quotaGate.finish() }
            let directory = config.quotaURL
            do {
                let report = try await Task.detached(priority: .utility) {
                    guard let path = AntigravityUsage.executable() else { throw AntigravityUsage.Failure.missing }
                    return try AntigravityUsage.query(executable: path)
                }.value
                guard onlineQuota else { return }
                lastQuery = report
                quotas = QuotaReport.latest(quotas + [report], at: now)
                onChange?()
                do {
                    try await Task.detached(priority: .utility) {
                        try QuotaFeed.save(report, to: directory)
                    }.value
                } catch {
                    quotaMessage = "已更新，未能保存到本机"
                }
            } catch {
                guard onlineQuota else { return }
                switch error {
                case AntigravityUsage.Failure.missing: quotaMessage = "未找到 agy，请安装 Antigravity CLI"
                case AntigravityUsage.Failure.timeout: quotaMessage = "查询超时，仍显示本地记录"
                case AntigravityUsage.Failure.invalid: quotaMessage = "未收到有效额度，仍显示本地记录"
                default: quotaMessage = "查询失败，请检查网络和 agy 登录状态"
                }
            }
        }
    }

    var canLaunchAtLogin: Bool { launchAgent != nil }
    var now: Date { config.fixedNow ?? Date() }
    var hasSources: Bool { stats.filesByProvider.values.contains { $0 > 0 } || !records.isEmpty }

    func start() {
        scheduleQuotaTimer()
        requestQuota(.periodic)
        scheduleTimer()
        for name in [Notification.Name.NSCalendarDayChanged, .NSSystemTimeZoneDidChange] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in await self?.refresh() }
            }
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.requestQuota(.panel)
                    await self?.refresh()
                }
            }
        Task { await refresh() }
    }

    /// 同时到达的多次刷新合并：进行中时只记一个“再来一次”。
    func refresh() async {
        if isRefreshing {
            refreshAgain = true
            return
        }
        isRefreshing = true
        repeat {
            refreshAgain = false
            let result = await store.refresh()
            records = result.records
            stats = result.stats
            quotas = QuotaReport.latest(result.quotas + (lastQuery.map { [$0] } ?? []), at: now)
            lastUpdated = Date()
            recompute()
        } while refreshAgain
        isRefreshing = false
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        guard let launchAgent else { return }
        do {
            try launchAgent.setEnabled(enabled)
            launchError = nil
        } catch {
            launchError = "无法修改开机自启：\(error.localizedDescription)"
        }
        launchAtLogin = launchAgent.isEnabled
    }

    private func recompute() {
        let now = now
        let calendar = Calendar.current
        summary = Aggregator.summarize(records, period: period, now: now, calendar: calendar)
        todaySummary = period == .today ? summary
            : Aggregator.summarize(records, period: .today, now: now, calendar: calendar)
        trend = Aggregator.dailyTrend(records, providers: Providers.all.map(\.id), now: now, calendar: calendar)
        onChange?()
    }

    private func scheduleTimer() {
        timer?.invalidate()
        timer = nil
        guard refreshInterval > 0 else { return }
        let timer = Timer(timeInterval: TimeInterval(refreshInterval), repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.refresh() }
        }
        timer.tolerance = Double(refreshInterval) * 0.1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }
}
