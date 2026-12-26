import SwiftUI

struct SetupView: View {
    @EnvironmentObject private var store: Store
    @State private var renaming: Person?
    @State private var name = ""
    @State private var removing: Person?

    var body: some View {
        NavigationStack {
            Form {
                Section("Usual hours") {
                    NavigationLink { SpanEditor(title: "Early shift", span: $store.data.settings.early) } label: {
                        LabeledContent("Early", value: store.data.settings.early.text)
                    }
                    NavigationLink { SpanEditor(title: "Late shift", span: $store.data.settings.late) } label: {
                        LabeledContent("Late", value: store.data.settings.late.text)
                    }
                    NavigationLink { OpenDays() } label: {
                        LabeledContent("Open days", value: store.openDays.map { Week.shortNames[$0] }.joined(separator: " "))
                    }
                }
                ForEach(ShiftKind.allCases, id: \.self) { taskSection($0) }
                staffedSection("Customer times", $store.data.settings.customerTimes, add: "Add customer time",
                               footer: "People at once are always with customers in these times.")
                staffedSection("Back office times", $store.data.settings.backOfficeTimes, add: "Add back office time",
                               footer: "Keeps this many people free for back office work. All other free time is back office too.")
                Section("Breaks") {
                    Picker("Length", selection: $store.data.settings.breakMinutes) {
                        Text("No breaks").tag(0)
                        ForEach([15, 30, 45, 60, 75, 90], id: \.self) { Text("\($0) min").tag($0) }
                    }
                    Stepper("People on break at once: \(store.data.settings.peopleOnBreakAtOnce)",
                            value: $store.data.settings.peopleOnBreakAtOnce, in: 1...20)
                    Picker("For shifts of at least", selection: $store.data.settings.breakFromShiftMinutes) {
                        ForEach(2...9, id: \.self) { Text("\($0) h").tag($0 * 60) }
                    }
                }
                teamSection
            }
            .navigationTitle("Set-up")
            .alert("Rename", isPresented: isRenaming, presenting: renaming) { person in
                TextField("Name", text: $name)
                Button("Save") { store.rename(person, to: name) }
                Button("Cancel", role: .cancel) {}
            }
            .confirmationDialog("Remove from the team?", isPresented: isRemoving, titleVisibility: .visible,
                                presenting: removing) { person in
                Button("Remove \(person.name)", role: .destructive) { store.remove(person) }
            } message: { person in
                Text("\(person.name) comes off this week and later weeks. Earlier plans stay as they are.")
            }
        }
    }

    private var isRenaming: Binding<Bool> { Binding { renaming != nil } set: { if !$0 { renaming = nil } } }
    private var isRemoving: Binding<Bool> { Binding { removing != nil } set: { if !$0 { removing = nil } } }

    private var teamSection: some View {
        Section("Team") {
            ForEach(store.data.people) { person in
                Button { name = person.name; renaming = person } label: {
                    Text(person.name).foregroundStyle(Color.primary)
                }
                .swipeActions {
                    Button("Remove") { removing = person }.tint(.red)
                }
            }
            .onMove { store.data.people.move(fromOffsets: $0, toOffset: $1) }
            if store.data.people.isEmpty {
                Text("Add people from the Week screen.").foregroundStyle(.secondary)
            }
        }
    }

    private func taskSection(_ kind: ShiftKind) -> some View {
        let tasks = store.data.settings.tasks.filter { $0.kind == kind }
        let hours = kind == .early ? store.data.settings.early : store.data.settings.late
        return Section("\(kind.title) tasks") {
            ForEach(tasks) { task in
                NavigationLink { TaskEditor(task: task) } label: {
                    LabeledContent(task.name, value: "\(clock(task.start)), \(task.minutes) min")
                }
            }
            .onDelete { offsets in
                let ids = offsets.map { tasks[$0].id }
                store.data.settings.tasks.removeAll { ids.contains($0.id) }
            }
            NavigationLink {
                TaskEditor(task: DailyTask(name: "", kind: kind, start: hours.start, minutes: 30))
            } label: {
                Text("Add \(kind.rawValue) task").foregroundStyle(Palette.blue)
            }
        }
    }

    private func staffedSection(_ title: String, _ times: Binding<[StaffedTime]>, add: String, footer: String) -> some View {
        Section {
            ForEach(times) { $time in
                NavigationLink { StaffedEditor(title: title, time: $time) } label: {
                    LabeledContent(time.span.text, value: time.people == 1 ? "1 person" : "\(time.people) people")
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

/// Start and end pickers that never let the end come before the start.
struct SpanRows: View {
    @Binding var span: TimeSpan

    var body: some View {
        TimePicker(title: "Start", minutes: Binding {
            span.start
        } set: { start in
            let length = max(slotMinutes, span.minutes)
            span = TimeSpan(start: start, end: max(span.end, min(24 * 60, start + (span.end > start ? slotMinutes : length))))
        }, range: 0...(24 * 60 - slotMinutes))
        TimePicker(title: "End", minutes: $span.end, range: (span.start + slotMinutes)...(24 * 60))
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
            Stepper("People at once: \(time.people)", value: $time.people, in: 1...30)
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
        .navigationTitle("Open days")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct TaskEditor: View {
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    @State var task: DailyTask

    private var name: String { task.name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        Form {
            TextField("Task name", text: $task.name)
            Picker("Shift", selection: $task.kind) {
                ForEach(ShiftKind.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            TimePicker(title: "Start", minutes: $task.start, range: 0...(24 * 60 - slotMinutes))
            Picker("Takes", selection: $task.minutes) {
                ForEach(Array(stride(from: 15, through: 240, by: 15)), id: \.self) { Text("\($0) min").tag($0) }
            }
        }
        .navigationTitle(name.isEmpty ? "New task" : name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button("Save") {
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
