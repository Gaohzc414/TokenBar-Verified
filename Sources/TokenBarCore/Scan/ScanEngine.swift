import Foundation

struct FileSignature: Equatable {
    var size: Int64
    var modified: Int64
    var inode: UInt64

    init?(path: String) {
        var info = stat()
        guard stat(path, &info) == 0 else { return nil }
        size = Int64(info.st_size)
        modified = Int64(info.st_mtimespec.tv_sec) * 1_000_000_000 + Int64(info.st_mtimespec.tv_nsec)
        inode = UInt64(info.st_ino)
    }

    init?(file: SourceFile) {
        self.init(path: file.url.path)
        for companion in file.companions {
            guard let extra = FileSignature(path: companion.path), extra.size > 0 else { continue }
            size += extra.size
            modified = max(modified, extra.modified)
        }
    }
}

enum ScanOutcome {
    case unchanged
    case parsed(FileEntry, resumed: Bool)
    /// 读不了（权限、压缩包损坏等）：保留旧缓存，下次再试。
    case failed
}

enum ScanEngine {
    static let tailLength: UInt64 = 4096

    static func scan(_ file: SourceFile, provider: any UsageProvider, previous: FileEntry?) -> ScanOutcome {
        // 先记下签名再读内容：读取期间的追加会让下次签名不同，从而被续读。
        guard let signature = FileSignature(file: file) else { return .failed }
        let sameParser = previous?.parserVersion == provider.parserVersion && previous?.isCompressed == file.isCompressed

        if let previous, sameParser, previous.size == signature.size,
           previous.modified == signature.modified, previous.inode == signature.inode {
            return .unchanged
        }

        if let database = provider as? any DatabaseProvider {
            return read(file, database: database, signature: signature, previous: previous)
        }
        guard let provider = provider as? any LineLogProvider else { return .failed }

        var resumable: FileEntry?
        if let previous, sameParser, !file.isCompressed, previous.inode == signature.inode,
           signature.size > previous.size, previous.offset <= UInt64(signature.size),
           tailHash(file.url, upTo: previous.offset) == previous.tailHash {
            resumable = previous
        }

        var parser = provider.makeParser(for: file, resuming: resumable?.state)
        var records = resumable?.records ?? []
        var skipped = resumable?.skippedLines ?? 0
        var splitter = LineSplitter()
        let consume: (Data) -> Void = { line in
            switch parser.parse(line) {
            case .record(let record): records.append(record)
            case .malformed: skipped += 1
            case .ignored: break
            }
        }

        var offset: UInt64 = 0
        do {
            if file.isCompressed {
                try ZstdReader.read(file.url) { splitter.feed($0, consume) }
            } else {
                offset = try LineReader.read(file.url, from: resumable?.offset ?? 0, splitter: &splitter, consume)
            }
        } catch {
            return .failed
        }

        let entry = FileEntry(
            provider: provider.id, parserVersion: provider.parserVersion, isCompressed: file.isCompressed,
            size: signature.size, modified: signature.modified, inode: signature.inode,
            offset: offset, tailHash: file.isCompressed ? 0 : tailHash(file.url, upTo: offset),
            state: parser.state, records: Deduplicator.compact(records), skippedLines: skipped + splitter.oversized)
        return .parsed(entry, resumed: resumable != nil)
    }

    private static func read(_ file: SourceFile, database: any DatabaseProvider, signature: FileSignature,
                             previous: FileEntry?) -> ScanOutcome {
        guard var reading = try? database.read(file) else { return .failed }
        // 会话回退后仍保留已发生的用量。v1 与 v2 都使用响应 ID。
        if let previous, previous.provider == database.id {
            let current = Set(reading.records.map(\.dedupKey))
            reading.records += previous.records.filter { !current.contains($0.dedupKey) }
        }
        return .parsed(FileEntry(
            provider: database.id, parserVersion: database.parserVersion, isCompressed: false,
            size: signature.size, modified: signature.modified, inode: signature.inode,
            offset: 0, tailHash: 0, state: ParserState(), records: Deduplicator.compact(reading.records),
            skippedLines: reading.skipped), resumed: false)
    }

    /// FNV-1a，覆盖 offset 之前最多 4 KB。
    static func tailHash(_ url: URL, upTo offset: UInt64) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        guard offset > 0, let handle = try? FileHandle(forReadingFrom: url) else { return hash }
        defer { try? handle.close() }
        let length = min(offset, tailLength)
        guard (try? handle.seek(toOffset: offset - length)) != nil,
              let data = try? handle.read(upToCount: Int(length)) else { return 0 }
        for byte in data {
            hash ^= UInt64(byte)
            hash &*= 0x0000_0100_0000_01b3
        }
        return hash
    }
}
