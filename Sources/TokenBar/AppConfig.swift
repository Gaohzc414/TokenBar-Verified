import Foundation
import TokenBarCore

/// 运行环境：真实数据目录，或 TOKENBAR_DATA_HOME 指定的模拟目录。
struct AppConfig: Sendable {
    var roots: DataRoots
    var cacheURL: URL
    var legacyURL: URL?
    var quotaURL: URL
    var isSandbox: Bool
    var fixedNow: Date?

    static func resolve(environment: [String: String] = ProcessInfo.processInfo.environment) -> AppConfig {
        let manager = FileManager.default
        if let path = environment["TOKENBAR_DATA_HOME"], !path.isEmpty {
            let root = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
            let cache = manager.temporaryDirectory.appendingPathComponent("tokenbar-verified-sandbox-\(UUID().uuidString)")
            let now = environment["TOKENBAR_NOW"].flatMap { try? Date.ISO8601FormatStyle().parse($0) }
            return AppConfig(roots: .sandbox(root), cacheURL: cache, quotaURL: root.appendingPathComponent("quota"), isSandbox: true, fixedNow: now)
        }
        #if DEBUG
        // 开发构建绝不碰真实日志。
        FileHandle.standardError.write(Data("调试构建必须设置 TOKENBAR_DATA_HOME（模拟数据目录）。\n".utf8))
        exit(2)
        #else
        let support = manager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return AppConfig(roots: .standard(home: manager.homeDirectoryForCurrentUser, environment: environment),
                         cacheURL: support.appendingPathComponent("TokenBar Verified/Batches"),
                         legacyURL: support.appendingPathComponent("TokenBar/cache.json"),
                         quotaURL: support.appendingPathComponent("TokenBar Verified/Quota"),
                         isSandbox: false, fixedNow: nil)
        #endif
    }
}
