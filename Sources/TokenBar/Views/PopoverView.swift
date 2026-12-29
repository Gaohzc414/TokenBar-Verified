import SwiftUI
import TokenBarCore

struct PopoverView: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("面板", selection: $model.showQuotas) {
                Text("用量统计").tag(false)
                Text("订阅额度").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            if model.showQuotas {
                QuotaView(model: model)
            } else {
                Picker("统计周期", selection: $model.period) {
                    ForEach(Period.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                if model.lastUpdated == nil {
                    ProgressView("正在扫描本地记录…")
                        .frame(maxWidth: .infinity, minHeight: 160)
                } else if !model.hasSources {
                    Text("没有找到 Claude Code、Codex 或 Antigravity 的本地记录。")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 160)
                } else {
                    SummaryCards(model: model)
                    BreakdownList(title: "按工具", shares: model.summary.byProvider, showCost: model.showCost) {
                        model.providerNames[$0.provider] ?? $0.label
                    }
                    BreakdownList(title: "按模型", shares: model.summary.byModel, showCost: model.showCost) { $0.label }
                    TrendChart(trend: model.trend, names: model.providerNames)
                }
            }

            Divider()
            FooterView(model: model)
        }
        .padding(16)
        .frame(width: 360)
    }
}

extension ProviderID {
    var color: Color {
        switch self {
        case .claudeCode: .orange
        case .codex: .teal
        case .antigravity: .blue
        default: .indigo
        }
    }
}
