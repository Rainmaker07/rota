import Foundation

/// Weeks run Monday to Sunday.
enum Week {
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = 2
        return calendar
    }()
    static var shortNames: [String] { ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"].map { tr($0) } }
    static var names: [String] { dayNames.map { tr($0) } }

    /// The date for a week's key, such as "2027-01-04".
    static func date(key: String) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    static func dayIndex(_ date: Date) -> Int { (calendar.component(.weekday, from: date) + 5) % 7 }

    static func monday(of date: Date) -> Date {
        let start = calendar.startOfDay(for: date)
        return calendar.date(byAdding: .day, value: -dayIndex(start), to: start) ?? start
    }

    static func adding(_ weeks: Int, to monday: Date) -> Date {
        calendar.date(byAdding: .day, value: 7 * weeks, to: monday) ?? monday
    }

    static func date(_ day: Int, _ monday: Date) -> Date {
        calendar.date(byAdding: .day, value: day, to: monday) ?? monday
    }

    static func key(_ monday: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: monday)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// Minutes since midnight.
    static func minute(of date: Date) -> Int {
        calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
    }

    static func number(_ day: Int, _ monday: Date) -> Int { calendar.component(.day, from: date(day, monday)) }

    static func format(_ date: Date, _ pattern: String) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = Language.current.locale
        formatter.dateFormat = pattern
        return formatter.string(from: date)
    }

    /// "Wednesday 6 January" or "Mittwoch, 6. Januar".
    static func longDay(_ date: Date) -> String {
        format(date, Language.current == .german ? "EEEE, d. MMMM" : "EEEE d MMMM")
    }

    static func shortDay(_ date: Date) -> String {
        format(date, Language.current == .german ? "EEE d. MMM" : "EEE d MMM")
    }

    /// "4–8 January" or "4.–8. Januar", with both months where the week crosses into a new one.
    static func title(_ monday: Date, days: [Int]) -> String {
        let first = date(days.first ?? 0, monday), last = date(days.last ?? 6, monday)
        let dot = Language.current == .german ? "." : ""
        if calendar.component(.month, from: first) == calendar.component(.month, from: last) {
            return first == last ? format(first, "d\(dot) MMMM") : "\(format(first, "d"))\(dot)–\(format(last, "d\(dot) MMMM"))"
        }
        return "\(format(first, "d\(dot) MMM")) – \(format(last, "d\(dot) MMM"))"
    }
}
