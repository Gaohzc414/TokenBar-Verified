import SwiftUI
import TokenBarCore

struct SummaryCards: View {
    @Bindable var model: AppModel

    var body: some View {
        let summary = model.summary
        let totals = summary.totals
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(TokenFormatter.compact(totals.headline))
                    .font(.system(size: 28, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                Text("Token（不含缓存读取）")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow {
                    card("Input", totals.input)
                    card("Output", totals.output)
                    card("会话数", summary.sessions, exact: true)
                }
                GridRow {
                    card("Cache Read", totals.cacheRead)
                    card("Cache Creation", totals.cacheWrite)
                    costCard(summary)
                }
            }

            if model.showCost, summary.reviewCount > 0 {
                Text("按 ChatGPT 登录口径，\(summary.reviewCount) 次自动审查只计用量。")
                    .font(.caption2).foregroundStyle(.secondary)
                    .help("自动审查共 \(summary.reviewTokens.formatted()) Token。可识别型号的 API 折算额 \(TokenFormatter.cost(summary.reviewListPrice)) 未加入参考费用。")
            }
            if model.showCost, summary.trialCount > 0 {
                Text("含 Argon 试用版按公开版折算的 \(TokenFormatter.cost(summary.trialCost))。")
                    .font(.caption2).foregroundStyle(.secondary)
                    .help("试用版无独立报价。其余费用合计 \(TokenFormatter.cost(summary.cost - summary.trialCost))。")
            }
            if model.showCost, !summary.unpricedModels.isEmpty {
                Text("有 \(summary.unpricedCount) 次请求无法确定费率，未计入费用 · \(summary.unpricedModels.joined(separator: "、"))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func card(_ title: String, _ value: Int, exact: Bool = false) -> some View {
        CardBox(title: title) {
            Text(exact ? value.formatted() : TokenFormatter.compact(value))
        }
        .help("\(title)：\(value.formatted())")
    }

    private func costText(_ summary: Summary) -> String {
        guard model.showCost else { return "已隐藏" }
        if summary.unpricedCount > 0 && summary.cost == 0 { return "未定价" }
        return TokenFormatter.cost(summary.cost) + (summary.unpricedCount > 0 ? "*" : "")
    }

    private func costCard(_ summary: Summary) -> some View {
        Button {
            model.showCost.toggle()
        } label: {
            CardBox(title: model.showCost ? "参考费用 ▾" : "参考费用 ▸") {
                Text(costText(summary))
                    .foregroundStyle(model.showCost ? .primary : .secondary)
            }
        }
        .buttonStyle(.plain)
        .help("按 \(PriceTable.checkedOn) 的标准 API 价折算文本 Token，含缓存读写。未含工具、存储、税费或套餐折扣。星号表示部分请求缺价。点击显示或隐藏。")
    }
}

private struct CardBox<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            content
                .font(.system(.title3, design: .rounded).weight(.medium))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
    }
}
