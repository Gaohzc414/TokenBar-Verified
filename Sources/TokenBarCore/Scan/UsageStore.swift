import Foundation

public struct ScanStats: Equatable, Sendable {
    public var filesByProvider: [ProviderID: Int] = [:]
    public var parsedFiles = 0
    public var resumedFiles = 0
    public var failedFiles = 0
    public var skippedLines = 0
    public var unclassified = 0
    public var ambiguousGaps = 0
    public var undated = 0
    public var saveFailed = false
    public init() {}
}

public struct ScanResult: Sendable {
    /// 已去重。
    public var records: [UsageRecord]
    public var stats: ScanStats
    public var quotas: [QuotaReport]
}

/// 扫描、缓存与去重的唯一入口。actor 保证同一时间只有一次扫描。
public actor UsageStore {
    private let providers: [any UsageProvider]
    private let roots: DataRoots
    private let cacheURL: URL
    private let saveInterval: Duration
    private let legacyURL: URL?
    private let quotaURL: URL?
    private let readOnly: Bool
    private var dirty = Set<String>()
    private var persisted: [String: FileEntry] = [:]
    private var cache: UsageCache?
    private var needsSave = false
    private var lastSave: ContinuousClock.Instant?

    /// saveInterval：两次写缓存的最短间隔。没写盘的部分下次启动时会从日志重新解析。
    public init(providers: [any UsageProvider], roots: DataRoots, cacheURL: URL, saveInterval: Duration = .zero,
                legacyURL: URL? = nil, readOnly: Bool = false, quotaURL: URL? = nil) {
        self.providers = providers
        self.roots = roots
        self.cacheURL = cacheURL
        self.saveInterval = saveInterval
        self.legacyURL = legacyURL
        self.quotaURL = quotaURL
        self.readOnly = readOnly
    }

    public func refresh() -> ScanResult {
        var cache: UsageCache
        if let existing = self.cache {
            cache = existing
        } else {
            cache = UsageCache.load(from: cacheURL, legacyURL: legacyURL)
            if !cache.firstImport { persisted = cache.files }
            if cache.firstImport {
                dirty.formUnion(cache.files.keys)
                needsSave = true
            }
        }
        var stats = ScanStats()

        for provider in providers {
            let files = provider.discoverFiles(in: roots)
            stats.filesByProvider[provider.id] = files.count
            for file in files {
                autoreleasepool {
                    switch ScanEngine.scan(file, provider: provider, previous: cache.files[file.key]) {
                    case .unchanged:
                        break
                    case .failed:
                        stats.failedFiles += 1
                    case .parsed(let entry, let resumed):
                        cache.files[file.key] = entry
                        dirty.insert(file.key)
                        needsSave = true
                        stats.parsedFiles += 1
                        if resumed { stats.resumedFiles += 1 }
                    }
                }
            }
        }
        self.cache = cache

        // 源文件已删除的条目保留在缓存里（Claude Code 默认 30 天清理记录）。
        let due = lastSave.map { ContinuousClock.now - $0 >= saveInterval } ?? true
        if needsSave && due && !readOnly {
            do {
                try cache.save(to: cacheURL, dirty: dirty, previous: persisted)
                persisted = cache.files
                dirty = []
                needsSave = false
                lastSave = .now
            } catch { stats.saveFailed = true }
        }

        var threads: [String: String] = [:]
        var parents: [String: String] = [:]
        for entry in cache.files.values {
            stats.skippedLines += entry.skippedLines
            stats.unclassified += entry.state.unknownTotals ?? 0
            stats.ambiguousGaps += entry.state.ambiguousGaps ?? 0
            if let id = entry.state.sessionID, let owner = entry.state.parentThreadID { threads[id] = owner }
            if let session = entry.state.sessionID, let parent = entry.state.parentSessionID { parents[session] = parent }
        }
        // 固定遍历顺序，让平局时的结果稳定。
        let all = cache.files.keys.sorted().lazy.flatMap { cache.files[$0]!.records }
        let records = Deduplicator.deduplicate(all, parents: parents, threads: threads)
        stats.undated = records.filter { $0.undated == true }.count
        let reports = cache.files.keys.sorted().flatMap { cache.files[$0]?.state.quotas ?? [] }
            + (quotaURL.map(QuotaFeed.load) ?? [])
        return ScanResult(records: records, stats: stats, quotas: reports)
    }
}
