import SwiftUI

struct SetupView: View {
    @EnvironmentObject private var store: Store
    @State private var removing: Person?

    var body: some View {
        NavigationStack {
            Form {
                Section(tr("Language")) {
                    Picker(tr("Language"), selection: $store.language) {
                        ForEach(Language.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                Section(tr("Usual hours")) {
                    NavigationLink { SpanEditor(title: tr("Early shift"), span: $store.data.settings.early) } label: {
                        LabeledContent(tr("Early"), value: store.data.settings.early.text)
                    }
                    NavigationLink { SpanEditor(title: tr("Late shift"), span: $store.data.settings.late) } label: {
                        LabeledContent(tr("Late"), value: store.data.settings.late.text)
                    }
                    NavigationLink { OpenDays() } label: {
                        LabeledContent(tr("Open days"), value: store.openDays.map { Week.shortNames[$0] }.joined(separator: " "))
                    }
                }
                ForEach(ShiftKind.allCases, id: \.self) { taskSection($0) }
                staffedSection(tr("Customer times"), $store.data.settings.customerTimes, add: tr("Add customer time"),
                               footer: tr("At least this many people are with customers in these times."))
                staffedSection(tr("Back office times"), $store.data.settings.backOfficeTimes, add: tr("Add back office time"),
                               footer: tr("Only if you need people in the back office at set times."))
                officeSection
                Section(tr("Breaks")) {
                    Picker(tr("Length"), selection: $store.data.settings.breakMinutes) {
                        Text(tr("No breaks")).tag(0)
                        ForEach([15, 30, 45, 60, 75, 90], id: \.self) { Text(tr("{} min", "\($0)")).tag($0) }
                    }
                    Picker(tr("For shifts of at least"), selection: $store.data.settings.breakFromShiftMinutes) {
                        ForEach(2...9, id: \.self) { Text(tr("{} h", "\($0)")).tag($0 * 60) }
                    }
                }
                togetherSection
                teamSection
            }
            .navigationTitle(tr("Set-up"))
            .confirmationDialog(tr("Remove from the team?"), isPresented: isRemoving, titleVisibility: .visible,
                                presenting: removing) { person in
                Button(tr("Remove {}", person.name), role: .destructive) { store.remove(person) }
            } message: { person in
                Text(tr("{} comes off this week and later weeks. Earlier plans stay as they are.", person.name))
            }
        }
    }

    private var isRemoving: Binding<Bool> { Binding { removing != nil } set: { if !$0 { removing = nil } } }

    private var officeSection: some View {
        Section {
            Picker(tr("Each person"), selection: $store.data.settings.backOfficeWeek) {
                Text(tr("All free time")).tag(Int?.none)
                OfficeAmounts()
            }
        } header: {
            Text(tr("Back office per week"))
        } footer: {
            Text(tr(store.data.settings.backOfficeWeek == nil
                ? "All time without customers, a task or a break is back office."
                : "Each person gets this much back office time. The rest of their time goes to customers."))
        }
    }

    private var togetherSection: some View {
        let countsOffice = store.data.settings.limitsBackOffice
        let limit = "\(store.data.settings.peopleOnBreakAtOnce)"
        return Section {
            Stepper(countsOffice ? tr("On break or in back office: {}", limit) : tr("People on break at once: {}", limit),
                    value: $store.data.settings.peopleOnBreakAtOnce, in: 1...20)
        } header: {
            Text(tr("At the same time"))
        } footer: {
            Text(tr(countsOffice
                ? "The most people away from customers at once. The app keeps it as low as it can, with breaks still near the middle of the shift."
                : "The most people on break at once. Set back office hours per week to count back office here too."))
        }
    }

    /// Shown beside a name only when that person differs from everyone else.
    private func ownAmount(_ person: Person) -> String {
        store.data.settings.backOfficeWeekByPerson[person.id].map(hoursText) ?? ""
    }

    private var teamSection: some View {
        Section(tr("Team")) {
            ForEach(store.data.people) { person in
                NavigationLink { PersonEditor(person: person) } label: {
                    LabeledContent(person.name, value: ownAmount(person))
                }
                .swipeActions {
                    Button(tr("Remove")) { removing = person }.tint(.red)
                }
            }
            .onMove { store.data.people.move(fromOffsets: $0, toOffset: $1) }
            if store.data.people.isEmpty {
                Text(tr("Add people from the Week screen.")).foregroundStyle(.secondary)
            }
        }
    }

    private func taskSection(_ kind: ShiftKind) -> some View {
        let tasks = store.data.settings.tasks.filter { $0.kind == kind }
        let hours = kind == .early ? store.data.settings.early : store.data.settings.late
        return Section(tr(kind == .early ? "Early tasks" : "Late tasks")) {
            ForEach(tasks) { task in
                NavigationLink { TaskEditor(task: task) } label: {
                    LabeledContent(task.name, value: details(task))
                }
            }
            .onDelete { offsets in
                let ids = offsets.map { tasks[$0].id }
                store.data.settings.tasks.removeAll { ids.contains($0.id) }
            }
            NavigationLink {
                TaskEditor(task: DailyTask(name: "", kind: kind, start: hours.start, minutes: 30))
            } label: {
                Text(tr(kind == .early ? "Add early task" : "Add late task")).foregroundStyle(Palette.blue)
            }
        }
    }

    /// Such as "08:00, 30 min". Empty when neither is set.
    private func details(_ task: DailyTask) -> String {
        [task.start.map(clock), task.minutes.map { tr("{} min", "\($0)") }].compactMap { $0 }.joined(separator: ", ")
    }

    private func staffedSection(_ title: String, _ times: Binding<[StaffedTime]>, add: String, footer: String) -> some View {
        Section {
            ForEach(times) { $time in
                NavigationLink { StaffedEditor(title: title, time: $time) } label: {
                    LabeledContent(time.span.text, value: time.people == 1 ? tr("1 person") : tr("{} people", "\(time.people)"))
                }
            }
            .onDelete { times.wrappedValue.remove(atOffsets: $0) }
            Button(add) {
                times.wrappedValue.append(StaffedTime(span: TimeSpan(start: 9 * 60, end: 12 * 60), people: 1))
            }
        } header: {
            Text(title)
        } footer: {
            Text(footer)
        }
    }
}

/// "7.5 h" or "7,5 Std."
func hoursText(_ minutes: Int) -> String {
    tr("{} h", (Double(minutes) / 60).formatted(
        .number.precision(.fractionLength(0...2)).locale(Language.current.locale)))
}

/// Picker choices from none to 40 hours, in half hours.
private struct OfficeAmounts: View {
    var body: some View {
        ForEach(Array(stride(from: 0, through: 40 * 60, by: 30)), id: \.self) { minutes in
            Text(hoursText(minutes)).tag(Int?.some(minutes))
        }
    }
}

private struct PersonEditor: View {
    @EnvironmentObject private var store: Store
    let person: Person
    @State private var name = ""

    var body: some View {
        Form {
            Section(tr("Name")) {
                TextField(tr("Name"), text: $name)
                    .onSubmit { store.rename(person, to: name) }
            }
            Section(tr("Back office per week")) {
                Picker(tr("Back office"), selection: $store.data.settings.backOfficeWeekByPerson[person.id]) {
                    Text(tr("Like everyone ({})", store.data.settings.backOfficeWeek.map(hoursText) ?? tr("All free time")))
                        .tag(Int?.none)
                    OfficeAmounts()
                }
            }
        }
        .navigationTitle(person.name)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { name = person.name }
        .onDisappear { if name != person.name { store.rename(person, to: name) } }
    }
}

/// Start and end pickers that never let the end come before the start.
struct SpanRows: View {
    @Binding var span: TimeSpan

    var body: some View {
        TimePicker(title: tr("Start"), minutes: Binding {
            span.start
        } set: { start in
            let length = max(slotMinutes, span.minutes)
            span = TimeSpan(start: start, end: max(span.end, min(24 * 60, start + (span.end > start ? slotMinutes : length))))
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

private struct SpanEditor: View {
    let title: String
    @Binding var span: TimeSpan

    var body: some View {
        Form { SpanRows(span: $span) }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
    }
}

private struct StaffedEditor: View {
    let title: String
    @Binding var time: StaffedTime

    var body: some View {
        Form {
            SpanRows(span: $time.span)
            Stepper(tr("People at once: {}", "\(time.people)"), value: $time.people, in: 1...30)
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct OpenDays: View {
    @EnvironmentObject private var store: Store

    var body: some View {
        Form {
            ForEach(0..<7, id: \.self) { day in
                Toggle(Week.names[day], isOn: Binding {
                    store.data.settings.openDays.contains(day)
                } set: { isOpen in
                    if isOpen {
                        store.data.settings.openDays.insert(day)
                    } else if store.data.settings.openDays.count > 1 {
                        store.data.settings.openDays.remove(day)
                        if store.day == day { store.day = store.openDays.first ?? 0 }
                    }
                })
            }
        }
        .navigationTitle(tr("Open days"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct TaskEditor: View {
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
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
            Section {
                TextField(tr("Task name"), text: $task.name)
                Picker(tr("Shift"), selection: $task.kind) {
                    ForEach(ShiftKind.allCases, id: \.self) { Text($0.title).tag($0) }
                }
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
                Text(explanation)
            }
        }
        .navigationTitle(name.isEmpty ? tr("New task") : name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button(tr("Save")) {
                task.name = name
                if let index = store.data.settings.tasks.firstIndex(where: { $0.id == task.id }) {
                    store.data.settings.tasks[index] = task
                } else {
                    store.data.settings.tasks.append(task)
                }
                dismiss()
            }
            .disabled(name.isEmpty)
        }
    }
}
