import SwiftUI

/// Everything the app remembers. It stays on this device, in one JSON file.
struct SavedData: Codable {
    var people: [Person] = []
    var settings = Settings()
    /// Keyed by the week's Monday, such as "2027-01-04".
    var rotas: [String: WeekRota] = [:]
    var plans: [String: WeekPlan] = [:]
    /// Nil until someone uses the switch. The app then follows the iPhone.
    var language: Language?
}

@MainActor
final class Store: ObservableObject {
    @Published var data = SavedData() { didSet { save() } }
    @Published var monday = Week.monday(of: Date())
    @Published var day = 0
    @Published var tab = AppTab.week
    @Published private(set) var isPlanning = false
    @Published var showsProblem = false
    private(set) var problem = ""

    static let historyWeeks = 8

    private let file: URL
    private var canSave = true

    init() {
        let folder = URL.applicationSupportDirectory
        file = folder.appendingPathComponent("rota.json")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: file.path) {
                data = try JSONDecoder().decode(SavedData.self, from: Data(contentsOf: file))
            }
            Language.current = language
        } catch {
            // Never write over a file that could not be read.
            canSave = false
            report(tr("Your saved rota could not be opened, so changes won’t be saved. {}", error.localizedDescription))
        }
        day = min(Week.dayIndex(Date()), 6)
        if !data.settings.openDays.contains(day) { day = openDays.first ?? 0 }
    }

    private func save() {
        guard canSave else { return }
        do {
            try JSONEncoder().encode(data).write(to: file, options: .atomic)
        } catch {
            report(tr("Your last change could not be saved. {}", error.localizedDescription))
        }
    }

    private func report(_ text: String) {
        problem = text
        showsProblem = true
    }

    var language: Language {
        get { data.language ?? .device }
        set {
            Language.current = newValue
            data.language = newValue
        }
    }

    // MARK: The week on screen

    var weekKey: String { Week.key(monday) }
    var openDays: [Int] { data.settings.openDays.sorted() }
    var rota: WeekRota { data.rotas[weekKey] ?? WeekRota() }
    var plan: WeekPlan? { data.plans[weekKey] }

    var planIsOutOfDate: Bool {
        guard let plan else { return false }
        return plan.rota != rota || plan.settings != data.settings
    }

    var canRun: Bool {
        data.people.contains { person in openDays.contains { rota.shift(person.id, $0) != nil } }
    }

    /// Plans from the weeks just before the one on screen, which the planner evens out against.
    var history: [DayPlan] {
        (1...Self.historyWeeks).flatMap { data.plans[Week.key(Week.adding(-$0, to: monday))]?.days ?? [] }
    }

    func moveWeek(_ count: Int) { monday = Week.adding(count, to: monday) }

    func setShift(_ shift: Shift?, _ person: Person, _ day: Int) {
        var week = rota
        week.set(shift, person.id, day)
        data.rotas[weekKey] = week
    }

    /// Each shift in turn, then off.
    func cycleShift(_ person: Person, _ day: Int) {
        let shifts = data.settings.shifts
        guard let kind = rota.shift(person.id, day)?.kind else {
            if let first = shifts.first { setShift(Shift(kind: first.id), person, day) }
            return
        }
        let next = (shifts.firstIndex { $0.id == kind } ?? shifts.count) + 1
        setShift(next < shifts.count ? Shift(kind: shifts[next].id) : nil, person, day)
    }

    /// Takes a shift away. This and later weeks lose it; earlier weeks keep its hours.
    func removeShift(_ type: ShiftType) {
        guard data.settings.shifts.count > 1 else { return }
        var changed = data
        changed.settings.removeShift(type.id)
        let thisWeek = Week.key(Week.monday(of: Date()))
        for (key, week) in data.rotas {
            for (day, shifts) in week.days {
                for (person, shift) in shifts where shift.kind == type.id {
                    let kept = Shift(kind: type.id, custom: shift.custom ?? type.span)
                    changed.rotas[key]?.set(key >= thisWeek ? nil : kept, person, day)
                }
            }
        }
        data = changed
    }

    var lastWeekRota: WeekRota? {
        data.rotas[Week.key(Week.adding(-1, to: monday))].flatMap { $0.days.isEmpty ? nil : $0 }
    }

    func copyLastWeek() {
        if let lastWeekRota { data.rotas[weekKey] = lastWeekRota }
    }

    func addPerson(_ name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { data.people.append(Person(name: name)) }
    }

    func rename(_ person: Person, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let index = data.people.firstIndex(where: { $0.id == person.id }) else { return }
        var changed = data
        changed.people[index].name = name
        // Finished plans show the name too.
        for key in changed.plans.keys {
            for d in changed.plans[key]!.days.indices {
                for p in changed.plans[key]!.days[d].people.indices
                where changed.plans[key]!.days[d].people[p].personID == person.id {
                    changed.plans[key]!.days[d].people[p].name = name
                }
            }
        }
        data = changed
    }

    /// Takes someone off the team and off this and later weeks. Earlier weeks keep their record.
    func remove(_ person: Person) {
        var changed = data
        changed.people.removeAll { $0.id == person.id }
        changed.settings.backOfficeWeekByPerson[person.id] = nil
        let thisWeek = Week.key(Week.monday(of: Date()))
        for key in changed.rotas.keys where key >= thisWeek {
            for day in 0..<7 where changed.rotas[key]!.shift(person.id, day) != nil {
                changed.rotas[key]!.set(nil, person.id, day)
            }
        }
        data = changed
    }

    /// The only place a plan is made, and only the Run button calls it.
    func runPlan() async {
        guard !isPlanning, canRun else { return }
        isPlanning = true
        defer { isPlanning = false }
        let key = weekKey, settings = data.settings, people = data.people, rota = rota, history = history
        let plan = await Task.detached(priority: .userInitiated) {
            Planner.plan(settings: settings, people: people, rota: rota, history: history)
        }.value
        data.plans[key] = plan
        guard weekKey == key else { return }
        if !plan.days.contains(where: { $0.day == day }) { day = plan.days.first?.day ?? day }
        tab = .day
    }
}

/// Weeks run Monday to Sunday.
enum Week {
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = 2
        return calendar
    }()
    static var shortNames: [String] { ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"].map { tr($0) } }
    static var names: [String] {
        ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"].map { tr($0) }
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
