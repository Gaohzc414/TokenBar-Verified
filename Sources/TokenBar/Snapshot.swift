import AppKit
import SwiftUI
import TokenBarCore

/// 开发用：把面板离屏渲染成 PNG。只在模拟数据目录下可用。
@MainActor
enum Snapshot {
    static func run(model: AppModel, to directory: URL) async throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        await model.refresh()
        print("菜单栏：\(StatusItemController.title(for: model))")
        print(StatusItemController.tooltip(for: model))

        model.showQuotas = true
        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let file = directory.appendingPathComponent("quota-\(name).png")
            try render(model:model,appearance:appearance).write(to:file,options:.withoutOverwriting)
        }
        model.showQuotas = false
        for period in [Period.today, .all] {
            model.period = period
            for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                let file = directory.appendingPathComponent("popover-\(period.rawValue)-\(name).png")
                try render(model: model, appearance: appearance).write(to: file, options: .withoutOverwriting)
                print("已写入 \(file.path)")
            }
        }
    }

    private static func render(model: AppModel, appearance: NSAppearance.Name) throws -> Data {
        let view = NSHostingView(rootView: PopoverView(model: model)
            .background(Color(nsColor: .windowBackgroundColor)))
        let window = NSWindow(contentRect: NSRect(x: -10_000, y: -10_000, width: 360, height: 600),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: appearance)
        window.contentView = view
        window.setContentSize(view.fittingSize)
        view.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw CocoaError(.fileWriteUnknown) }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        guard let data = bitmap.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
        return data
    }
}
