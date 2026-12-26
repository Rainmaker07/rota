import Foundation

/// Times are minutes from midnight. Everything is planned in 15-minute slots.
let slotMinutes = 15
let slotsPerDay = 24 * 60 / slotMinutes

func clock(_ minutes: Int) -> String {
    String(format: "%02d:%02d", minutes / 60, minutes % 60)
}

/// Names a shift type. Version 1.0 had only "early" and "late", and those names still work.
typealias ShiftID = String

/// A shift the team works, such as an early shift from 08:00 to 16:30.
struct ShiftType: Codable, Identifiable, Hashable {
    var id: ShiftID = UUID().uuidString
    /// Nil for the two built-in shifts until someone renames them, so they follow the language.
    var name: String?
    var span: TimeSpan

    var title: String { name ?? (id == "early" ? tr("Early") : tr("Late")) }

    /// A very short form for narrow columns: the first letter, or three where that is not unique.
    func shortTitle(among shifts: [ShiftType]) -> String {
        let letter = title.prefix(1)
        let isUnique = shifts.filter { $0.title.prefix(1).lowercased() == letter.lowercased() }.count <= 1
        if isUnique { return String(letter) }
        // "Early 2" becomes "E2".
        if let number = title.split(separator: " ").last, Int(number) != nil { return "\(letter)\(number)" }
        return String(title.prefix(3))
    }
}

struct Person: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
}

struct Shift: Codable, Hashable {
    var kind: ShiftID
    /// Set only when this day differs from the shift's usual hours.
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
    /// The shifts that can get this task. Empty means every shift.
    var shifts: Set<ShiftID> = []
    /// Nil lets the planner choose when.
    var start: Int?
    /// Nil sets no time aside: someone is simply given the task.
    var minutes: Int?
}

extension DailyTask {
    private enum OldKeys: String, CodingKey { case kind }

    /// Tasks saved by version 1.1 or earlier belong to one shift.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        name = try values.decode(String.self, forKey: .name)
        start = try values.decodeIfPresent(Int.self, forKey: .start)
        minutes = try values.decodeIfPresent(Int.self, forKey: .minutes)
        if let saved = try values.decodeIfPresent(Set<ShiftID>.self, forKey: .shifts) {
            shifts = saved
        } else {
            shifts = [try decoder.container(keyedBy: OldKeys.self).decode(ShiftID.self, forKey: .kind)]
        }
    }

    func suits(_ shift: ShiftID) -> Bool { shifts.isEmpty || shifts.contains(shift) }
}

/// A stretch of the day that needs a number of people, for customers or back office.
struct StaffedTime: Codable, Identifiable, Hashable {
    var id = UUID()
    var span: TimeSpan
    var people: Int
}

struct Settings: Codable, Hashable {
    var shifts = [
        ShiftType(id: "early", span: TimeSpan(start: 8 * 60, end: 16 * 60 + 30)),
        ShiftType(id: "late", span: TimeSpan(start: 11 * 60 + 30, end: 20 * 60)),
    ]
    /// Days after Monday: 0 is Monday, 6 is Sunday.
    var openDays: Set<Int> = [0, 1, 2, 3, 4]
    var tasks: [DailyTask] = [
        DailyTask(name: tr("Open up"), shifts: ["early"], start: 8 * 60, minutes: 30),
        DailyTask(name: tr("Count float"), shifts: ["early"], start: 8 * 60, minutes: 30),
        DailyTask(name: tr("Deliveries"), shifts: ["early"], start: 8 * 60 + 30, minutes: 30),
        DailyTask(name: tr("Restock"), shifts: ["late"], start: 19 * 60, minutes: 30),
        DailyTask(name: tr("Cash up"), shifts: ["late"], start: 19 * 60, minutes: 30),
        DailyTask(name: tr("Lock up"), shifts: ["late"], start: 19 * 60 + 30, minutes: 30),
    ]
    var customerTimes = [StaffedTime(span: TimeSpan(start: 9 * 60, end: 19 * 60), people: 1)]
    var backOfficeTimes: [StaffedTime] = []
    var breakMinutes = 30
    /// The most people on a break or in the back office at once. See `Planner`.
    var peopleOnBreakAtOnce = 1
    /// Back office time each person gets in a week. Nil means all free time is back office.
    var backOfficeWeek: Int?
    /// People whose weekly back office time differs from everyone else's.
    var backOfficeWeekByPerson: [UUID: Int] = [:]
    /// Back office time never begins before this, in minutes from midnight.
    var backOfficeFrom = 11 * 60
    /// Shifts shorter than this get no break.
    var breakFromShiftMinutes = 4 * 60

    func backOfficeWeek(_ person: UUID) -> Int? { backOfficeWeekByPerson[person] ?? backOfficeWeek }

    /// Whether anyone has a set amount of back office time.
    var limitsBackOffice: Bool { backOfficeWeek != nil || !backOfficeWeekByPerson.isEmpty }

    func hours(_ shift: Shift) -> TimeSpan {
        shift.custom ?? type(shift.kind)?.span ?? TimeSpan(start: 0, end: 0)
    }

    func type(_ id: ShiftID) -> ShiftType? { shifts.first { $0.id == id } }

    /// Removes a shift, and tasks that only it could get. The last shift always stays.
    mutating func removeShift(_ id: ShiftID) {
        guard shifts.count > 1 else { return }
        shifts.removeAll { $0.id == id }
        tasks.removeAll { $0.shifts == [id] }
        for index in tasks.indices { tasks[index].shifts.remove(id) }
    }
}

extension Settings {
    private enum OldKeys: String, CodingKey { case early, late }

    /// Version 1.0 had no weekly back office time, and up to 1.1 there were exactly two shifts.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        if let saved = try values.decodeIfPresent([ShiftType].self, forKey: .shifts) {
            shifts = saved
        } else {
            let old = try decoder.container(keyedBy: OldKeys.self)
            shifts = [ShiftType(id: "early", span: try old.decode(TimeSpan.self, forKey: .early)),
                      ShiftType(id: "late", span: try old.decode(TimeSpan.self, forKey: .late))]
        }
        openDays = try values.decode(Set<Int>.self, forKey: .openDays)
        tasks = try values.decode([DailyTask].self, forKey: .tasks)
        customerTimes = try values.decode([StaffedTime].self, forKey: .customerTimes)
        backOfficeTimes = try values.decode([StaffedTime].self, forKey: .backOfficeTimes)
        breakMinutes = try values.decode(Int.self, forKey: .breakMinutes)
        peopleOnBreakAtOnce = try values.decode(Int.self, forKey: .peopleOnBreakAtOnce)
        breakFromShiftMinutes = try values.decode(Int.self, forKey: .breakFromShiftMinutes)
        backOfficeWeek = try values.decodeIfPresent(Int.self, forKey: .backOfficeWeek)
        backOfficeWeekByPerson = try values.decodeIfPresent([UUID: Int].self, forKey: .backOfficeWeekByPerson) ?? [:]
        backOfficeFrom = try values.decodeIfPresent(Int.self, forKey: .backOfficeFrom) ?? 11 * 60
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
    /// Time left over for someone whose back office time is a set amount.
    case flexible

    var title: String {
        switch self {
        case .customers: return tr("Customers")
        case .backOffice: return tr("Back office")
        case .breakTime: return tr("Break")
        case .task: return tr("Task")
        case .flexible: return tr("Flexible")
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

/// A task that has no time set aside for it, so it is not one of the day's blocks.
struct Duty: Codable, Hashable {
    var title: String
    var taskID: UUID
    var start: Int?
}

enum BreakPosition: String, Codable, Hashable { case early, middle, late }

struct PersonDay: Codable, Hashable, Identifiable {
    var personID: UUID
    var name: String
    var kind: ShiftID
    var hours: TimeSpan
    var blocks: [Block]
    var duties: [Duty] = []

    var id: UUID { personID }

    func spans(_ activity: Activity) -> [TimeSpan] {
        blocks.filter { $0.activity == activity }.map(\.span)
    }

    func minutes(_ activity: Activity) -> Int {
        spans(activity).reduce(0) { $0 + $1.minutes }
    }

    /// Every task this person has, with or without time set aside.
    var taskIDs: [UUID] { blocks.compactMap(\.taskID) + duties.map(\.taskID) }

    /// Such as "Open up 08:00", in time order, with tasks that have no time last.
    var taskTexts: [String] {
        let timed = blocks.filter { $0.activity == .task }.map { (title: $0.title, start: Optional($0.span.start)) }
        return (timed + duties.map { (title: $0.title, start: $0.start) })
            .enumerated()
            .sorted { ($0.element.start ?? .max, $0.offset) < ($1.element.start ?? .max, $1.offset) }
            .map { item in item.element.start.map { "\(item.element.title) \(clock($0))" } ?? item.element.title }
    }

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

extension PersonDay {
    /// Plans saved by version 1.0 have no duties.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        personID = try values.decode(UUID.self, forKey: .personID)
        name = try values.decode(String.self, forKey: .name)
        kind = try values.decode(ShiftID.self, forKey: .kind)
        hours = try values.decode(TimeSpan.self, forKey: .hours)
        blocks = try values.decode([Block].self, forKey: .blocks)
        duties = try values.decodeIfPresent([Duty].self, forKey: .duties) ?? []
    }
}

/// What a plan could not cover. Kept as data so it reads right in either language.
enum Problem: Codable, Hashable {
    case customers([TimeSpan]), backOffice([TimeSpan]), breaks([TimeSpan])
    /// Too many on a break or in the back office together.
    case away([TimeSpan])
    case noBreak(String)
    case task(String, Int?)
    /// Text from a plan saved by version 1.0.
    case saved(String)

    var text: String {
        func list(_ spans: [TimeSpan]) -> String { spans.map(\.text).joined(separator: ", ") }
        switch self {
        case .customers(let spans): return tr("Too few people for customers: {}", list(spans))
        case .backOffice(let spans): return tr("Too few people in the back office: {}", list(spans))
        case .breaks(let spans): return tr("Too many people on break: {}", list(spans))
        case .away(let spans): return tr("Too many people on break or in the back office: {}", list(spans))
        case .noBreak(let name): return tr("No room for a break: {}", name)
        case .task(let name, let start): return tr("Nobody free for {}", start.map { "\(name) \(clock($0))" } ?? name)
        case .saved(let text): return text
        }
    }
}

struct DayPlan: Codable, Hashable {
    var day: Int
    var people: [PersonDay]
    var problems: [Problem]
}

extension DayPlan {
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        day = try values.decode(Int.self, forKey: .day)
        people = try values.decode([PersonDay].self, forKey: .people)
        if let texts = try? values.decode([String].self, forKey: .problems) {
            problems = texts.map(Problem.saved)
        } else {
            problems = try values.decode([Problem].self, forKey: .problems)
        }
    }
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
    var backOfficeMinutes = 0
    var breaks: [BreakPosition: Int] = [:]
    var breakOffsetMinutes = 0
    var tasks: [UUID: Int] = [:]

    var breakCount: Int { breaks.values.reduce(0, +) }
    var taskCount: Int { tasks.values.reduce(0, +) }

    mutating func add(_ day: PersonDay) {
        shifts += 1
        workedMinutes += day.hours.minutes
        customerMinutes += day.minutes(.customers)
        backOfficeMinutes += day.minutes(.backOffice)
        if let position = day.breakPosition, let offset = day.breakOffset {
            breaks[position, default: 0] += 1
            breakOffsetMinutes += abs(offset)
        }
        for id in day.taskIDs { tasks[id, default: 0] += 1 }
    }

    static func by(person days: [DayPlan]) -> [UUID: Totals] {
        var result: [UUID: Totals] = [:]
        for day in days {
            for entry in day.people { result[entry.personID, default: Totals()].add(entry) }
        }
        return result
    }
}
