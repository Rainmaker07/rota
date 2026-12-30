import SwiftUI

/// Everything the app remembers. It stays on this device, in one JSON file.
struct SavedData: Codable, Equatable {
    var people: [Person] = []
    var settings = Settings()
    /// Keyed by the week's Monday, such as "2027-01-04".
    var rotas: [String: WeekRota] = [:]
    var plans: [String: WeekPlan] = [:]
    /// Nil until someone uses the switch. The app then follows the iPhone.
    var language: Language?
}

/// What a tap or swipe puts into the week.
enum Brush: Hashable {
    case shift(ShiftID), off, absence(Absence)
}

@MainActor
final class Store: ObservableObject {
    @Published var data = SavedData() {
        didSet {
            guard !isLoading else { return }
            remember(oldValue)
            saveSoon()
        }
    }
    @Published var monday = Week.monday(of: Date())
    @Published var day = 0
    @Published var tab = AppTab.week
    @Published var brush = Brush.shift("early")
    /// Start of today. Changes when the app comes back on another day.
    @Published private(set) var today = Week.calendar.startOfDay(for: Date())
    @Published private(set) var isPlanning = false
    @Published var showsProblem = false
    private(set) var problem = ""

    static let historyWeeks = 8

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
        isLoading = false
        showToday()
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

    // MARK: Saving

    private let file: URL
    private var canSave = true
    private var isLoading = true
    private var waiting: Task<Void, Never>?
    private let saving = DispatchQueue(label: "saving", qos: .utility)

    /// Saves shortly after the last change, away from the screen, so that tapping stays smooth.
    private func saveSoon() {
        guard canSave else { return }
        waiting?.cancel()
        waiting = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            self?.save(waits: false)
        }
    }

    /// Called when the app leaves the screen, because it may be closed right after.
    func saveNow() {
        guard waiting != nil else { return }
        save(waits: true)
    }

    private func save(waits: Bool) {
        waiting?.cancel()
        waiting = nil
        let data = data, file = file
        let write: @Sendable () -> Void = { [weak self] in
            do {
                try JSONEncoder().encode(data).write(to: file, options: .atomic)
            } catch {
                let reason = error.localizedDescription
                Task { @MainActor [weak self] in self?.report(tr("Your last change could not be saved. {}", reason)) }
            }
        }
        if waits { saving.sync(execute: write) } else { saving.async(execute: write) }
    }

    // MARK: Undo

    private var undoSteps: [SavedData] = []
    private var isUndoing = false
    /// Set while a swipe is going on. The whole swipe is one step.
    private var isGrouping = false, groupHasStep = false

    var canUndo: Bool { !undoSteps.isEmpty }

    private func remember(_ old: SavedData) {
        guard !isUndoing, !(isGrouping && groupHasStep) else { return }
        groupHasStep = true
        undoSteps.append(old)
        if undoSteps.count > 50 { undoSteps.removeFirst() }
    }

    func beginGroup() { isGrouping = true; groupHasStep = false }
    func endGroup() { isGrouping = false }

    func undo() {
        guard let last = undoSteps.popLast() else { return }
        isUndoing = true
        Language.current = last.language ?? .device
        data = last
        isUndoing = false
    }

    // MARK: Today

    private var thisMonday: Date { Week.monday(of: today) }
    var isThisWeek: Bool { monday == thisMonday }
    var isPastWeek: Bool { monday < thisMonday }

    func isToday(_ day: Int) -> Bool { isThisWeek && day == Week.dayIndex(today) }

    func showToday() {
        monday = thisMonday
        let index = Week.dayIndex(today)
        day = data.settings.openDays.contains(index) ? index : openDays.first ?? 0
    }

    /// Moves on when the app comes back on another day, unless someone was looking at another week.
    func comeBack() {
        let now = Week.calendar.startOfDay(for: Date())
        guard now != today else { return }
        let wasThisWeek = isThisWeek
        today = now
        if wasThisWeek { showToday() }
    }

    // MARK: The week on screen

    var weekKey: String { Week.key(monday) }
    var openDays: [Int] { data.settings.openDays.sorted() }
    var rota: WeekRota { data.rotas[weekKey] ?? WeekRota() }
    var plan: WeekPlan? { data.plans[weekKey] }
    private var lastMonday: Date { Week.adding(-1, to: monday) }

    /// The first day that planning again would change. Nil when the whole week is over.
    private var firstChangeableDay: Int? {
        isPastWeek ? nil : isThisWeek ? Week.dayIndex(today) : 0
    }

    var planIsOutOfDate: Bool {
        guard let plan, let first = firstChangeableDay else { return false }
        return plan.isOutOfDate(rota: rota, settings: data.settings, from: first)
    }

    private func hasShifts(from first: Int) -> Bool {
        data.people.contains { person in openDays.contains { $0 >= first && rota.shift(person.id, $0) != nil } }
    }

    var canRun: Bool { hasShifts(from: 0) }

    /// Days that planning can start from this week, so that earlier days stay as they were.
    var replanDays: [Int] {
        guard isThisWeek, plan != nil else { return [] }
        let now = Week.dayIndex(today)
        return [now, now + 1].filter { $0 > (openDays.first ?? 0) && hasShifts(from: $0) }
    }

    /// The day the main button plans from. Nil plans the whole week.
    var mainReplanDay: Int? { replanDays.first(where: isToday) }

    /// Whether there is nothing left to plan without changing days that are over.
    var isOver: Bool {
        isPastWeek || (isThisWeek && Week.dayIndex(today) > (openDays.first ?? 0) && replanDays.isEmpty)
    }

    var warnings: [WorkingTimeWarning] {
        WorkingTimeWarning.find(rota, lastWeek: data.rotas[Week.key(lastMonday)] ?? WeekRota(),
                                settings: data.settings, people: data.people)
    }

    /// Plans from the weeks just before the one on screen, which the planner evens out against.
    var history: [DayPlan] {
        (1...Self.historyWeeks).flatMap { data.plans[Week.key(Week.adding(-$0, to: monday))]?.days ?? [] }
    }

    func moveWeek(_ count: Int) { monday = Week.adding(count, to: monday) }

    private func changeRota(_ change: (inout WeekRota) -> Void) {
        var week = rota
        change(&week)
        if week != rota { data.rotas[weekKey] = week }
    }

    func toggleEvent(_ day: Int) {
        changeRota { $0.events.formSymmetricDifference([day]) }
    }

    func setShift(_ shift: Shift?, _ person: Person, _ day: Int) {
        changeRota { $0.set(shift, person.id, day) }
    }

    /// The chosen brush, or the first shift if that one was removed.
    var currentBrush: Brush {
        if case .shift(let id) = brush, data.settings.type(id) == nil {
            return data.settings.shifts.first.map { .shift($0.id) } ?? .off
        }
        return brush
    }

    private func has(_ brush: Brush, _ person: Person, _ day: Int) -> Bool {
        switch brush {
        case .shift(let id): return rota.shift(person.id, day)?.kind == id
        case .absence(let absence): return rota.absence(person.id, day) == absence
        case .off: return rota.shift(person.id, day) == nil && rota.absence(person.id, day) == nil
        }
    }

    /// Fills in a day from the brush. Days that already match stay as they are.
    func paint(_ person: Person, _ day: Int) { paint(currentBrush, person, day) }

    func paint(_ brush: Brush, _ person: Person, _ day: Int) {
        guard !has(brush, person, day) else { return }
        changeRota { week in
            switch brush {
            case .shift(let id): week.set(Shift(kind: id), person.id, day)
            case .absence(let absence): week.set(absence, person.id, day)
            case .off: week.set(nil, person.id, day)
            }
        }
    }

    /// Tapping a day that already has the brush clears it.
    func tap(_ person: Person, _ day: Int) {
        if has(currentBrush, person, day) { paint(.off, person, day) } else { paint(person, day) }
    }

    // MARK: Whole weeks

    private var lastWeekRota: WeekRota? { data.rotas[Week.key(lastMonday)] }
    var canCopyLastWeek: Bool { lastWeekRota?.days.isEmpty == false }

    /// Copies last week's shifts. Holidays and sick days are not copied, and those already set here stay.
    func copyLastWeek() {
        guard let last = lastWeekRota else { return }
        changeRota { week in
            for person in data.people {
                for day in 0..<7 where week.absence(person.id, day) == nil {
                    var shift = last.shift(person.id, day)
                    // Skip shifts that no longer exist.
                    if let kind = shift?.kind, data.settings.type(kind) == nil { shift = nil }
                    week.set(shift, person.id, day)
                }
            }
        }
    }

    var hasUsualWeek: Bool { data.people.contains { $0.usual?.isEmpty == false } }

    /// Fills the empty days of this week with everyone's usual shifts.
    func fillInUsualWeek() {
        changeRota { week in
            for person in data.people {
                for (day, shift) in person.usual ?? [:]
                where week.shift(person.id, day) == nil && week.absence(person.id, day) == nil {
                    week.set(shift, person.id, day)
                }
            }
        }
    }

    func saveAsUsualWeek() {
        let week = rota
        data.people = data.people.map { person in
            var person = person
            person.usual = Dictionary(uniqueKeysWithValues: (0..<7).compactMap { day in
                week.shift(person.id, day).map { (day, $0) }
            })
            return person
        }
    }

    // MARK: Team and shifts

    /// Changes this and later weeks from today on. Days that are over keep their record.
    private func clearComingDays(_ data: inout SavedData, _ isGone: (UUID, Shift?) -> Bool) {
        let thisWeek = Week.key(thisMonday), now = Week.dayIndex(today)
        for (key, week) in data.rotas where key >= thisWeek {
            var changed = week
            for day in (key == thisWeek ? now : 0)..<7 {
                let people = Set((week.days[day] ?? [:]).keys).union((week.absences[day] ?? [:]).keys)
                for person in people where isGone(person, week.shift(person, day)) { changed.set(nil, person, day) }
            }
            data.rotas[key] = changed
        }
    }

    func removeShift(_ type: ShiftType) {
        guard data.settings.shifts.count > 1 else { return }
        var changed = data
        changed.settings.removeShift(type.id)
        clearComingDays(&changed) { _, shift in shift?.kind == type.id }
        // Days that are over no longer know the shift, so they keep its hours themselves.
        for (key, week) in changed.rotas {
            for (day, shifts) in week.days {
                for (person, shift) in shifts where shift.kind == type.id && shift.custom == nil {
                    changed.rotas[key]?.set(Shift(kind: type.id, custom: type.span), person, day)
                }
            }
        }
        for index in changed.people.indices {
            changed.people[index].usual = changed.people[index].usual?.filter { $0.value.kind != type.id }
        }
        data = changed
    }

    func addPerson(_ name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { data.people.append(Person(name: name)) }
    }

    func rename(_ person: Person, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let index = data.people.firstIndex(where: { $0.id == person.id }),
              data.people[index].name != name else { return }
        var changed = data
        changed.people[index].name = name
        // Finished plans show the name too.
        for (key, plan) in data.plans {
            var plan = plan
            for d in plan.days.indices {
                for p in plan.days[d].people.indices where plan.days[d].people[p].personID == person.id {
                    plan.days[d].people[p].name = name
                }
            }
            changed.plans[key] = plan
        }
        data = changed
    }

    func remove(_ person: Person) {
        var changed = data
        changed.people.removeAll { $0.id == person.id }
        changed.settings.backOfficeWeekByPerson[person.id] = nil
        for index in changed.settings.tasks.indices { changed.settings.tasks[index].excluded.remove(person.id) }
        clearComingDays(&changed) { id, _ in id == person.id }
        data = changed
    }

    // MARK: The plan

    /// The only place a plan is made, and only the Run button and its menu call it.
    /// Days before `first` stay as they are.
    func runPlan(from first: Int = 0) async {
        guard !isPlanning, canRun else { return }
        isPlanning = true
        defer { isPlanning = false }
        let key = weekKey, settings = data.settings, people = data.people, rota = rota, history = history, previous = data.plans[weekKey]
        let new = await Task.detached(priority: .userInitiated) {
            Planner.plan(settings: settings, people: people, rota: rota, history: history,
                         previous: previous, from: previous == nil ? 0 : first)
        }.value
        data.plans[key] = new
        // Only show the plan if nobody went elsewhere in the meantime.
        guard weekKey == key, tab == .week else { return }
        let planned = new.days.map(\.day)
        if !planned.contains(day) || day < first { day = planned.first { $0 >= first } ?? day }
        tab = .day
    }

    /// Changes the plan of the day on screen by hand.
    func editDay(_ change: (inout DayPlan) -> Void) {
        guard let index = plan?.days.firstIndex(where: { $0.day == day }) else { return }
        var plans = data.plans
        change(&plans[weekKey]!.days[index])
        data.plans = plans
    }
}
