import Charts
import SwiftUI
import TokenBarCore

struct TrendChart: View {
    let trend: [DayUsage]
    let names: [ProviderID: String]

    private var providers: [ProviderID] {
        var seen: [ProviderID] = []
        for item in trend where !seen.contains(item.provider) { seen.append(item.provider) }
        return seen
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("近 7 天每日 Token 趋势").font(.subheadline.weight(.semibold))
            Chart(trend) { item in
                BarMark(x: .value("日期", item.day, unit: .day), y: .value("Token", item.tokens))
                    .foregroundStyle(by: .value("工具", names[item.provider] ?? item.provider.rawValue))
            }
            .chartForegroundStyleScale(domain: providers.map { names[$0] ?? $0.rawValue },
                                       range: providers.map(\.color))
            .chartXAxis {
                AxisMarks(values: .stride(by: .day)) {
                    AxisValueLabel(format: .dateTime.month(.defaultDigits).day(), centered: true)
                }
            }
            .chartYAxis {
                AxisMarks(values: .automatic(desiredCount: 3)) { value in
                    AxisGridLine()
                    AxisValueLabel {
                        if let tokens = value.as(Int.self) { Text(TokenFormatter.compact(tokens)) }
                    }
                }
            }
            .frame(height: 120)
        }
    }
}
