import Foundation

/// 各 Provider 要扫描的目录。必须由调用方显式传入，库内没有指向主目录的默认值。
public struct DataRoots: Sendable {
    public var directories: [ProviderID: [URL]]
    public init(directories: [ProviderID: [URL]]) { self.directories = directories }

    /// 按给定的主目录和环境变量推导真实数据目录。
    public static func standard(home: URL, environment: [String: String]) -> DataRoots {
        func dir(_ key: String, default fallback: String) -> URL {
            if let value = environment[key], !value.isEmpty { return URL(fileURLWithPath: value, isDirectory: true) }
            return home.appendingPathComponent(fallback, isDirectory: true)
        }
        var claude = [dir("CLAUDE_CONFIG_DIR", default: ".claude").appendingPathComponent("projects")]
        if environment["CLAUDE_CONFIG_DIR", default: ""].isEmpty {
            claude.append(home.appendingPathComponent(".config/claude/projects", isDirectory: true))
        }
        let codex = dir("CODEX_HOME", default: ".codex")
        let antigravity = ["antigravity", "antigravity-cli", "antigravity-ide"].map {
            home.appendingPathComponent(".gemini/\($0)/conversations", isDirectory: true)
        }
        return DataRoots(directories: [
            .antigravity: antigravity,
            .claudeCode: claude,
            .codex: [codex.appendingPathComponent("sessions"), codex.appendingPathComponent("archived_sessions")],
        ])
    }

    /// 模拟数据目录布局：<root>/claude/projects、<root>/codex/{sessions,archived_sessions}
    /// 与 <root>/antigravity/conversations。
    public static func sandbox(_ root: URL) -> DataRoots {
        DataRoots(directories: [
            .antigravity: [root.appendingPathComponent("antigravity/conversations")],
            .claudeCode: [root.appendingPathComponent("claude/projects")],
            .codex: [root.appendingPathComponent("codex/sessions"),
                     root.appendingPathComponent("codex/archived_sessions")],
        ])
    }
}

public struct SourceFile: Hashable, Sendable {
    public var url: URL
    /// 缓存键：去掉 .zst 后缀的路径，压缩前后视为同一个会话文件。
    public var key: String
    public var isCompressed: Bool
    /// 内容的一部分放在旁边文件里时（如 SQLite 的 -wal），它们变化也算本文件变化。
    public var companions: [URL] = []

    public init(url: URL) {
        self.url = url
        self.isCompressed = url.pathExtension == "zst"
        self.key = isCompressed ? url.deletingPathExtension().path : url.path
    }
}

/// 续读同一文件时需要带上的解析状态。
public struct ParserState: Codable, Hashable, Sendable {
    public var sessionID: String?
    public var parentSessionID: String?
    public var model: String?
    public var previousTotals: [Int]?
    public var quotas: [QuotaReport]?
    public var parentThreadID: String?
    public var unknownTotals: Int?
    public var ambiguousGaps: Int?
    public init() {}
}

public enum LineResult: Equatable, Sendable {
    case record(UsageRecord)
    /// 与用量无关的行。
    case ignored
    /// 看起来相关但无法解析。
    case malformed
}

public protocol LineParser {
    var state: ParserState { get }
    mutating func parse(_ line: Data) -> LineResult
}

public protocol UsageProvider: Sendable {
    var id: ProviderID { get }
    var displayName: String { get }
    /// 解析规则变化时加一，已缓存的文件会重新解析。
    var parserVersion: Int { get }
    func discoverFiles(in roots: DataRoots) -> [SourceFile]
}

/// 逐行追加的日志（JSONL）。
public protocol LineLogProvider: UsageProvider {
    /// 是否要读取 .jsonl.zst。
    var readsCompressedFiles: Bool { get }
    func makeParser(for file: SourceFile, resuming state: ParserState?) -> any LineParser
}

public struct DatabaseReading: Sendable {
    public var records: [UsageRecord] = []
    public var skipped = 0
    public init() {}
}

/// 原地改写的数据库：变化时整个重读，读到的记录与缓存合并。
public protocol DatabaseProvider: UsageProvider {
    func read(_ file: SourceFile) throws -> DatabaseReading
}

extension LineLogProvider {
    public var readsCompressedFiles: Bool { false }

    public func discoverFiles(in roots: DataRoots) -> [SourceFile] {
        var found: [String: SourceFile] = [:]
        for root in roots.directories[id] ?? [] {
            guard let walker = FileManager.default.enumerator(
                at: root.resolvingSymlinksInPath(), includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsPackageDescendants]) else { continue }
            for case let url as URL in walker {
                let name = url.lastPathComponent
                let plain = name.hasSuffix(".jsonl")
                guard plain || (readsCompressedFiles && name.hasSuffix(".jsonl.zst")),
                      (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
                let file = SourceFile(url: url)
                // 同时存在 .jsonl 与 .zst 时只读未压缩的那份。
                if let existing = found[file.key], !existing.isCompressed { continue }
                found[file.key] = file
            }
        }
        return found.values.sorted { $0.key < $1.key }
    }
}
