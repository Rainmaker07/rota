import Foundation

/// Times are minutes from midnight. Everything is planned in 15-minute slots.
let slotMinutes = 15
let slotsPerDay = 24 * 60 / slotMinutes

func clock(_ minutes: Int) -> String {
    String(format: "%02d:%02d", minutes / 60, minutes % 60)
}

enum ShiftKind: String, Codable, CaseIterable, Hashable {
    case early, late

    var title: String { self == .early ? "Early" : "Late" }
}

struct Person: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
}

struct Shift: Codable, Hashable {
    var kind: ShiftKind
    /// Set only when this day differs from the usual early or late hours.
    var custom: TimeSpan?
}

struct TimeSpan: Codable, Hashable {
    var start: Int
    var end: Int

    var minutes: Int { max(0, end - start) }
    var text: String { "\(clock(start))–\(clock(end))" }
}

struct DailyTask: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var kind: ShiftKind
    var start: Int
    var minutes: Int

    var span: TimeSpan { TimeSpan(start: start, end: start + minutes) }
}

/// A stretch of the day that needs a number of people, for customers or back office.
struct StaffedTime: Codable, Identifiable, Hashable {
    var id = UUID()
    var span: TimeSpan
    var people: Int
}

struct Settings: Codable, Hashable {
    var early = TimeSpan(start: 8 * 60, end: 16 * 60 + 30)
    var late = TimeSpan(start: 11 * 60 + 30, end: 20 * 60)
    /// Days after Monday: 0 is Monday, 6 is Sunday.
    var openDays: Set<Int> = [0, 1, 2, 3, 4]
    var tasks: [DailyTask] = [
        DailyTask(name: "Open up", kind: .early, start: 8 * 60, minutes: 30),
        DailyTask(name: "Count float", kind: .early, start: 8 * 60, minutes: 30),
        DailyTask(name: "Deliveries", kind: .early, start: 8 * 60 + 30, minutes: 30),
        DailyTask(name: "Restock", kind: .late, start: 19 * 60, minutes: 30),
        DailyTask(name: "Cash up", kind: .late, start: 19 * 60, minutes: 30),
        DailyTask(name: "Lock up", kind: .late, start: 19 * 60 + 30, minutes: 30),
    ]
    var customerTimes = [StaffedTime(span: TimeSpan(start: 9 * 60, end: 19 * 60), people: 2)]
    var backOfficeTimes: [StaffedTime] = []
    var breakMinutes = 30
    var peopleOnBreakAtOnce = 1
    /// Shifts shorter than this get no break.
    var breakFromShiftMinutes = 4 * 60

    func hours(_ shift: Shift) -> TimeSpan {
        shift.custom ?? (shift.kind == .early ? early : late)
    }
}

/// Shifts for one week, by day (0 is Monday) and then by person.
struct WeekRota: Codable, Hashable {
    var days: [Int: [UUID: Shift]] = [:]

    func shift(_ person: UUID, _ day: Int) -> Shift? { days[day]?[person] }

    mutating func set(_ shift: Shift?, _ person: UUID, _ day: Int) {
        days[day, default: [:]][person] = shift
        if days[day]?.isEmpty == true { days[day] = nil }
    }
}

enum Activity: String, Codable, CaseIterable, Hashable {
    case customers, backOffice, breakTime, task

    var title: String {
        switch self {
        case .customers: return "Customers"
        case .backOffice: return "Back office"
        case .breakTime: return "Break"
        case .task: return "Task"
        }
    }
}

struct Block: Codable, Hashable {
    var activity: Activity
    var span: TimeSpan
    /// The task's name when `activity` is `.task`.
    var label: String?
    var taskID: UUID?

    var title: String { label ?? activity.title }
}

enum BreakPosition: String, Codable, Hashable { case early, middle, late }

struct PersonDay: Codable, Hashable, Identifiable {
    var personID: UUID
    var name: String
    var kind: ShiftKind
    var hours: TimeSpan
    var blocks: [Block]

    var id: UUID { personID }

    func spans(_ activity: Activity) -> [TimeSpan] {
        blocks.filter { $0.activity == activity }.map(\.span)
    }

    func minutes(_ activity: Activity) -> Int {
        spans(activity).reduce(0) { $0 + $1.minutes }
    }

    var tasks: [Block] { blocks.filter { $0.activity == .task } }

    /// How far the break sits from the exact middle of the shift. Negative is early.
    var breakOffset: Int? {
        guard let pause = spans(.breakTime).first else { return nil }
        return ((pause.start + pause.end) - (hours.start + hours.end)) / 2
    }

    /// "Middle" allows half a slot, because some shifts have no exact middle on the 15-minute grid.
    var breakPosition: BreakPosition? {
        guard let offset = breakOffset else { return nil }
        if abs(offset) * 2 <= slotMinutes { return .middle }
        return offset < 0 ? .early : .late
    }
}

struct DayPlan: Codable, Hashable {
    var day: Int
    var people: [PersonDay]
    /// What could not be covered, in plain words.
    var problems: [String]
}

struct WeekPlan: Codable, Hashable {
    var days: [DayPlan]
    /// What the plan was made from, so the app can tell when it is out of date.
    var rota: WeekRota
    var settings: Settings
}

/// One person's totals over any number of day plans.
struct Totals: Hashable {
    var shifts = 0
    var workedMinutes = 0
    var customerMinutes = 0
    var breaks: [BreakPosition: Int] = [:]
    var breakOffsetMinutes = 0
    var tasks: [UUID: Int] = [:]

    var breakCount: Int { breaks.values.reduce(0, +) }
    var taskCount: Int { tasks.values.reduce(0, +) }

    mutating func add(_ day: PersonDay) {
        shifts += 1
        workedMinutes += day.hours.minutes
        customerMinutes += day.minutes(.customers)
        if let position = day.breakPosition, let offset = day.breakOffset {
            breaks[position, default: 0] += 1
            breakOffsetMinutes += abs(offset)
        }
        for task in day.tasks {
            if let id = task.taskID { tasks[id, default: 0] += 1 }
        }
    }

    static func by(person days: [DayPlan]) -> [UUID: Totals] {
        var result: [UUID: Totals] = [:]
        for day in days {
            for entry in day.people { result[entry.personID, default: Totals()].add(entry) }
        }
        return result
    }
}
