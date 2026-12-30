import AppKit
import SwiftUI
import TokenBarCore

@MainActor
final class StatusItemController: NSObject {
    private let model: AppModel
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let popover = NSPopover()

    init(model: AppModel) {
        self.model = model
        super.init()

        let hosting = NSHostingController(rootView: PopoverView(model: model))
        hosting.sizingOptions = .preferredContentSize
        popover.contentViewController = hosting
        popover.behavior = .transient

        if let button = statusItem.button {
            let image = NSImage(systemSymbolName: "chart.bar.fill", accessibilityDescription: "TokenBar")
            image?.isTemplate = true
            button.image = image
            button.imagePosition = .imageLeading
            button.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
            button.target = self
            button.action = #selector(toggle)
        }
        model.onChange = { [weak self] in self?.update() }
        update()
    }

    private func update() {
        guard let button = statusItem.button else { return }
        button.title = " " + Self.title(for: model)
        button.toolTip = Self.tooltip(for: model)
    }

    static func title(for model: AppModel) -> String {
        model.lastUpdated == nil ? "…" : TokenFormatter.compact(model.todaySummary.totals.headline)
    }

    static func tooltip(for model: AppModel) -> String {
        let today = model.todaySummary
        var lines = ["今日 \(TokenFormatter.compact(today.totals.headline))（不含缓存读取 "
            + "\(TokenFormatter.compact(today.totals.cacheRead))）"]
        lines += today.byModel.prefix(6).map { share in
            "\(share.label)：输入 \(TokenFormatter.compact(share.tokens.input + share.tokens.cacheWrite))"
                + " · 输出 \(TokenFormatter.compact(share.tokens.output))"
        }
        if today.byModel.isEmpty { lines.append("今天还没有用量") }
        let now = model.now
        for item in model.quotas.prefix(model.refreshInterval > 0 ? 4 : 0) {
            let name = model.providerNames[item.provider] ?? item.provider.rawValue
            let group = item.bucket == item.provider.rawValue ? "" : " " + item.bucket
            let values = item.windows.prefix(3).map { $0.title + " " + $0.short(at:now) }
            lines.append(name + group + (item.stale(at:now) ? "（旧快照）" : "") + " · " + values.joined(separator:" · "))
        }
        return lines.joined(separator: "\n")
    }

    @objc private func toggle() {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            NSApp.activate(ignoringOtherApps: true)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
            if model.showQuotas { model.requestQuota(.panel) }
            Task { await model.refresh() }
        }
    }
}
