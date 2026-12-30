import SwiftUI
import TokenBarCore

struct QuotaView: View {
    @Bindable var model: AppModel
    private let order: [ProviderID] = [.codex, .claudeCode, .antigravity]

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { _ in
            let now = model.now
            VStack(alignment: .leading, spacing: 5) {
                Toggle("Antigravity 联网查询", isOn: $model.onlineQuota)
                    .toggleStyle(.switch).controlSize(.small)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .help("通过本机 agy usage --json 查询额度，无需打开终端。")
                if model.quotaGate.running && model.onlineQuota {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.mini)
                        Text("正在查询 Antigravity 额度…")
                    }.font(.caption).foregroundStyle(.secondary)
                } else if let message = model.quotaMessage {
                    Text(message).font(.caption).foregroundStyle(.orange)
                } else {
                    Text(model.onlineQuota ? "每 5 分钟查询一次，打开面板时按需更新。" : "仅显示本机记录，开启后每 5 分钟查询一次。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(order, id: \.self) { provider in
                        let reports = model.quotas.filter { $0.provider == provider }
                        if reports.isEmpty {
                            if model.lastUpdated == nil {
                                ProgressView("正在读取额度…").controlSize(.small)
                            } else {
                                MissingQuota(name: model.providerNames[provider] ?? provider.rawValue, provider:provider)
                            }
                        } else {
                            ForEach(reports) { report in
                                QuotaCard(report:report, name:model.providerNames[provider] ?? provider.rawValue, now:now)
                            }
                        }
                    }
                    Text("各卡片标注额度获取时间。Codex 和 Claude Code 仅从本机读取。")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                }
                .padding(.trailing, 5)
                .frame(maxWidth:.infinity, alignment:.leading)
            }
            .frame(height: model.quotas.count > 2 ? 496 : (model.quotas.count > 1 ? 414 : 360))
        }
    }
}

private struct QuotaCard: View {
    let report: QuotaReport
    let name: String
    let now: Date
    var body: some View {
        VStack(alignment:.leading, spacing:12) {
            HStack(spacing:7) {
                Circle().fill(report.provider.color).frame(width:8, height:8)
                Text(name).font(.headline)
                if let plan = report.plan {
                    Text(plan).font(.caption.weight(.semibold)).lineLimit(1)
                        .padding(.horizontal,7).padding(.vertical,2)
                        .background(report.provider.color.opacity(0.16),in:Capsule())
                        .help(plan)
                }
                Spacer(minLength:4)
                Text(report.observed, format:.dateTime.month().day().hour().minute())
                    .font(.caption2).foregroundStyle(.secondary)
            }
            if report.stale(at:now) {
                Label("数据已超过 15 分钟，仅供参考",systemImage:"clock")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if report.provider == .codex {
                Text(report.bucket == "codex" ? "Codex 共享额度" : "额度组 · " + report.bucket)
                    .font(.caption).foregroundStyle(.secondary)
            }
            ForEach(Array(report.windows.enumerated()), id:\.offset) { _, window in
                windowView(window)
            }
        }
        .padding(12)
        .frame(maxWidth:.infinity, alignment:.leading)
        .background(Color.primary.opacity(0.05),in:RoundedRectangle(cornerRadius:12))
    }

    @ViewBuilder
    private func windowView(_ w: QuotaWindow) -> some View {
        let available = !w.disabled && !w.expired(at:now)
        VStack(alignment:.leading,spacing:5) {
            HStack {
                Text(w.title).font(.subheadline.weight(.medium)).lineLimit(2).help(w.title)
                Spacer(minLength:4)
                Text(w.short(at:now)).font(.subheadline.weight(.semibold)).monospacedDigit()
                    .foregroundStyle(available ? Color.primary : Color.secondary)
            }
            if available, let remaining = w.remaining {
                let tint: Color = remaining <= 10 ? .red : (remaining <= 25 ? .orange : report.provider.color)
                GeometryReader { proxy in
                    Capsule().fill(Color.primary.opacity(0.10))
                        .overlay(alignment:.leading) {
                            Capsule().fill(tint).frame(width:proxy.size.width * CGFloat(remaining / 100))
                        }
                }.frame(height:6).accessibilityHidden(true)
            }
            if available {
                HStack(spacing:4) {
                    if let remain = w.remaining { Text("已用 " + QuotaWindow.percentage(100-remain)) }
                    Spacer(minLength:0)
                    if let reset = w.reset {
                        Text(reset.formatted(.dateTime.month().day().hour().minute()) + " 重置")
                            .help(reset.formatted(date:.complete,time:.standard))
                    } else { Text("未提供重置时间") }
                }.font(.caption).monospacedDigit().foregroundStyle(.secondary)
            } else if !w.disabled {
                Text("等待服务返回新额度").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

private struct MissingQuota: View {
    let name: String
    let provider: ProviderID
    @State private var expanded = false

    var body: some View {
        VStack(alignment:.leading,spacing:8) {
            HStack {
                Circle().fill(provider.color).frame(width:8,height:8)
                Text(name).font(.headline)
                Spacer()
                Text("暂无快照").font(.caption).foregroundStyle(.secondary)
            }
            if provider == .codex {
                Text("使用 Codex 后，等待日志返回额度信息。").font(.caption).foregroundStyle(.secondary)
            } else {
                DisclosureGroup(provider == .antigravity ? "可选接入 CLI 状态栏" : "如何接入",isExpanded:$expanded) {
                    VStack(alignment:.leading,spacing:7) {
                        Text("将下列 statusLine 配置合并到 " +
                             (provider == .claudeCode ? "~/.claude/settings.json" : "~/.gemini/antigravity-cli/settings.json") +
                             "。已有自定义状态栏时请勿直接替换。下次 CLI 收到额度后会同步。")
                        Text(config).font(.system(.caption,design:.monospaced))
                            .textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                            .padding(7).background(.quaternary,in:RoundedRectangle(cornerRadius:6))
                        Text(provider == .claudeCode ? "Claude 未提供套餐名时仅显示时段。" : "仅接收 Antigravity CLI 返回的额度组。")
                    }.frame(maxWidth:.infinity,alignment:.leading).padding(.top,5)
                }.font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .frame(maxWidth:.infinity, alignment:.leading)
        .background(Color.primary.opacity(0.05),in:RoundedRectangle(cornerRadius:12))
    }

    private var config: String {
        let bin = Bundle.main.executablePath ?? "/Applications/TokenBar Verified.app/Contents/MacOS/TokenBar"
        let quoted = "'" + bin.replacingOccurrences(of:"'",with:"'\\''") + "'"
        var settings: [String:Any] = ["type":"command", "command":quoted + " --capture-quota " + provider.rawValue]
        if provider == .antigravity { settings["stack_with_default"] = true }
        guard let bytes = try? JSONSerialization.data(withJSONObject:["statusLine":settings],
                options:[.prettyPrinted,.sortedKeys,.withoutEscapingSlashes]) else { return "" }
        return String(decoding:bytes,as:UTF8.self)
    }
}
