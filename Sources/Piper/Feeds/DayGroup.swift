import Foundation

/// Groups dates into Today, Yesterday, This Week, and Earlier.
enum DayGroup {
    static let titles = ["Today", "Yesterday", "This Week", "Earlier"]

    static func title(of date: Date, now: Date, calendar: Calendar) -> String {
        let today = calendar.startOfDay(for: now)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today) ?? today
        let week = calendar.date(byAdding: .day, value: -6, to: today) ?? today
        if date >= today { return titles[0] }
        if date >= yesterday { return titles[1] }
        if date >= week { return titles[2] }
        return titles[3]
    }
}
