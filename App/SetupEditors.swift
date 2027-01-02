import SwiftUI

extension Binding {
    /// True while there is a value. Setting it to false clears the value.
    func isSet<Wrapped>() -> Binding<Bool> where Value == Wrapped? {
        Binding<Bool>(get: { wrappedValue != nil }, set: { if !$0 { wrappedValue = nil } })
    }
}

/// Picker choices from none to 40 hours, in half hours.
struct OfficeAmounts: View {
    var body: some View {
        ForEach(Array(stride(from: 0, through: 40 * 60, by: 30)), id: \.self) { minutes in
            Text(hoursText(minutes)).tag(Int?.some(minutes))
        }
    }
}

/// Picker choices for once to four times a month.
struct MonthTimes: View {
    var body: some View {
        ForEach(1..<Settings.everyWeek, id: \.self) { Text(timesAMonth($0)).tag(Int?.some($0)) }
    }
}

func timesAMonth(_ count: Int) -> String {
    if count == Settings.everyDay { return tr("Every day") }
    if count == Settings.everyWeek { return tr("Every week") }
    return count == 1 ? tr("Once a month") : tr("{} times a month", "\(count)")
}

/// Start and end pickers that never let the end come before the start.
struct SpanRows: View {
    @Binding var span: TimeSpan

    var body: some View {
        TimePicker(title: tr("Start"), minutes: Binding {
            span.start
        } set: { start in
            let length = max(slotMinutes, span.minutes)
            let end = span.end > start ? span.end : min(24 * 60, start + length)
            span = TimeSpan(start: start, end: end)
        }, range: 0...(24 * 60 - slotMinutes))
        TimePicker(title: tr("End"), minutes: $span.end, range: (span.start + slotMinutes)...(24 * 60))
    }
}

struct TimePicker: View {
    let title: String
    @Binding var minutes: Int
    let range: ClosedRange<Int>

    var body: some View {
        Picker(title, selection: $minutes) {
            ForEach(Array(stride(from: range.lowerBound, through: range.upperBound, by: slotMinutes)), id: \.self) {
                Text(clock($0)).tag($0)
            }
        }
    }
}

struct CheckRow: View {
    let title: String
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                Text(title).foregroundStyle(Color.primary)
                Spacer()
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isOn ? Palette.blue : Color.secondary)
            }
        }
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Rows to tick, where an empty set stands for all of them. The last tick can't be taken away.
private struct Choices<ID: Hashable>: View {
    let all: [(id: ID, title: String)]
    @Binding var chosen: Set<ID>

    var body: some View {
        let ids = Set(all.map(\.id))
        let ticked = chosen.isEmpty ? ids : chosen.intersection(ids)
        ForEach(all, id: \.id) { item in
            CheckRow(title: item.title, isOn: ticked.contains(item.id)) {
                var next = ticked
                if next.remove(item.id) == nil { next.insert(item.id) }
                if !next.isEmpty { chosen = next == ids ? [] : next }
            }
        }
    }
}

private struct DayChoices: View {
    @EnvironmentObject private var store: Store
    @Binding var days: Set<Int>

    var body: some View {
        // Chosen days that are closed are listed too, so that they can be unticked.
        let open = store.data.settings.openDays
        Section(tr("Days")) {
            Choices(all: open.union(days).sorted().map {
                (id: $0, title: open.contains($0) ? Week.names[$0] : tr("{} (closed)", Week.names[$0]))
            }, chosen: $days)
        }
    }
}

struct PersonEditor: View {
    @EnvironmentObject private var store: Store
    let person: Person
    @State private var name = ""

    private var index: Int? { store.data.people.firstIndex { $0.id == person.id } }

    var body: some View {
        Form {
            Section(tr("Name")) {
                TextField(tr("Name"), text: $name)
                    .onSubmit { store.rename(person, to: name) }
            }
            Section {
                NavigationLink(tr("Contract and time off")) { WorkPage(person: person.id) }
            }
            if let index {
                Section {
                    Picker(tr("Role"), selection: $store.data.people[index].role) {
                        Text(tr("No role")).tag(Role?.none)
                        ForEach(Role.allCases.filter { !$0.leadsFloor || store.data.settings.floorsOn
                            || store.data.people[index].role == $0 }, id: \.self) { Text($0.title).tag(Role?.some($0)) }
                    }
                    if store.data.settings.goodsIn.isOn || store.data.people[index].goodsIn == true {
                        Toggle(tr("Goods in team"), isOn: Binding {
                            store.data.people[index].goodsIn ?? false
                        } set: {
                            store.data.people[index].goodsIn = $0 ? true : nil
                        })
                    }
                    if store.data.settings.floorsOn, store.data.people[index].role?.hasUsualFloor != false,
                       store.data.people[index].goodsIn != true {
                        Picker(tr("Floor"), selection: $store.data.people[index].floor) {
                            Text(tr("App chooses")).tag(UUID?.none)
                            ForEach(store.data.settings.floors) { Text($0.name).tag(UUID?.some($0.id)) }
                        }
                    }
                }
            }
            if !store.data.settings.areas.isEmpty, let index {
                Section {
                    ForEach(store.data.settings.areas) { area in
                        CheckRow(title: area.name, isOn: store.data.people[index].areas.contains(area.id)) {
                            var chosen = Set(store.data.people[index].areas)
                            chosen.formSymmetricDifference([area.id])
                            // In the order the areas are set up.
                            store.data.people[index].areas = store.data.settings.areas.map(\.id).filter(chosen.contains)
                        }
                    }
                } header: {
                    Text(tr("Areas"))
                } footer: {
                    Text(tr("Nothing ticked means the app chooses."))
                }
            }
            Section {
                ForEach(store.openDays, id: \.self) { day in
                    Picker(Week.names[day], selection: usual(day)) {
                        Text(tr("Off")).tag(ShiftID?.none)
                        ForEach(store.data.settings.shifts) { Text($0.title).tag(ShiftID?.some($0.id)) }
                    }
                }
            } header: {
                Text(tr("Usual week"))
            } footer: {
                Text(tr("In Week, open the menu at the top right to fill in everyone’s usual week."))
            }
            if !store.data.settings.tasks.isEmpty {
                Section(tr("Tasks they can do")) {
                    ForEach(store.data.settings.tasks) { task in
                        CheckRow(title: task.title, isOn: !task.excluded.contains(person.id)) { toggle(task) }
                    }
                }
            }
            Section {
                Picker(tr("Back office"), selection: $store.data.settings.backOfficeWeekByPerson[person.id]) {
                    Text(tr("Like everyone ({})", store.data.settings.backOfficeWeek.map(hoursText) ?? tr("All free time")))
                        .tag(Int?.none)
                    OfficeAmounts()
                }
                if store.data.settings.backOfficeWeek(person.id) != nil {
                    Picker(tr("How often"), selection: $store.data.settings.backOfficeWeeksByPerson[person.id]) {
                        let common = store.data.settings.backOfficeWeeks
                        Text(tr("Like everyone ({})", common.map(timesAMonth) ?? tr("Every week"))).tag(Int?.none)
                        Text(tr("Every day")).tag(Int?.some(Settings.everyDay))
                        Text(tr("Every week")).tag(Int?.some(Settings.everyWeek))
                        MonthTimes()
                    }
                }
            } header: {
                Text(tr("Back office per week"))
            } footer: {
                Text(tr("An amount of their own is for the days they normally work. It only shrinks when they are on holiday or sick."))
                Text(tr("With a number of times a month, the app picks the weeks and gives different people different ones."))
                Text(tr("With “Every day”, the amount is for each day they work."))
            }
        }
        .navigationTitle(index.map { store.data.people[$0].name } ?? person.name)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { name = index.map { store.data.people[$0].name } ?? person.name }
        .onDisappear { store.rename(person, to: name) }
    }

    private func toggle(_ task: DailyTask) {
        guard let t = store.data.settings.tasks.firstIndex(where: { $0.id == task.id }) else { return }
        var excluded = task.excluded
        if excluded.remove(person.id) == nil { excluded.insert(person.id) }
        store.data.settings.tasks[t].excluded = excluded
    }

    private func usual(_ day: Int) -> Binding<ShiftID?> {
        Binding {
            index.flatMap { store.data.people[$0].usual?[day]?.kind }
        } set: { kind in
            guard let index else { return }
            var usual = store.data.people[index].usual ?? [:]
            usual[day] = kind.map { Shift(kind: $0) }
            store.data.people[index].usual = usual
        }
    }
}

struct ShiftTypeEditor: View {
    @EnvironmentObject private var store: Store
    @State var type: ShiftType
    @State private var name = ""

    private var cleanName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        Form {
            Section {
                TextField(tr("Shift name"), text: $name)
                SpanRows(span: $type.span)
            } footer: {
                Text(tr("Changes are saved as you go."))
            }
            Section {
                Toggle(tr("Full back office day"), isOn: Binding { type.isOffice ?? false } set: { type.isOffice = $0 ? true : nil })
            } footer: {
                Text(tr("For managers. Tick this on a shift to use it for a whole day in the back office."))
            }
        }
        .navigationTitle(cleanName.isEmpty ? tr("New shift") : cleanName)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if name.isEmpty, isKnown { name = type.title } }
        .onDisappear(perform: save)
    }

    /// Whether this is a shift that already has a name of its own or a built-in one.
    private var isKnown: Bool { type.name != nil || type.id == "early" || type.id == "late" }

    /// A shift without a name is not added, and an emptied name keeps the old one.
    private func save() {
        // An unchanged built-in name keeps following the language.
        if !cleanName.isEmpty, cleanName != type.title { type.name = cleanName }
        if isKnown { store.save(type) }
    }
}

struct StaffedEditor: View {
    let title: String
    @Binding var time: StaffedTime

    var body: some View {
        Form {
            Section {
                SpanRows(span: $time.span)
                Stepper(tr("People at once: {}", "\(time.people)"), value: $time.people, in: 1...30)
            }
            DayChoices(days: Binding { time.days ?? [] } set: { time.days = $0.isEmpty ? nil : $0 })
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct TaskEditor: View {
    @EnvironmentObject private var store: Store
    @State var task: DailyTask

    private var name: String { task.name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var explanation: String {
        switch (task.start, task.minutes) {
        case (nil, nil): return tr("One person gets this task for the day, with no time set.")
        case (nil, _): return tr("The app finds a good time for it during the shift.")
        case (_, nil): return tr("Shown at this time, but no time is set aside for it.")
        default: return tr("This time is set aside for the task.")
        }
    }

    var body: some View {
        Form {
            timeSection
            if task.start != nil || task.minutes != nil {
                Section {
                    Toggle(tr("Show the time on my sheet"), isOn: $task.showsTime)
                }
            }
            Section {
                Toggle(tr("Everyone on the shift gets it"), isOn: $task.everyone)
            } footer: {
                Text(tr("Each person on the ticked shifts does it, not just one."))
            }
            Section(tr("Shifts that can get it")) {
                Choices(all: store.data.settings.shifts.map { (id: $0.id, title: "\($0.title) \($0.span.text)") },
                        chosen: $task.shifts)
            }
            DayChoices(days: $task.days)
            if store.data.settings.floorsOn {
                Section {
                    Picker(tr("Floor"), selection: $task.floor) {
                        Text(tr("Any floor")).tag(UUID?.none)
                        ForEach(store.data.settings.floors) { Text($0.name).tag(UUID?.some($0.id)) }
                    }
                }
            }
            Section {
                ForEach(Role.allCases, id: \.self) { role in
                    CheckRow(title: role.title, isOn: task.roles.contains(role)) {
                        task.roles.formSymmetricDifference([role])
                    }
                }
            } header: {
                Text(tr("Only for"))
            } footer: {
                Text(tr("Nothing ticked means anyone."))
            }
            Section {
                Toggle(tr("Only on EVT days"), isOn: $task.eventOnly)
            } footer: {
                Text(tr("For an event such as a book release. Tick EVT above that day in Week."))
            }
            peopleSection
        }
        .navigationTitle(name.isEmpty ? tr("New task") : name)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { task.name = task.title }
        .onDisappear(perform: save)
    }

    private var timeSection: some View {
        Section {
            TextField(tr("Task name"), text: $task.name)
            Picker(tr("Start"), selection: $task.start) {
                Text(tr("No time")).tag(Int?.none)
                ForEach(Array(stride(from: 0, to: 24 * 60, by: slotMinutes)), id: \.self) {
                    Text(clock($0)).tag(Int?.some($0))
                }
            }
            Picker(tr("Takes"), selection: $task.minutes) {
                Text(tr("No time")).tag(Int?.none)
                ForEach(Array(stride(from: 15, through: 240, by: 15)), id: \.self) {
                    Text(tr("{} min", "\($0)")).tag(Int?.some($0))
                }
            }
        } footer: {
            Text("\(explanation) \(tr("Changes are saved as you go."))")
        }
    }

    @ViewBuilder private var peopleSection: some View {
        if !store.data.people.isEmpty {
            Section {
                ForEach(store.data.people) { person in
                    CheckRow(title: person.name, isOn: !task.excluded.contains(person.id)) {
                        if task.excluded.remove(person.id) == nil { task.excluded.insert(person.id) }
                    }
                }
            } header: {
                Text(tr("People who can do it"))
            } footer: {
                Text(tr("New people can do every task until you change it here."))
            }
        }
    }

    /// A new task without a name is not added, and an emptied name keeps the old one.
    private func save() {
        var saved = task
        saved.name = name
        if let index = store.data.settings.tasks.firstIndex(where: { $0.id == task.id }) {
            let old = store.data.settings.tasks[index]
            if name.isEmpty || name == old.title { saved.name = old.name }
            if saved != old { store.data.settings.tasks[index] = saved }
        } else if !name.isEmpty {
            store.data.settings.tasks.append(saved)
        }
    }
}
