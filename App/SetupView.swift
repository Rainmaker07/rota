import SwiftUI

struct SetupView: View {
    @EnvironmentObject private var store: Store
    @State private var removing: Person?
    @State private var removingShift: ShiftType?

    var body: some View {
        NavigationStack {
            Form {
                Section(tr("Language")) {
                    Picker(tr("Language"), selection: $store.language) {
                        ForEach(Language.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                shiftSection
                Section(tr("Open days")) {
                    NavigationLink { OpenDays() } label: {
                        Text(store.openDays.map { Week.shortNames[$0] }.joined(separator: " "))
                    }
                }
                taskSection
                staffedSection(tr("Customer times"), $store.data.settings.customerTimes, add: tr("Add customer time"),
                               footer: tr("This many people are with customers, in turns of one hour. Nobody has two turns in a row."))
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
            .confirmationDialog(tr("Remove this shift?"), isPresented: isRemovingShift, titleVisibility: .visible,
                                presenting: removingShift) { type in
                Button(tr("Remove {}", type.title), role: .destructive) { store.removeShift(type) }
            } message: { type in
                Text(tr("People on {} become free this week and later. Tasks that only {} can get are removed too.",
                        type.title, type.title))
            }
        }
    }

    private var isRemoving: Binding<Bool> { Binding { removing != nil } set: { if !$0 { removing = nil } } }

    private var isRemovingShift: Binding<Bool> {
        Binding { removingShift != nil } set: { if !$0 { removingShift = nil } }
    }

    private var officeSection: some View {
        Section {
            Picker(tr("Each person"), selection: $store.data.settings.backOfficeWeek) {
                Text(tr("All free time")).tag(Int?.none)
                OfficeAmounts()
            }
            TimePicker(title: tr("Earliest start"), minutes: $store.data.settings.backOfficeFrom,
                       range: 0...(24 * 60 - slotMinutes))
        } header: {
            Text(tr("Back office per week"))
        } footer: {
            Text(tr(store.data.settings.backOfficeWeek == nil
                ? "After the earliest start, all time without customers, a task or a break is back office."
                : "Each person gets this much back office time, when the most people are left at work. Time left over is shown as flexible."))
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
                ? "The most people on break or in the back office at once. The app keeps it as low as it can, with breaks still near the middle of the shift."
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

    private var shiftSection: some View {
        Section(tr("Shifts")) {
            ForEach(Array(store.data.settings.shifts.enumerated()), id: \.element.id) { index, type in
                NavigationLink { ShiftTypeEditor(type: type, isNew: false) } label: {
                    HStack(spacing: 10) {
                        RoundedRectangle(cornerRadius: 4).fill(Palette.shift(index).fill).frame(width: 18, height: 18)
                        LabeledContent(type.title, value: type.span.text)
                    }
                }
                .swipeActions {
                    if store.data.settings.shifts.count > 1 {
                        Button(tr("Remove")) { removingShift = type }.tint(.red)
                    }
                }
            }
            .onMove { store.data.settings.shifts.move(fromOffsets: $0, toOffset: $1) }
            NavigationLink {
                ShiftTypeEditor(type: ShiftType(name: "", span: TimeSpan(start: 9 * 60, end: 17 * 60 + 30)), isNew: true)
            } label: {
                Text(tr("Add a shift")).foregroundStyle(Palette.blue)
            }
        }
    }

    private var taskSection: some View {
        Section(tr("Tasks")) {
            ForEach(store.data.settings.tasks) { task in
                NavigationLink { TaskEditor(task: task) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        LabeledContent(task.name, value: details(task))
                        Text(shiftNames(task)).font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            .onDelete { store.data.settings.tasks.remove(atOffsets: $0) }
            .onMove { store.data.settings.tasks.move(fromOffsets: $0, toOffset: $1) }
            NavigationLink { TaskEditor(task: DailyTask(name: "")) } label: {
                Text(tr("Add a task")).foregroundStyle(Palette.blue)
            }
        }
    }

    private func shiftNames(_ task: DailyTask) -> String {
        task.shifts.isEmpty ? tr("Every shift")
            : store.data.settings.shifts.filter { task.shifts.contains($0.id) }.map(\.title).joined(separator: ", ")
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
                times.wrappedValue.append(StaffedTime(span: TimeSpan(start: 12 * 60, end: 14 * 60), people: 1))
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

private struct ShiftTypeEditor: View {
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    @State var type: ShiftType
    let isNew: Bool
    @State private var name = ""

    private var cleanName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        Form {
            TextField(tr("Shift name"), text: $name)
            SpanRows(span: $type.span)
        }
        .navigationTitle(cleanName.isEmpty ? tr("New shift") : cleanName)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if name.isEmpty { name = type.title } }
        .toolbar {
            Button(tr("Save")) {
                // An unchanged built-in name keeps following the language.
                if cleanName != type.title { type.name = cleanName }
                if isNew {
                    store.data.settings.shifts.append(type)
                } else if let index = store.data.settings.shifts.firstIndex(where: { $0.id == type.id }) {
                    store.data.settings.shifts[index] = type
                }
                dismiss()
            }
            .disabled(cleanName.isEmpty)
        }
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

    private func choice(_ title: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title).foregroundStyle(Color.primary)
                Spacer()
                if isOn { Image(systemName: "checkmark").fontWeight(.semibold) }
            }
        }
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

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
            Section {
                choice(tr("Every shift"), isOn: task.shifts.isEmpty) { task.shifts = [] }
                ForEach(store.data.settings.shifts) { type in
                    choice("\(type.title) \(type.span.text)", isOn: task.shifts.contains(type.id)) {
                        if task.shifts.remove(type.id) == nil { task.shifts.insert(type.id) }
                    }
                }
            } header: {
                Text(tr("Who can get it"))
            } footer: {
                Text(tr("Choose one or more shifts, or every shift."))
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
