import Foundation

/// 把任意分块的字节流切成完整的行。末尾没有换行的半行不会交出，也不计入已消费字节。
struct LineSplitter {
    /// 超过这个长度的行直接丢弃，避免异常文件占满内存。
    let maxLineLength: Int
    private(set) var consumed = 0
    private(set) var oversized = 0
    private var pending = Data()
    private var discarding = false
    private var discardedBytes = 0

    init(maxLineLength: Int = 64 * 1024 * 1024) { self.maxLineLength = maxLineLength }

    mutating func feed(_ chunk: Data, _ emit: (Data) -> Void) {
        var start = chunk.startIndex
        while let newline = chunk[start...].firstIndex(of: 0x0A) {
            let piece = chunk[start..<newline]
            if discarding {
                consumed += discardedBytes + piece.count + 1
                discarding = false
                discardedBytes = 0
                oversized += 1
            } else if pending.count + piece.count > maxLineLength {
                consumed += pending.count + piece.count + 1
                pending.removeAll()
                oversized += 1
            } else {
                var line = pending
                line.append(piece)
                pending.removeAll(keepingCapacity: true)
                consumed += line.count + 1
                if !line.isEmpty { emit(line) }
            }
            start = chunk.index(after: newline)
        }
        let rest = chunk[start...]
        if discarding {
            discardedBytes += rest.count
        } else if pending.count + rest.count > maxLineLength {
            discarding = true
            discardedBytes = pending.count + rest.count
            pending.removeAll()
        } else {
            pending.append(rest)
        }
    }
}

enum LineReader {
    static let chunkSize = 256 * 1024

    /// 从 offset 开始读取完整行，返回下次续读的偏移量。
    static func read(_ url: URL, from offset: UInt64, splitter: inout LineSplitter,
                     _ emit: (Data) -> Void) throws -> UInt64 {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        try handle.seek(toOffset: offset)
        while true {
            let more = try autoreleasepool { () throws -> Bool in
                guard let chunk = try handle.read(upToCount: chunkSize), !chunk.isEmpty else { return false }
                splitter.feed(chunk, emit)
                return true
            }
            if !more { break }
        }
        return offset + UInt64(splitter.consumed)
    }
}
