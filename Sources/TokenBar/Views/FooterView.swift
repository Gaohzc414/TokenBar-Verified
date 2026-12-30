import SwiftUI
import TokenBarCore

struct FooterView: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button {
                    if model.showQuotas { model.requestQuota(.manual) }
                    Task { await model.refresh() }
                } label: {
                    Label("刷新", systemImage: "arrow.clockwise")
                }
                .disabled(model.isRefreshing || (model.showQuotas && model.quotaGate.running))

                Picker(model.showQuotas ? "本地刷新" : "自动刷新", selection: $model.refreshInterval) {
                    ForEach(AppModel.intervals, id: \.seconds) { Text($0.title).tag($0.seconds) }
                }
                .fixedSize()

                Spacer()
                Button("退出") { NSApp.terminate(nil) }
            }

            HStack {
                Toggle("开机自启", isOn: Binding(get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) }))
                    .toggleStyle(.checkbox)
                    .disabled(!model.canLaunchAtLogin)
                    .help(model.canLaunchAtLogin ? "下次登录时生效" : "从安装好的 TokenBar.app 启动后可用")
                Spacer()
                Text(status).font(.caption2).foregroundStyle(.secondary)
            }
            if let error = model.launchError {
                Text(error).font(.caption2).foregroundStyle(.red)
            }
        }
        .controlSize(.small)
    }

    private var status: String {
        var parts: [String] = []
        if let updated = model.lastUpdated {
            parts.append("更新于 " + updated.formatted(date: .omitted, time: .shortened))
        }
        if model.stats.skippedLines > 0 { parts.append("跳过 \(model.stats.skippedLines) 行") }
        if model.stats.failedFiles > 0 { parts.append("\(model.stats.failedFiles) 个文件读取失败") }
        return parts.joined(separator: " · ")
    }
}
