import SwiftUI

/// The overview: one line per subject, with what is set now.
struct SetupView: View {
    @EnvironmentObject private var store: Store

    private var settings: Settings { store.data.settings }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    page(tr("Team"), "person.2.fill", people(store.data.people.count)) { TeamPage() }
                    page(tr("Shifts and open days"), "clock.fill", settings.shifts.map(\.title).joined(separator: ", ")) { ShiftsPage() }
                    page(tr("Staffing"), "person.3.fill", "") { StaffingPage() }
                }
                Section {
                    page(tr("Floors"), "stairs", settings.floorsOn ? "\(settings.floors.count)" : "") { FloorsPage() }
                    page(tr("Areas"), "mappin.and.ellipse", "\(settings.areas.count)") { AreasPage() }
                    page(tr("Goods in"), "shippingbox.fill", settings.goodsIn.isOn ? settings.goodsIn.span.text : "") { GoodsPage() }
                    page(tr("Checklists"), "list.bullet.clipboard", "") { ListsPage() }
                    page(tr("Tasks"), "checklist", "\(settings.tasks.count)",
                         warns: settings.tasks.contains { $0.isNever(openDays: settings.openDays) }) { TasksPage() }
                    page(tr("Customers"), "person.wave.2.fill", timesText(settings.customerTimes),
                         warns: settings.customerTimes.contains { $0.isNever(openDays: settings.openDays) }) { CustomersPage() }
                }
                Section {
                    page(tr("Breaks"), "cup.and.saucer.fill",
                         settings.breakMinutes == 0 ? tr("No breaks") : tr("{} min", "\(settings.breakMinutes)")) { BreaksPage() }
                    page(tr("Back office"), "desktopcomputer",
                         settings.backOfficeWeek.map(hoursText) ?? tr("All free time"),
                         warns: settings.backOfficeTimes.contains { $0.isNever(openDays: settings.openDays) }) { OfficePage() }
                }
                Section(tr("Language")) {
                    Picker(tr("Language"), selection: $store.language) {
                        ForEach(Language.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
            }
            .navigationTitle(tr("Set-up"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { UndoButton() }
        }
    }

    /// The one customer time, or how many there are.
    private func timesText(_ times: [StaffedTime]) -> String {
        times.count > 1 ? tr("{} times", "\(times.count)") : times.first?.span.text ?? ""
    }

    private func page<Page: View>(_ title: String, _ symbol: String, _ value: String, warns: Bool = false,
                                  @ViewBuilder content: () -> Page) -> some View {
        NavigationLink {
            content()
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { UndoButton() }
        } label: {
            LabeledContent {
                HStack(spacing: 6) {
                    if warns {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(Palette.warning)
                            .accessibilityLabel(tr("Never happens: its days are closed."))
                    }
                    Text(value).lineLimit(1)
                }
            } label: {
                Label(title, systemImage: symbol)
            }
        }
    }
}

/// "1 person" or "3 people".
func people(_ count: Int) -> String { count == 1 ? tr("1 person") : tr("{} people", "\(count)") }

/// "Mon Tue", or "Every day" for an empty set.
func daysText(_ days: Set<Int>) -> String {
    days.isEmpty ? tr("Every day") : days.sorted().map { Week.shortNames[$0] }.joined(separator: " ")
}

// MARK: Pages

private struct TeamPage: View {
    @EnvironmentObject private var store: Store
    @State private var removing: Person?
    @State private var newName = ""
    /// Sorted when the page appears, not while a person is open: a row that moved to another
    /// section would close the page under the finger.
    @State private var groups: [TeamGroup] = []

    var body: some View {
        Form {
            ForEach(groups, id: \.id) { group in
                Section {
                    ForEach(group.people) { listed in
                        // As they are now, which may be newer than the sorting.
                        let person = store.data.people.first { $0.id == listed.id } ?? listed
                        NavigationLink { PersonEditor(person: person) } label: {
                            LabeledContent(person.name, value: ownAmount(person))
                        }
                        .swipeActions {
                            Button(tr("Remove")) { removing = person }.tint(.red)
                        }
                    }
                } header: {
                    if let floor = group.floor {
                        Text(floor.name)
                    } else if group.isGoodsIn {
                        Text(tr("Goods in"))
                    } else if !store.data.settings.activeFloors.isEmpty {
                        Text(tr("No usual floor"))
                    }
                }
            }
            Section {
                HStack {
                    TextField(tr("New person"), text: $newName).onSubmit(add)
                    Button(tr("Add"), action: add)
                        .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            } footer: {
                Text(tr("Tap a person for their usual week, their tasks and their back office time."))
            }
        }
        .onAppear(perform: sort)
        // Someone added or removed.
        .onChange(of: store.data.people.map(\.id)) { sort() }
        .confirmationDialog(tr("Remove from the team?"), isPresented: $removing.isSet(), titleVisibility: .visible,
                            presenting: removing) { person in
            Button(tr("Remove {}", person.name), role: .destructive) { store.remove(person) }
        } message: { person in
            Text(tr("{} comes off the rota from today on. Earlier days stay as they are.", person.name))
        }
    }

    private func sort() {
        groups = teamGroups(store.data.people, settings: store.data.settings)
    }

    private func add() {
        store.addPerson(newName)
        newName = ""
    }

    /// Shown beside a name only when that person differs from everyone else.
    private func ownAmount(_ person: Person) -> String {
        store.data.settings.backOfficeWeekByPerson[person.id].map(hoursText) ?? ""
    }
}

private struct ShiftsPage: View {
    @EnvironmentObject private var store: Store
    @State private var removing: ShiftType?

    var body: some View {
        Form {
            Section(tr("Shifts")) {
                ForEach(Array(store.data.settings.shifts.enumerated()), id: \.element.id) { index, type in
                    NavigationLink { ShiftTypeEditor(type: type) } label: {
                        HStack(spacing: 10) {
                            RoundedRectangle(cornerRadius: 4).fill(Palette.shift(index).fill).frame(width: 18, height: 18)
                            LabeledContent(type.title, value: type.span.text)
                        }
                    }
                    .swipeActions {
                        if store.data.settings.shifts.count > 1 {
                            Button(tr("Remove")) { removing = type }.tint(.red)
                        }
                    }
                }
                .onMove { store.data.settings.shifts.move(fromOffsets: $0, toOffset: $1) }
                NavigationLink {
                    ShiftTypeEditor(type: ShiftType(span: TimeSpan(start: 9 * 60, end: 17 * 60 + 30)))
                } label: {
                    Text(tr("Add a shift")).foregroundStyle(Palette.blue)
                }
            }
            Section(tr("Open days")) {
                ForEach(0..<7, id: \.self) { day in
                    Toggle(Week.names[day], isOn: isOpen(day))
                        .disabled(store.openDays == [day])
                }
            }
            Section {
                Toggle(tr("Check working times"), isOn: $store.data.settings.checksWorkingTime)
            } footer: {
                Text(tr("Warns in the week about less than 11 hours of rest between shifts, more than 10 hours of work, and breaks under 30 minutes after 6 hours or 45 after 9. This is a reminder and not legal advice."))
            }
        }
        .confirmationDialog(tr("Remove this shift?"), isPresented: $removing.isSet(), titleVisibility: .visible,
                            presenting: removing) { type in
            Button(tr("Remove {}", type.title), role: .destructive) { store.removeShift(type) }
        } message: { type in
            Text(tr("People on {} become free from today on. Tasks that only {} can get are removed too.", type.title, type.title))
        }
    }

    private func isOpen(_ day: Int) -> Binding<Bool> {
        Binding {
            store.data.settings.openDays.contains(day)
        } set: { isOpen in
            if isOpen { store.data.settings.openDays.insert(day) } else { store.data.settings.openDays.remove(day) }
            if !store.openDays.contains(store.day) { store.day = store.openDays.first ?? 0 }
        }
    }
}

private struct TasksPage: View {
    @EnvironmentObject private var store: Store

    var body: some View {
        Form {
            Section {
                ForEach(store.data.settings.tasks) { task in
                    NavigationLink { TaskEditor(task: task) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            LabeledContent(task.title, value: time(task))
                            Text(details(task)).font(.footnote).foregroundStyle(.secondary)
                            if task.isNever(openDays: store.data.settings.openDays) { NeverNote() }
                        }
                    }
                }
                .onDelete { store.data.settings.tasks.remove(atOffsets: $0) }
                .onMove { store.data.settings.tasks.move(fromOffsets: $0, toOffset: $1) }
                NavigationLink { TaskEditor(task: DailyTask(name: "")) } label: {
                    Text(tr("Add a task")).foregroundStyle(Palette.blue)
                }
            } footer: {
                Text(tr("Swipe left to remove a task."))
            }
        }
    }

    /// Such as "08:00, 30 min". Empty when neither is set.
    private func time(_ task: DailyTask) -> String {
        [task.start.map(clock), task.minutes.map { tr("{} min", "\($0)") }].compactMap { $0 }.joined(separator: ", ")
    }

    /// Such as "Early, Mon Tue, 4 people".
    private func details(_ task: DailyTask) -> String {
        let shifts = task.shifts.isEmpty ? tr("Every shift")
            : store.data.settings.shifts.filter { task.shifts.contains($0.id) }.map(\.title).joined(separator: ", ")
        var parts = [shifts]
        if task.everyone { parts.append(tr("Everyone")) }
        if !task.days.isEmpty { parts.append(daysText(task.days)) }
        if task.eventOnly { parts.append("EVT") }
        if !task.excluded.isEmpty { parts.append(people(store.data.people.filter { !task.excluded.contains($0.id) }.count)) }
        return parts.joined(separator: " · ")
    }
}

private struct AreasPage: View {
    @EnvironmentObject private var store: Store
    @State private var newName = ""

    var body: some View {
        Form {
            Section {
                ForEach($store.data.settings.areas) { $area in
                    HStack {
                        TextField(tr("Area"), text: $area.name)
                        if store.data.settings.floorsOn {
                            Picker(tr("Floor"), selection: $area.floor) {
                                Text(tr("Any floor")).tag(UUID?.none)
                                ForEach(store.data.settings.floors) { Text($0.name).tag(UUID?.some($0.id)) }
                            }
                            .labelsHidden()
                        }
                    }
                }
                .onDelete { offsets in offsets.map { store.data.settings.areas[$0] }.forEach(store.removeArea) }
                .onMove { store.data.settings.areas.move(fromOffsets: $0, toOffset: $1) }
                HStack {
                    TextField(tr("New area"), text: $newName).onSubmit(add)
                    Button(tr("Add"), action: add)
                        .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            } footer: {
                Text(tr("Everyone gets an area for the day. Those there at closing also tidy, their own area where possible, so that none is left out. Give a person a fixed area under Team."))
            }
        }
    }

    private func add() {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { store.data.settings.areas.append(Area(name: name)) }
        newName = ""
    }
}

private struct FloorsPage: View {
    @EnvironmentObject private var store: Store
    @State private var newName = ""

    var body: some View {
        Form {
            Section {
                Toggle(tr("Multiple floors"), isOn: $store.data.settings.floorsOn)
            } footer: {
                Text(tr("Each floor needs its number of people while you serve customers, not counting breaks and back office. The app moves someone over where a floor would fall short."))
            }
            if store.data.settings.floorsOn {
                Section {
                    ForEach($store.data.settings.floors) { $floor in
                        NavigationLink { FloorPage(id: floor.id) } label: {
                            LabeledContent(floor.name, value: "\(floor.people)")
                        }
                    }
                    .onDelete { offsets in offsets.map { store.data.settings.floors[$0] }.forEach(store.removeFloor) }
                    .onMove { store.data.settings.floors.move(fromOffsets: $0, toOffset: $1) }
                    HStack {
                        TextField(tr("New floor"), text: $newName).onSubmit(add)
                        Button(tr("Add"), action: add)
                            .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
        }
    }

    private func add() {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { store.data.settings.floors.append(Floor(name: name)) }
        newName = ""
    }
}

private struct FloorPage: View {
    @EnvironmentObject private var store: Store
    let id: UUID

    private var floor: Binding<Floor> {
        Binding {
            store.data.settings.floors.first { $0.id == id } ?? Floor(name: "")
        } set: { new in
            if let index = store.data.settings.floors.firstIndex(where: { $0.id == id }) { store.data.settings.floors[index] = new }
        }
    }

    var body: some View {
        Form {
            Section {
                TextField(tr("Floor"), text: floor.name)
                Stepper(value: floor.people, in: 0...30) {
                    LabeledContent(tr("People needed"), value: "\(floor.wrappedValue.people)")
                }
            }
            ChecklistSection(title: tr("Mornings"), items: floor.morningList)
            ChecklistSection(title: tr("Evenings"), items: floor.eveningList)
        }
        .navigationTitle(floor.wrappedValue.name)
        .toolbar { EditButton() }
    }
}

private struct GoodsPage: View {
    @EnvironmentObject private var store: Store

    var body: some View {
        Form {
            Section {
                Toggle(tr("Goods in needs people"), isOn: $store.data.settings.goodsIn.isOn)
                if store.data.settings.goodsIn.isOn {
                    Stepper(value: $store.data.settings.goodsIn.people, in: 1...20) {
                        LabeledContent(tr("People"), value: "\(store.data.settings.goodsIn.people)")
                    }
                    SpanRows(span: $store.data.settings.goodsIn.span)
                }
            } footer: {
                Text(tr("The day plan gives this many people goods in, and a made rota has them at work for it. For a single day without a delivery, use the menu in Week."))
            }
            if store.data.settings.goodsIn.isOn {
                Section(tr("Delivery days")) {
                    ForEach(store.openDays, id: \.self) { day in
                        CheckRow(title: Week.names[day], isOn: !store.data.settings.goodsIn.offDays.contains(day)) {
                            store.data.settings.goodsIn.offDays.formSymmetricDifference([day])
                        }
                    }
                }
            }
        }
    }
}

private struct ListsPage: View {
    @EnvironmentObject private var store: Store

    var body: some View {
        Form {
            ChecklistSection(title: tr("Mornings"), items: $store.data.settings.morningList)
            ChecklistSection(title: tr("Evenings"), items: $store.data.settings.eveningList)
            Section {} footer: {
                Text(tr("Printed under every day on your own sheet, to cross off."))
            }
        }
        .toolbar { EditButton() }
    }
}

private struct ChecklistSection: View {
    let title: String
    @Binding var items: [String]
    @State private var new = ""

    var body: some View {
        Section {
            ForEach(items.indices, id: \.self) { index in
                // A row can still be asked for just after it was removed.
                TextField(title, text: Binding {
                    items.indices.contains(index) ? items[index] : ""
                } set: {
                    if items.indices.contains(index) { items[index] = $0 }
                })
            }
            .onDelete { items.remove(atOffsets: $0) }
            .onMove { items.move(fromOffsets: $0, toOffset: $1) }
            HStack {
                // Grows, so that a whole list can be pasted in at once.
                TextField(tr("Add a task"), text: $new, axis: .vertical)
                Button(tr("Add"), action: add)
                    .disabled(new.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        } header: {
            Text(title)
        }
    }

    private func add() {
        items += new.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        new = ""
    }
}

private struct CustomersPage: View {
    @EnvironmentObject private var store: Store

    var body: some View {
        Form {
            StaffedTimes(title: tr("Customer times"), times: $store.data.settings.customerTimes, add: tr("Add customer time"),
                         new: StaffedTime(span: TimeSpan(start: 9 * 60, end: 12 * 60), people: 1),
                         footer: tr("This many people are with customers, in turns of one hour. Nobody has two turns in a row. Tap a time to choose its days."))
        }
    }
}

private struct BreaksPage: View {
    @EnvironmentObject private var store: Store

    var body: some View {
        let countsOffice = store.data.settings.limitsBackOffice
        let limit = "\(store.data.settings.peopleOnBreakAtOnce)"
        Form {
            Section {
                Picker(tr("Length"), selection: $store.data.settings.breakMinutes) {
                    Text(tr("No breaks")).tag(0)
                    ForEach([15, 30, 45, 60, 75, 90], id: \.self) { Text(tr("{} min", "\($0)")).tag($0) }
                }
                Picker(tr("For shifts of at least"), selection: $store.data.settings.breakFromShiftMinutes) {
                    ForEach(2...9, id: \.self) { Text(tr("{} h", "\($0)")).tag($0 * 60) }
                }
            }
            Section {
                Stepper(countsOffice ? tr("On break or in back office: {}", limit) : tr("People on break at once: {}", limit),
                        value: $store.data.settings.peopleOnBreakAtOnce, in: 1...20)
            } header: {
                Text(tr("At the same time"))
            } footer: {
                Text(tr(countsOffice
                    ? "The most people on break or in the back office at once. The app keeps it as low as it can, with breaks still near the middle of the shift."
                    : "The most people on break at once. Set back office hours per week to count back office here too."))
            }
        }
    }
}

private struct OfficePage: View {
    @EnvironmentObject private var store: Store

    var body: some View {
        let settings = store.data.settings
        let isTooEarly = settings.backOfficeTimes.contains { $0.span.start < settings.backOfficeFrom }
        Form {
            Section {
                Picker(tr("Each person"), selection: $store.data.settings.backOfficeWeek) {
                    Text(tr("All free time")).tag(Int?.none)
                    OfficeAmounts()
                }
                if settings.backOfficeWeek != nil {
                    Picker(tr("How often"), selection: $store.data.settings.backOfficeWeeks) {
                        Text(tr("Every day")).tag(Int?.some(Settings.everyDay))
                        Text(tr("Every week")).tag(Int?.none)
                        MonthTimes()
                    }
                    if settings.backOfficeWeeks != Settings.everyDay {
                        Stepper(tr("A full week is {} days", "\(settings.fullWeekDays)"),
                                value: $store.data.settings.fullWeekDays, in: 1...7)
                    }
                }
                TimePicker(title: tr("Earliest start"), minutes: $store.data.settings.backOfficeFrom,
                           range: 0...(24 * 60 - slotMinutes))
            } header: {
                Text(tr(settings.backOfficeWeeks == Settings.everyDay ? "Back office per day" : "Back office per week"))
            } footer: {
                Text(tr(settings.backOfficeWeek == nil
                    ? "After the earliest start, all time without customers, a task or a break is back office."
                    : settings.backOfficeWeeks == Settings.everyDay
                    ? "Everyone gets this amount on each day they work. Time left over is shown as flexible."
                    : "People who work fewer days than a full week get less. It goes where the most people are left at work. Time left over is shown as flexible."))
            }
            Section {
                ForEach(settings.openDays.sorted(), id: \.self) { day in
                    Toggle(Week.names[day], isOn: isBlocked(day))
                }
            } header: {
                Text(tr("Days without back office"))
            } footer: {
                Text(tr("On these days nobody gets back office. Weekly hours go on the other days."))
            }
            StaffedTimes(title: tr("Back office times"), times: $store.data.settings.backOfficeTimes, add: tr("Add back office time"),
                         new: StaffedTime(span: TimeSpan(start: max(12 * 60, settings.backOfficeFrom), end: max(14 * 60, settings.backOfficeFrom + 60)), people: 1),
                         footer: isTooEarly
                            ? tr("Some of these begin before {}. They only count from then on, because of the earliest start above.", clock(settings.backOfficeFrom))
                            : tr("Only if you need people in the back office at set times."),
                         isWarning: isTooEarly)
        }
    }

    private func isBlocked(_ day: Int) -> Binding<Bool> {
        Binding {
            store.data.settings.officeBlockedDays.contains(day)
        } set: { isOn in
            if isOn { store.data.settings.officeBlockedDays.insert(day) } else { store.data.settings.officeBlockedDays.remove(day) }
        }
    }
}

private struct NeverNote: View {
    var body: some View {
        Text(tr("Never happens: its days are closed.")).font(.footnote).foregroundStyle(Palette.warning)
    }
}

private struct StaffedTimes: View {
    @EnvironmentObject private var store: Store
    let title: String
    @Binding var times: [StaffedTime]
    let add: String
    let new: StaffedTime
    let footer: String
    var isWarning = false

    var body: some View {
        Section {
            ForEach($times) { $time in
                NavigationLink { StaffedEditor(title: title, time: $time) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        LabeledContent(time.span.text, value: people(time.people))
                        Text(daysText(time.days ?? [])).font(.footnote).foregroundStyle(.secondary)
                        if time.isNever(openDays: store.data.settings.openDays) { NeverNote() }
                    }
                }
            }
            .onDelete { times.remove(atOffsets: $0) }
            Button(add) {
                var time = new
                time.id = UUID()
                times.append(time)
            }
        } header: {
            Text(title)
        } footer: {
            Text(footer).foregroundStyle(isWarning ? Palette.warning : Color.secondary)
        }
    }
}
