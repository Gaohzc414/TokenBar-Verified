import Foundation

public enum Period: String, CaseIterable, Identifiable, Sendable {
    case today, week, month, all

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .today: "今日"
        case .week: "近 7 天"
        case .month: "近 30 天"
        case .all: "全部"
        }
    }

    private var days: Int? {
        switch self {
        case .today: 1
        case .week: 7
        case .month: 30
        case .all: nil
        }
    }

    /// 本地自然日窗口的起点；.all 返回 nil。用日历运算，跨夏令时也成立。
    public func start(now: Date, calendar: Calendar) -> Date? {
        days.flatMap { calendar.date(byAdding: .day, value: 1 - $0, to: calendar.startOfDay(for: now)) }
    }
}
