import Foundation

/// Times are minutes from midnight. Everything is planned in 15-minute slots.
let slotMinutes = 15
let slotsPerDay = 24 * 60 / slotMinutes

func clock(_ minutes: Int) -> String {
    String(format: "%02d:%02d", minutes / 60, minutes % 60)
}

extension KeyedDecodingContainer {
    /// Reads a value that older versions of the app did not save.
    func read<T: Decodable>(_ key: Key, or fallback: @autoclosure () -> T) throws -> T {
        try decodeIfPresent(T.self, forKey: key) ?? fallback()
    }
}

/// Names a shift type. Version 1.0 had only "early" and "late", and those names still work.
typealias ShiftID = String

/// A shift the team works, such as an early shift from 08:00 to 16:30.
struct ShiftType: Codable, Identifiable, Hashable {
    var id: ShiftID = UUID().uuidString
    /// Nil for the two built-in shifts until someone renames them, so they follow the language.
    var name: String?
    var span: TimeSpan
    /// A whole day in the back office, for managers.
    var isOffice: Bool?

    var title: String { name ?? (id == "early" ? tr("Early") : tr("Late")) }
}

struct Person: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    /// The shifts this person normally works, by day. A week can be filled in from it.
    var usual: [Int: Shift]?
    /// What this person is called in imported rotas, once one has been matched to them.
    var rosterName: String?
    /// The first of the areas of the shop they look after, and any more. Read and set `areas`.
    var area: UUID?
    var moreAreas: [UUID]?
    /// Contract and time off, for making rotas. Nil until someone fills it in.
    var work: WorkDetails?
    var role: Role?
    /// The floor they are normally on. Nil lets the app choose day by day.
    var floor: UUID?

    /// One of the goods in team: that is their place, in place of a floor.
    var goodsIn: Bool?

    var workDetails: WorkDetails { work ?? WorkDetails() }

    /// The areas of the shop they look after. With none the app chooses day by day.
    var areas: [UUID] {
        get { [area].compactMap { $0 } + (moreAreas ?? []) }
        set {
            area = newValue.first
            moreAreas = newValue.count > 1 ? Array(newValue.dropFirst()) : nil
        }
    }
}

/// Why someone who would normally work is away.
enum Absence: String, Codable, CaseIterable, Hashable {
    case holiday, sick

    var title: String { self == .holiday ? tr("Holiday") : tr("Sick") }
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
    /// The days it is done, 0 for Monday. Empty means every open day.
    var days: Set<Int> = []
    /// Only done on days with an event (EVT), such as a book release.
    var eventOnly = false
    /// Everyone on the shifts that can get it does it, instead of one person.
    var everyone = false
    /// Puts the time in front of it on the team's own sheet.
    var showsTime = false
    /// Only these roles get it. Empty means anyone.
    var roles: Set<Role> = []
    /// Only done on this floor. Nil means any floor.
    var floor: UUID?
    /// People who can't do this task. Kept this way round so that new people can do it.
    var excluded: Set<UUID> = []
    /// Nil lets the planner choose when.
    var start: Int?
    /// Nil sets no time aside: someone is simply given the task.
    var minutes: Int?
    /// One place in goods in. Not saved: made from the goods in settings.
    var isGoodsIn = false

    var title: String { taskName(name) }
    /// Set only to days that are closed, so it is never done.
    func isNever(openDays: Set<Int>) -> Bool { !days.isEmpty && days.isDisjoint(with: openDays) }
    /// Whether someone working these hours is there when it is done.
    func fits(_ hours: TimeSpan) -> Bool {
        guard let start else { return true }
        return hours.start <= start && start < hours.end && start + (minutes ?? 0) <= hours.end
    }
    func suits(_ shift: ShiftID) -> Bool { shifts.isEmpty || shifts.contains(shift) }
    func suits(_ shift: ShiftID, _ person: UUID) -> Bool { suits(shift) && !excluded.contains(person) }
    func isDone(on day: Int, isEvent: Bool, noDelivery: Bool = false) -> Bool {
        (days.isEmpty || days.contains(day)) && (isEvent || !eventOnly) && !(isGoodsIn && noDelivery)
    }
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
        days = try values.read(.days, or: [])
        eventOnly = try values.read(.eventOnly, or: false)
        everyone = try values.read(.everyone, or: false)
        showsTime = try values.read(.showsTime, or: false)
        roles = try values.read(.roles, or: [])
        floor = try values.decodeIfPresent(UUID.self, forKey: .floor)
        excluded = try values.read(.excluded, or: [])
        if let saved = try values.decodeIfPresent(Set<ShiftID>.self, forKey: .shifts) {
            shifts = saved
        } else {
            shifts = [try decoder.container(keyedBy: OldKeys.self).decode(ShiftID.self, forKey: .kind)]
        }
    }
}

/// A stretch of the day that needs a number of people, for customers or back office.
struct StaffedTime: Codable, Identifiable, Hashable {
    var id = UUID()
    var span: TimeSpan
    var people: Int
    /// Nil or empty means every open day.
    var days: Set<Int>?

    /// Set only to days that are closed, so it never happens.
    func isNever(openDays: Set<Int>) -> Bool { days.map { !$0.isEmpty && $0.isDisjoint(with: openDays) } ?? false }

    func applies(on day: Int) -> Bool { days.map { $0.isEmpty || $0.contains(day) } ?? true }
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
    /// In how many weeks of a month that amount is due. Nil means every week. See `withoutOffice`.
    var backOfficeWeeks: Int?
    var backOfficeWeeksByPerson: [UUID: Int] = [:]
    /// How many days count as a full week. People who work fewer get less of `backOfficeWeek`.
    var fullWeekDays = 5
    /// Back office time never begins before this, in minutes from midnight.
    var backOfficeFrom = 11 * 60
    /// Weekdays on which nobody gets back office time, 0 for Monday.
    var officeBlockedDays: Set<Int> = []
    /// Shifts shorter than this get no break.
    var breakFromShiftMinutes = 4 * 60
    /// Warn about too little rest, too long days and too short breaks.
    var checksWorkingTime = true
    /// Only shifts with this text are taken from an imported rota. Empty takes every shift.
    var importMarker = "R-1. OG"
    /// The areas of the shop.
    var areas: [Area] = []
    var floorsOn = false
    var floors: [Floor] = []
    var goodsIn = GoodsIn()
    /// What gets done every morning and evening by whoever is there.
    var morningList: [String] = []
    var eveningList: [String] = []
    /// People needed by weekday, for making rotas.
    var staffing: [Int: Staffing] = [:]
    var extraDays: [ExtraDay] = []
    /// The shortest day a made rota gives anyone.
    var minShiftMinutes = 4 * 60
    /// The months made here, such as "2027-02". Their hours are carried over.
    var rotaMonths: Set<String> = []

    func backOfficeWeek(_ person: UUID) -> Int? { backOfficeWeekByPerson[person] ?? backOfficeWeek }

    /// What someone should get this week, in minutes. Nil when all their free time is back office.
    /// The common amount shrinks for people who work fewer days than a full week. A person's
    /// own amount shrinks only for days they are on holiday or sick.
    func backOfficeTarget(_ person: UUID, in rota: WeekRota) -> Int? {
        guard let amount = backOfficeWeek(person) else { return nil }
        let worked = openDays.filter { day in rota.shift(person, day).map { !isOfficeShift($0.kind) } ?? false }.count
        guard worked > 0 else { return 0 }
        if isDailyOffice(person) {
            return amount * openDays.filter { day in
                !officeBlockedDays.contains(day) && rota.shift(person, day).map { !isOfficeShift($0.kind) } == true
            }.count
        }
        let full = backOfficeWeekByPerson[person] == nil
            ? max(worked, fullWeekDays)
            : worked + openDays.filter { rota.absence(person, $0) != nil }.count
        return Int((Double(amount * worked) / Double(full * slotMinutes)).rounded()) * slotMinutes
    }

    /// When back office can begin on a day, in minutes from midnight. A blocked day never gets there.
    func officeStart(on day: Int) -> Int { officeBlockedDays.contains(day) ? 24 * 60 : backOfficeFrom }

    func breakLength(for hours: TimeSpan) -> Int { hours.minutes >= breakFromShiftMinutes ? breakMinutes : 0 }

    /// The settings that change what a plan looks like, so that reordering a list does not count.
    var essence: Settings {
        var result = self
        for index in result.shifts.indices { result.shifts[index].name = nil }
        result.shifts.sort { $0.id < $1.id }
        result.tasks.sort { $0.id.uuidString < $1.id.uuidString }
        result.checksWorkingTime = true
        result.importMarker = ""
        for index in result.floors.indices { (result.floors[index].morningList, result.floors[index].eveningList) = ([], []) }
        (result.staffing, result.extraDays, result.rotaMonths, result.minShiftMinutes) = ([:], [], [], 0)
        return result
    }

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
        backOfficeWeekByPerson = try values.read(.backOfficeWeekByPerson, or: [:])
        backOfficeWeeks = try values.decodeIfPresent(Int.self, forKey: .backOfficeWeeks)
        backOfficeWeeksByPerson = try values.read(.backOfficeWeeksByPerson, or: [:])
        backOfficeFrom = try values.read(.backOfficeFrom, or: 11 * 60)
        officeBlockedDays = try values.read(.officeBlockedDays, or: [])
        fullWeekDays = try values.read(.fullWeekDays, or: 5)
        checksWorkingTime = try values.read(.checksWorkingTime, or: true)
        importMarker = try values.read(.importMarker, or: "R-1. OG")
        areas = try values.read(.areas, or: [])
        floorsOn = try values.read(.floorsOn, or: false)
        floors = try values.read(.floors, or: [])
        goodsIn = try values.read(.goodsIn, or: GoodsIn())
        morningList = try values.read(.morningList, or: [])
        eveningList = try values.read(.eveningList, or: [])
        staffing = try values.read(.staffing, or: [:])
        extraDays = try values.read(.extraDays, or: [])
        minShiftMinutes = try values.read(.minShiftMinutes, or: 4 * 60)
        rotaMonths = try values.read(.rotaMonths, or: [])
    }
}

/// Shifts and absences for one week, by day (0 is Monday) and then by person.
struct WeekRota: Codable, Hashable {
    var days: [Int: [UUID: Shift]] = [:]
    var absences: [Int: [UUID: Absence]] = [:]
    /// Days with an event (EVT), which need the tasks that are only done then.
    var events: Set<Int> = []
    /// Days without a delivery, so nobody is needed for goods in.
    var noGoods: Set<Int> = []

    var isEmpty: Bool { days.isEmpty && absences.isEmpty && events.isEmpty && noGoods.isEmpty }

    func shift(_ person: UUID, _ day: Int) -> Shift? { days[day]?[person] }
    func absence(_ person: UUID, _ day: Int) -> Absence? { absences[day]?[person] }

    /// Sets a shift, or a free day with nil. Either way the person is no longer absent.
    mutating func set(_ shift: Shift?, _ person: UUID, _ day: Int) {
        days[day, default: [:]][person] = shift
        if days[day]?.isEmpty == true { days[day] = nil }
        absences[day]?[person] = nil
        if absences[day]?.isEmpty == true { absences[day] = nil }
    }

    mutating func set(_ absence: Absence, _ person: UUID, _ day: Int) {
        set(nil, person, day)
        absences[day, default: [:]][person] = absence
    }

    /// Only the open days from `first` on, which is what a plan depends on.
    func planned(from first: Int, openDays: Set<Int>) -> WeekRota {
        func matters(_ day: Int) -> Bool { day >= first && openDays.contains(day) }
        return WeekRota(days: days.filter { matters($0.key) }, absences: absences.filter { matters($0.key) },
                        events: events.filter(matters), noGoods: noGoods.filter(matters))
    }
}

extension WeekRota {
    /// Weeks saved by version 1.2 or earlier have no absences.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        days = try values.decode([Int: [UUID: Shift]].self, forKey: .days)
        absences = try values.read(.absences, or: [:])
        events = try values.read(.events, or: [])
        noGoods = try values.read(.noGoods, or: [])
    }
}
