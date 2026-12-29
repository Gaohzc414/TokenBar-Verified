import Foundation

public enum TokenFormatter {
    /// 999、1.2K、128K、1.2M、3.4B。
    public static func compact(_ value: Int) -> String {
        guard value >= 1000 else { return String(value) }
        var scaled = Double(value) / 1000
        let units = ["K", "M", "B", "T"]
        var index = 0
        // 四舍五入后到 1000 就进位，避免出现 "1000K"。
        while scaled.rounded() >= 1000, index < units.count - 1 {
            scaled /= 1000
            index += 1
        }
        var text = scaled < 99.95 ? String(format: "%.1f", scaled) : String(format: "%.0f", scaled)
        if text.hasSuffix(".0") { text.removeLast(2) }
        return text + units[index]
    }

    public static func cost(_ value: Double) -> String {
        if value > 0, value < 0.01 { return "<$0.01" }
        return "$" + value.formatted(.number.precision(.fractionLength(2))
            .locale(Locale(identifier: "en_US")))
    }
}
