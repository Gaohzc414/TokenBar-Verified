import AppKit
import TokenBarCore

@main
@MainActor
enum TokenBarApp {
    private static var controller: StatusItemController?

    static func main() {
        let config = AppConfig.resolve()
        if CommandLine.arguments.dropFirst().first == "--audit" {
            let args = Array(CommandLine.arguments.dropFirst(2))
            Task.detached {
                let status = await Audit.run(roots: config.roots, cache: config.cacheURL,
                                             legacy: config.legacyURL, args: args)
                exit(status)
            }
            dispatchMain()
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory) // 不占 Dock

        let arguments = CommandLine.arguments
        if let flag = arguments.firstIndex(of: "--snapshot") {
            guard config.isSandbox, arguments.count > flag + 1 else {
                FileHandle.standardError.write(Data("用法：TOKENBAR_DATA_HOME=<目录> TokenBar --snapshot <输出目录>\n".utf8))
                exit(2)
            }
            let output = URL(fileURLWithPath: arguments[flag + 1], isDirectory: true)
            let model = AppModel(config: config)
            Task {
                do {
                    try await Snapshot.run(model: model, to: output)
                    exit(0)
                } catch {
                    FileHandle.standardError.write(Data("截图失败：\(error)\n".utf8))
                    exit(1)
                }
            }
            app.run()
            return
        }

        // 单实例：已经在运行就直接退出。
        if let id = Bundle.main.bundleIdentifier,
           NSRunningApplication.runningApplications(withBundleIdentifier: id)
               .contains(where: { $0.processIdentifier != getpid() }) {
            exit(0)
        }

        let model = AppModel(config: config)
        controller = StatusItemController(model: model)
        model.start()
        app.run()
    }
}
