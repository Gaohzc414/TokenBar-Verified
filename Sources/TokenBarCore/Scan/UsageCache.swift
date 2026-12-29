import Foundation

/// 单个日志文件的解析结果。只含数字、模型名与会话标识。
struct FileEntry: Codable, Equatable {
    var provider: ProviderID
    var parserVersion: Int
    var isCompressed: Bool
    var size: Int64
    var modified: Int64
    var inode: UInt64
    /// 已解析到的完整行末尾（仅未压缩文件）。
    var offset: UInt64
    /// offset 之前最后一段字节的指纹，用来确认文件只是被追加。
    var tailHash: UInt64
    var state: ParserState
    var records: [UsageRecord]
    var skippedLines: Int
}

/// 原版 cache.json 永远只读。新版保存独立且不可覆盖的增量批次。
/// 日志追加时只保存新后缀，文件改写时保存发生变化的部分。
struct UsageCache {
    var files: [String: FileEntry] = [:]
    var firstImport = false

    private struct Legacy: Decodable { var schema: Int; var files: [String: FileEntry] }
    private struct Change: Codable {
        var prefix: Int
        var entry: FileEntry
    }

    static func load(from directory: URL, legacyURL: URL?) -> UsageCache {
        var result = UsageCache()
        let fm = FileManager.default
        let items = (try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for url in items.filter({ $0.pathExtension == "batch" }).sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            guard let data = try? Data(contentsOf: url),
                  let batch = try? JSONDecoder().decode([String: Change].self, from: data) else { continue }
            for (path, change) in batch {
                var next = change.entry
                if change.prefix > 0 {
                    guard let old = result.files[path], old.records.count >= change.prefix else { continue }
                    next.records = Array(old.records.prefix(change.prefix)) + next.records
                }
                result.files[path] = next
            }
        }
        if result.files.isEmpty, let url = legacyURL, let data = try? Data(contentsOf: url),
           let v1 = try? JSONDecoder().decode(Legacy.self, from: data), v1.schema == 1 {
            result.files = v1.files
            result.firstImport = true
        }
        return result
    }

    func save(to directory: URL, dirty: Set<String>, previous: [String: FileEntry]) throws {
        guard !dirty.isEmpty else { return }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        var batch: [String: Change] = [:]
        for path in dirty {
            guard var entry = files[path] else { continue }
            let prior = previous[path]?.records ?? []
            var prefix = 0
            while prefix < min(prior.count, entry.records.count), prior[prefix] == entry.records[prefix] {
                prefix += 1
            }
            entry.records = Array(entry.records.dropFirst(prefix))
            batch[path] = Change(prefix: prefix, entry: entry)
        }
        let micros = Int64(Date().timeIntervalSince1970 * 1_000_000)
        let url = directory.appendingPathComponent("\(micros)-\(UUID().uuidString).batch")
        let bytes = try JSONEncoder().encode(batch)
        try bytes.write(to: url, options: .withoutOverwriting)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
