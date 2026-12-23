import Foundation

/// Groups dates into Today, Yesterday, This Week, and Earlier, or into days.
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

    /// Today, Yesterday, a weekday in the last week, or a weekday with its date before that.
    static func day(of date: Date, now: Date, calendar: Calendar, locale: Locale = .current) -> String {
        let group = title(of: date, now: now, calendar: calendar)
        guard group == titles[2] || group == titles[3] else { return group }
        let style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone).weekday(.wide)
        return date.formatted(group == titles[2] ? style : style.day().month(.wide))
    }
}
