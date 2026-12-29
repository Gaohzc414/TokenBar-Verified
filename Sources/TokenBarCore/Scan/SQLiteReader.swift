import Foundation
import SQLite3

struct SQLiteError: Error { var code: Int32 }

/// 只读打开别人的数据库，并尽量不在它旁边留下任何文件。
final class SQLiteReader {
    private var handle: OpaquePointer?

    init(url: URL) throws {
        // 没有待合并的 WAL 时用 immutable：普通只读打开 WAL 模式的库会新建 -wal/-shm。
        let walSize = FileSignature(path: url.path + "-wal")?.size ?? 0
        let query = walSize > 0 ? "?mode=ro" : "?mode=ro&immutable=1"
        let code = sqlite3_open_v2(url.absoluteString + query, &handle, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil)
        guard code == SQLITE_OK else {
            sqlite3_close(handle)
            throw SQLiteError(code: code)
        }
        sqlite3_busy_timeout(handle, 200)
        // 同一快照读取步骤和生成表，阻止并发写入造成表间错位。
        guard sqlite3_exec(handle, "BEGIN", nil, nil, nil) == SQLITE_OK else {
            throw SQLiteError(code: sqlite3_errcode(handle))
        }
    }

    deinit { sqlite3_close(handle) }

    func rows(_ sql: String, _ body: (Row) -> Void) throws {
        var statement: OpaquePointer?
        var code = sqlite3_prepare_v2(handle, sql, -1, &statement, nil)
        guard code == SQLITE_OK else { throw SQLiteError(code: code) }
        defer { sqlite3_finalize(statement) }
        while true {
            code = sqlite3_step(statement)
            guard code == SQLITE_ROW else { break }
            autoreleasepool { body(Row(statement: statement)) }
        }
        guard code == SQLITE_DONE else { throw SQLiteError(code: code) }
    }

    struct Row {
        let statement: OpaquePointer?

        func int(_ column: Int32) -> Int64 { sqlite3_column_int64(statement, column) }

        func blob(_ column: Int32) -> Data {
            guard let bytes = sqlite3_column_blob(statement, column) else { return Data() }
            return Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, column)))
        }
    }
}
