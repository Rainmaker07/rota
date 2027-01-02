import Foundation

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
    /// Set when someone changed or locked this by hand, so that planning again keeps it.
    var locked: Bool?

    var isLocked: Bool { locked == true }
    var title: String { label.map(taskName) ?? activity.title }
}

/// A task that has no time set aside for it, so it is not one of the day's blocks.
struct Duty: Codable, Hashable {
    var title: String
    var taskID: UUID
    var start: Int?
    var locked: Bool?

    var isLocked: Bool { locked == true }
    /// Such as "Alarm 12:00".
    var text: String { start.map { "\(taskName(title)) \(clock($0))" } ?? taskName(title) }
}

enum BreakPosition: String, Codable, Hashable { case early, middle, late }

struct PersonDay: Codable, Hashable, Identifiable {
    var personID: UUID
    var name: String
    var kind: ShiftID
    var hours: TimeSpan
    var blocks: [Block]
    var duties: [Duty] = []
    /// The first of their areas for the day, and any more. Read and set `areas`.
    var area: Area?
    var moreAreas: [Area]?
    /// What they tidy at closing.
    var tidy: [Area] = []
    /// Set when chosen by hand, so that planning again keeps it.
    var areaByHand: Bool?
    var tidyByHand: Bool?
    var role: Role?
    /// Their floor for the day, and the times they are on another one.
    var floor: Floor?
    var moves: [FloorMove] = []
    var floorByHand: Bool?
    /// A whole day in the back office.
    var officeDay: Bool?

    var id: UUID { personID }

    var areas: [Area] {
        get { [area].compactMap { $0 } + (moreAreas ?? []) }
        set {
            area = newValue.first
            moreAreas = newValue.count > 1 ? Array(newValue.dropFirst()) : nil
        }
    }

    /// Such as "Crime, Travel", or nil without an area.
    var areaNames: String? { areas.isEmpty ? nil : areas.map(\.name).joined(separator: ", ") }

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
        orderedTasks.map { task in task.start.map { "\(taskName(task.title)) \(clock($0))" } ?? taskName(task.title) }
    }

    /// Their tasks, by start time, those without one last.
    var orderedTasks: [(title: String, start: Int?, taskID: UUID?)] {
        let timed = blocks.filter { $0.activity == .task }
            .map { (title: $0.title, start: Optional($0.span.start), taskID: $0.taskID) }
        return (timed + duties.map { (title: $0.title, start: $0.start, taskID: Optional($0.taskID)) })
            .enumerated()
            .sorted { ($0.element.start ?? .max, $0.offset) < ($1.element.start ?? .max, $1.offset) }
            .map(\.element)
    }

    /// Such as "Tidy: Crime, Travel". Empty when they tidy nothing.
    var tidyTexts: [String] { tidy.isEmpty ? [] : [tr("Tidy: {}", tidy.map(\.name).joined(separator: ", "))] }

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
        duties = try values.read(.duties, or: [])
        area = try values.decodeIfPresent(Area.self, forKey: .area)
        moreAreas = try values.decodeIfPresent([Area].self, forKey: .moreAreas)
        tidy = try values.read(.tidy, or: [])
        areaByHand = try values.decodeIfPresent(Bool.self, forKey: .areaByHand)
        tidyByHand = try values.decodeIfPresent(Bool.self, forKey: .tidyByHand)
        role = try values.decodeIfPresent(Role.self, forKey: .role)
        floor = try values.decodeIfPresent(Floor.self, forKey: .floor)
        moves = try values.read(.moves, or: [])
        floorByHand = try values.decodeIfPresent(Bool.self, forKey: .floorByHand)
        officeDay = try values.decodeIfPresent(Bool.self, forKey: .officeDay)
    }
}

/// What a plan could not cover. Kept as data so it reads right in either language.
enum Problem: Codable, Hashable {
    case customers([TimeSpan]), backOffice([TimeSpan]), breaks([TimeSpan])
    /// Too many on a break or in the back office together.
    case away([TimeSpan])
    case noBreak(String)
    case floor(String, [TimeSpan])
    case task(String, Int?)
    /// Text from a plan saved by version 1.0.
    case saved(String)

    /// When it happens, for marking on the timeline.
    var spans: [TimeSpan] {
        switch self {
        case .customers(let spans), .backOffice(let spans), .breaks(let spans), .away(let spans), .floor(_, let spans): return spans
        case .noBreak, .task, .saved: return []
        }
    }

    var text: String {
        func list(_ spans: [TimeSpan]) -> String { spans.map(\.text).joined(separator: ", ") }
        switch self {
        case .customers(let spans): return tr("Too few people for customers: {}", list(spans))
        case .backOffice(let spans): return tr("Too few people in the back office: {}", list(spans))
        case .breaks(let spans): return tr("Too many people on break: {}", list(spans))
        case .away(let spans): return tr("Too many people on break or in the back office: {}", list(spans))
        case .floor(let name, let spans): return tr("Too few people on {}: {}", name, list(spans))
        case .noBreak(let name): return tr("No room for a break: {}", name)
        case .task(let name, let start):
            return tr("Nobody free for {}", start.map { "\(taskName(name)) \(clock($0))" } ?? taskName(name))
        case .saved(let text): return text
        }
    }
}

struct DayPlan: Codable, Hashable {
    var day: Int
    var people: [PersonDay]
    var problems: [Problem]
    /// Set when the day had an event (EVT), so that changes by hand still know which tasks it needs.
    var event: Bool?
    /// Set when there was no delivery.
    var noGoods: Bool?
}

extension DayPlan {
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        day = try values.decode(Int.self, forKey: .day)
        people = try values.decode([PersonDay].self, forKey: .people)
        event = try values.decodeIfPresent(Bool.self, forKey: .event)
        noGoods = try values.decodeIfPresent(Bool.self, forKey: .noGoods)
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
    /// People whose turn for back office it wasn't this week.
    var withoutOffice: Set<UUID>?
    /// The fixed areas it was made with, by person.
    var ownAreas: [UUID: [UUID]]?
    /// The same from before someone could have several. Only read.
    var fixedAreas: [UUID: UUID]?
    /// Who had which role and usual floor.
    var traits: [UUID: String]?

    var areasMadeWith: [UUID: [UUID]] { ownAreas ?? fixedAreas?.mapValues { [$0] } ?? [:] }

    /// What someone should get this week, in minutes. Nil when all their free time is back office.
    func backOfficeTarget(_ person: UUID) -> Int? {
        let target = settings.backOfficeTarget(person, in: rota)
        return withoutOffice?.contains(person) == true && target != nil ? 0 : target
    }

    /// Whether planning again from day `first` could give something else.
    func isOutOfDate(rota now: WeekRota, settings new: Settings, from first: Int) -> Bool {
        rota.planned(from: first, openDays: settings.openDays) != now.planned(from: first, openDays: new.openDays)
            || settings.essence != new.essence
    }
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
        // A whole day in the back office is not part of sharing out fairly.
        guard day.officeDay != true else { return }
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

extension DayPlan {
    /// Everything this day could not cover. Works for plans changed by hand too.
    func findProblems(_ settings: Settings) -> [Problem] {
        func isOn(_ spans: [TimeSpan], _ time: Int) -> Bool { spans.contains { $0.start <= time && time < $0.end } }
        /// How many people do this, for each slot of the day.
        func count(_ activity: Activity, where include: (PersonDay) -> Bool = { _ in true }) -> [Int] {
            var result = [Int](repeating: 0, count: slotsPerDay)
            for person in people where include(person) {
                for span in person.spans(activity) {
                    for slot in (span.start / slotMinutes)..<min(slotsPerDay, (span.end + slotMinutes - 1) / slotMinutes) {
                        result[slot] += 1
                    }
                }
            }
            return result
        }
        func needed(_ times: [StaffedTime], from first: Int = 0) -> [Int] {
            let times = times.filter { $0.applies(on: day) }
            return (0..<slotsPerDay).map { slot in
                let time = slot * slotMinutes
                return time < first ? 0 : times.reduce(0) { $0 + (isOn([$1.span], time) ? $1.people : 0) }
            }
        }
        func stretches(_ isBad: (Int) -> Bool) -> [TimeSpan]? {
            var found: [TimeSpan] = []
            for slot in 0..<slotsPerDay where isBad(slot) {
                let start = slot * slotMinutes
                if found.last?.end == start {
                    found[found.count - 1].end += slotMinutes
                } else {
                    found.append(TimeSpan(start: start, end: start + slotMinutes))
                }
            }
            return found.isEmpty ? nil : found
        }

        var result: [Problem] = []
        let serving = count(.customers), wanted = needed(settings.customerTimes)
        if let spans = stretches({ serving[$0] < wanted[$0] }) { result.append(.customers(spans)) }
        let office = count(.backOffice), officeWanted = needed(settings.backOfficeTimes, from: settings.officeStart(on: day))
        if let spans = stretches({ office[$0] < officeWanted[$0] }) { result.append(.backOffice(spans)) }
        let resting = count(.breakTime) { $0.officeDay != true }, limit = settings.peopleOnBreakAtOnce
        // Only people with a set amount are "away" in the back office. For others it fills free time.
        let setOffice = count(.backOffice) { $0.officeDay != true && settings.backOfficeWeek($0.personID) != nil }
        if let spans = stretches({ resting[$0] > limit }) {
            result.append(.breaks(spans))
        } else if let spans = stretches({ resting[$0] + setOffice[$0] > max(limit, officeWanted[$0]) }) {
            result.append(.away(spans))
        }
        for person in people where settings.breakLength(for: person.hours) > 0 && person.spans(.breakTime).isEmpty {
            result.append(.noBreak(person.name))
        }
        let done = Set(people.flatMap(\.taskIDs))
        for task in settings.allTasks where task.isDone(on: day, isEvent: event == true, noDelivery: noGoods == true) {
            let isMissing = task.everyone
                ? people.contains {
                    $0.officeDay != true && task.suits($0.kind, $0.personID) && task.allows(role: $0.role, floor: $0.floor?.id)
                        && task.fits($0.hours) && !$0.taskIDs.contains(task.id)
                }
                : !done.contains(task.id)
            if isMissing { result.append(.task(task.name, task.start)) }
        }
        result += floorProblems(settings)
        return result
    }
}
