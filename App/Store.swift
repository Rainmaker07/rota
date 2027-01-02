import SwiftUI

/// What a tap puts into the week.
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
    /// Says what Undo just took back.
    @Published var undoNote: UndoNote?
    private(set) var problem = ""

    static let historyWeeks = 8

    init() {
        let folder = URL.applicationSupportDirectory
        files = SaveFiles(folder: folder)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            data = try files.load()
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

    private let files: SaveFiles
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
        // Also waits for a save that is already under way.
        if waiting != nil { save(waits: true) } else { saving.sync {} }
    }

    /// Weeks older than this are kept in the second file.
    private static let weeksKeptClose = 12

    private func save(waits: Bool) {
        waiting?.cancel()
        waiting = nil
        let data = data, files = files
        let cutoff = Week.key(Week.adding(-Self.weeksKeptClose, to: Week.monday(of: today)))
        let write: @Sendable () -> Void = { [weak self] in
            do {
                try files.write(data, oldBefore: cutoff)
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

    var canUndo: Bool { !undoSteps.isEmpty }

    private func remember(_ old: SavedData) {
        guard !isUndoing else { return }
        undoSteps.append(old)
        if undoSteps.count > 50 { undoSteps.removeFirst() }
    }

    func undo() {
        guard let last = undoSteps.popLast() else { return }
        let now = data
        isUndoing = true
        Language.current = last.language ?? .device
        data = last
        isUndoing = false
        undoNote = UndoNote(text: describe(from: now, to: last))
    }

    private func describe(from now: SavedData, to last: SavedData) -> String {
        if now.language != last.language { return tr("Undone: language") }
        if now.people != last.people { return tr("Undone: team") }
        if now.settings != last.settings { return tr("Undone: set-up") }
        let weeks = Set(now.rotas.keys).union(last.rotas.keys).union(now.plans.keys).union(last.plans.keys)
        let changed = weeks.filter { now.rotas[$0] != last.rotas[$0] || now.plans[$0] != last.plans[$0] }.sorted()
        return tr("Undone: week of {}", changed.first.flatMap(Week.date(key:)).map(Week.longDay) ?? "")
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

    /// Whether whole-week actions can change anything here.
    var canFillWeek: Bool { firstChangeableDay != nil }

    var planIsOutOfDate: Bool {
        guard let plan, let first = firstChangeableDay else { return false }
        let fixed = Dictionary(data.people.compactMap { person in person.area.map { (person.id, $0) } },
                               uniquingKeysWith: { first, _ in first })
        let traits = Dictionary(data.people.map { ($0.id, $0.trait) }, uniquingKeysWith: { first, _ in first })
        return fixed != plan.fixedAreas ?? [:] || (!data.settings.activeFloors.isEmpty && traits != plan.traits)
            || plan.isOutOfDate(rota: rota, settings: data.settings, from: first)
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

    func toggleDelivery(_ day: Int) {
        changeRota { $0.noGoods.formSymmetricDifference([day]) }
    }

    /// Only the shop's leaders can have a whole day in the back office.
    func canWork(_ shift: ShiftID, _ person: Person) -> Bool {
        !data.settings.isOfficeShift(shift) || person.role?.canHaveOfficeDays == true
    }

    func setShift(_ shift: Shift?, _ person: Person, _ day: Int) {
        if let shift, !canWork(shift.kind, person) { return }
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
        if case .shift(let id) = brush, !canWork(id, person) { return }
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

    // MARK: Monthly rota

    var rotaMaker: RotaMaker {
        RotaMaker(people: data.people, settings: data.settings, rotas: data.rotas, calendar: Week.calendar)
    }

    func hasShifts(inMonth month: String) -> Bool {
        rotaMondays(month, Week.calendar).contains { data.rotas[Week.key($0)]?.days.isEmpty == false }
    }

    func makeRota(_ month: String) async {
        let maker = rotaMaker, from = dayKey(today, Week.calendar), before = data
        let result = await Task.detached(priority: .userInitiated) {
            maker.make(month, today: from, seed: UInt64.random(in: 1...UInt64.max))
        }.value
        // Something changed meanwhile, so the rota no longer fits.
        guard data == before else { return }
        var changed = data
        changed.rotas.merge(result.weeks) { _, new in new }
        changed.settings.rotaMonths.insert(month)
        data = changed
    }

    // MARK: Whole weeks

    private var lastWeekRota: WeekRota? { data.rotas[Week.key(lastMonday)] }
    var canCopyLastWeek: Bool { canFillWeek && lastWeekRota?.days.isEmpty == false }

    func copyLastWeek() {
        guard let last = lastWeekRota, let first = firstChangeableDay else { return }
        changeRota { $0.copy(last, people: data.people, settings: data.settings, from: first) }
    }

    var canFillInUsualWeek: Bool { canFillWeek && data.people.contains { $0.usual?.isEmpty == false } }

    func fillInUsualWeek() {
        guard let first = firstChangeableDay else { return }
        changeRota { $0.fillInUsual(data.people, settings: data.settings, from: first) }
    }

    func saveAsUsualWeek() {
        let week = rota, days = openDays
        data.people = data.people.map { person in
            var person = person
            person.saveUsual(from: week, days: days)
            return person
        }
    }

    // MARK: Import

    /// The first day of that week an import may change. Nil when the week is over.
    func firstDay(toImport monday: Date) -> Int? {
        monday < thisMonday ? nil : monday == thisMonday ? Week.dayIndex(today) : 0
    }

    func importRows(_ rows: [ImportRow], monday: Date) {
        guard let first = firstDay(toImport: monday) else { return }
        var changed = data
        changed.importRows(rows, week: Week.key(monday), from: first)
        data = changed
        self.monday = monday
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

    /// Adds or changes a shift. Days that are over keep the hours they had.
    func save(_ type: ShiftType) {
        var changed = data
        if let index = changed.settings.shifts.firstIndex(where: { $0.id == type.id }) {
            let old = changed.settings.shifts[index]
            guard old != type else { return }
            if old.span != type.span {
                let thisWeek = Week.key(thisMonday)
                for key in changed.rotas.keys where key <= thisWeek {
                    changed.rotas[key]?.pin(type.id, to: old.span, before: key == thisWeek ? Week.dayIndex(today) : 7)
                }
            }
            changed.settings.shifts[index] = type
        } else {
            changed.settings.shifts.append(type)
        }
        data = changed
    }

    func removeFloor(_ floor: Floor) {
        var changed = data
        changed.settings.floors.removeAll { $0.id == floor.id }
        for index in changed.people.indices where changed.people[index].floor == floor.id { changed.people[index].floor = nil }
        for index in changed.settings.areas.indices where changed.settings.areas[index].floor == floor.id {
            changed.settings.areas[index].floor = nil
        }
        for index in changed.settings.tasks.indices where changed.settings.tasks[index].floor == floor.id {
            changed.settings.tasks[index].floor = nil
        }
        data = changed
    }

    func removeArea(_ area: Area) {
        var changed = data
        changed.settings.areas.removeAll { $0.id == area.id }
        for index in changed.people.indices where changed.people[index].area == area.id { changed.people[index].area = nil }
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
        changed.settings.backOfficeWeeksByPerson[person.id] = nil
        for index in changed.settings.tasks.indices { changed.settings.tasks[index].excluded.remove(person.id) }
        clearComingDays(&changed) { id, _ in id == person.id }
        data = changed
    }

    // MARK: The plan

    /// Whose turn for back office it isn't in the week on screen.
    private var withoutOffice: Set<UUID> {
        let weeks = mondays(ofMonthWith: monday, calendar: Week.calendar)
        guard let index = weeks.firstIndex(of: monday) else { return [] }
        let plans = { (mondays: ArraySlice<Date>) in mondays.compactMap { self.data.plans[Week.key($0)] } }
        return data.settings.withoutOffice(data.people, index: index, count: weeks.count,
                                           earlier: plans(weeks[..<index]), later: plans(weeks[(index + 1)...]))
    }

    /// The only place a plan is made, and only the Run button and its menu call it.
    /// Days before `first` stay as they are.
    func runPlan(from first: Int = 0) async {
        guard !isPlanning, canRun else { return }
        isPlanning = true
        defer { isPlanning = false }
        let key = weekKey, settings = data.settings, people = data.people, rota = rota, history = history, previous = data.plans[weekKey]
        // Replanning part of a week keeps the turns it was planned with.
        let skipped = previous != nil && first > 0 ? previous?.withoutOffice ?? [] : withoutOffice
        let new = await Task.detached(priority: .userInitiated) {
            Planner.plan(settings: settings, people: people, rota: rota, history: history,
                         previous: previous, from: previous == nil ? 0 : first, withoutOffice: skipped)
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
        if !data.settings.activeFloors.isEmpty {
            plans[weekKey]!.days[index].coverFloors(data.settings)
            plans[weekKey]!.days[index].problems = plans[weekKey]!.days[index].findProblems(data.settings)
        }
        data.plans = plans
    }
}

/// Each undo gets its own note, so that the same words twice still show for the full time.
struct UndoNote: Equatable {
    let id = UUID()
    var text: String
}
