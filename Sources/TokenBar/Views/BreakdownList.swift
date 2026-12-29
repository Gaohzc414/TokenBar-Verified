import SwiftUI
import TokenBarCore

struct BreakdownList: View {
    private static let limit = 5

    let title: String
    let shares: [Share]
    let showCost: Bool
    let label: (Share) -> String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline.weight(.semibold))
            if shares.isEmpty {
                Text("这个周期内没有用量").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(shares.prefix(Self.limit)) { share in
                row(label(share), tokens: share.tokens.headline, fraction: share.fraction,
                    cost: costLabel([share]), color: share.provider.color)
            }
            if shares.count > Self.limit {
                let rest = shares.dropFirst(Self.limit)
                row("其他 \(rest.count) 项", tokens: rest.reduce(0) { $0 + $1.tokens.headline },
                    fraction: rest.reduce(0) { $0 + $1.fraction }, cost: costLabel(Array(rest)), color: .gray)
            }
        }
    }

    private func costLabel(_ shares: [Share]) -> String {
        if shares.allSatisfy({ $0.requests == $0.reviewCount }) { return "自动审查只计用量" }
        let missing = shares.contains(where: \.missingPrices)
        let total = shares.reduce(0.0) { $0 + $1.cost }
        if missing && total == 0 { return "未定价" }
        let amount = TokenFormatter.cost(total)
        if shares.contains(where: { $0.id == "gemini-4-argon-trial" }) { return "参考费用 \(amount)（含公开版折算）" }
        return "参考费用 \(amount)" + (missing ? "（部分缺价）" : "")
    }

    private func row(_ name: String, tokens: Int, fraction: Double, cost: String, color: Color) -> some View {
        VStack(spacing: 2) {
            HStack {
                Text(name).lineLimit(1)
                Spacer()
                Text("\(TokenFormatter.compact(tokens)) · \(fraction.formatted(.percent.precision(.fractionLength(0))))")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .font(.caption)
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.08))
                    Capsule().fill(color).frame(width: max(fraction > 0 ? 4 : 0, proxy.size.width * fraction))
                }
            }
            .frame(height: 5)
        }
        .help(showCost ? cost : "\(name)：\(tokens.formatted())")
    }
}
