import Foundation

/// 开机自启：独立的 LaunchAgent，停用时将原文件改名留存，下次登录时生效。
public struct LaunchAgent: Sendable {
    public static let label = "local.tokenbar.verified"

    public var directory: URL
    public var executablePath: String

    public init(directory: URL, executablePath: String) {
        self.directory = directory
        self.executablePath = executablePath
    }

    public var plistURL: URL { directory.appendingPathComponent("\(Self.label).plist") }

    public var isEnabled: Bool { FileManager.default.fileExists(atPath: plistURL.path) }

    public func setEnabled(_ enabled: Bool) throws {
        let manager = FileManager.default
        guard enabled else {
            if isEnabled {
                let saved = plistURL.appendingPathExtension("disabled-\(UUID().uuidString)")
                try manager.moveItem(at: plistURL, to: saved)
            }
            return
        }
        if isEnabled { return }
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        let plist: [String: Any] = [
            "Label": Self.label,
            "ProgramArguments": [executablePath],
            "RunAtLoad": true,
            "ProcessType": "Interactive",
        ]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: plistURL, options: .withoutOverwriting)
    }
}
