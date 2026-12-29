import AppKit
import TokenBarCore

@main
@MainActor
enum TokenBarApp {
    private static var controller: StatusItemController?

    static func main() {
        let config = AppConfig.resolve()
        let arguments = CommandLine.arguments
        if arguments.dropFirst().first == "--capture-quota" {
            guard arguments.count == 3 else { exit(2) }
            let provider = ProviderID(rawValue: arguments[2])
            guard provider == .claudeCode || provider == .antigravity else { exit(2) }
            let now = config.fixedNow ?? Date()
            var input = Data()
            while input.count <= 1024*1024 {
                guard let chunk = try? FileHandle.standardInput.read(upToCount: 16384), !chunk.isEmpty else { break }
                input.append(chunk)
            }
            guard let report = QuotaFeed.decode(input, provider:provider, at:now) else { return }
            do { try QuotaFeed.save(report, to:config.quotaURL) }
            catch { exit(1) }
            print(report.windows.prefix(3).map { $0.title + " " + $0.short(at:now) }.joined(separator:" · "))
            return
        }
        if arguments.dropFirst().first == "--quota" {
            Task.detached {
                let scan = await UsageStore(providers: Providers.all, roots:config.roots, cacheURL:config.cacheURL,
                    legacyURL:config.legacyURL, readOnly:true, quotaURL:config.quotaURL).refresh()
                let now = config.fixedNow ?? Date()
                let reports = QuotaReport.latest(scan.quotas, at:now)
                let fmt = ISO8601DateFormatter()
                if reports.isEmpty { print("暂无本地额度快照") }
                for item in reports {
                    print(item.provider.rawValue, item.bucket, item.plan ?? "-", fmt.string(from:item.observed),
                          item.stale(at:now) ? "stale" : "recent")
                    for window in item.windows {
                        print(window.title, window.short(at:now), window.reset.map { fmt.string(from:$0) } ?? "-")
                    }
                }
                exit(scan.stats.failedFiles == 0 ? 0 : 1)
            }
            dispatchMain()
        }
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
