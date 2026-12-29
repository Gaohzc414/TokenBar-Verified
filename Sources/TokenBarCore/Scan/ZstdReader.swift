import Foundation
import libzstd

enum ZstdError: Error { case corrupt, truncated }

enum ZstdReader {
    /// 流式解压，边解边交给调用方，不落盘。
    static func read(_ url: URL, _ consume: (Data) -> Void) throws {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        guard let stream = ZSTD_createDStream() else { throw ZstdError.corrupt }
        defer { ZSTD_freeDStream(stream) }
        ZSTD_initDStream(stream)

        var output = [UInt8](repeating: 0, count: ZSTD_DStreamOutSize())
        var status = 0
        var sawData = false

        while let chunk = try handle.read(upToCount: ZSTD_DStreamInSize()), !chunk.isEmpty {
            sawData = true
            try chunk.withUnsafeBytes { raw in
                var input = ZSTD_inBuffer(src: raw.baseAddress, size: raw.count, pos: 0)
                var outputFull = false
                repeat {
                    let produced: Data = try output.withUnsafeMutableBytes { buffer in
                        var out = ZSTD_outBuffer(dst: buffer.baseAddress, size: buffer.count, pos: 0)
                        let code = ZSTD_decompressStream(stream, &out, &input)
                        if ZSTD_isError(code) != 0 { throw ZstdError.corrupt }
                        status = code
                        outputFull = out.pos == out.size
                        return Data(bytes: buffer.baseAddress!, count: out.pos)
                    }
                    if !produced.isEmpty { consume(produced) }
                } while input.pos < input.size || outputFull
            }
        }
        // 返回值非零表示最后一帧还没结束。
        if !sawData || status != 0 { throw ZstdError.truncated }
    }
}
