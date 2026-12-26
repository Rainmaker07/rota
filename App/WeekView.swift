import SwiftUI

struct WeekView: View {
    @EnvironmentObject private var store: Store
    @State private var editing: ShiftEdit?
    @State private var addsPerson = false
    @State private var newName = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    if store.data.people.isEmpty {
                        ContentUnavailableView(tr("Add your team"), systemImage: "person.2",
                                               description: Text(tr("Add each person once. Then set who works early or late.")))
                            .padding(.vertical, 40)
                    } else {
                        Text(tr("Tap a day to switch early, late or off. Hold for other hours."))
                            .foregroundStyle(.secondary)
                            .padding(.bottom, 8)
                        header
                        ForEach(store.data.people) { row($0) }
                    }
                    Button(tr("Add a person")) { newName = ""; addsPerson = true }
                        .fontWeight(.semibold)
                        .frame(minHeight: 44)
                }
                .padding(.horizontal, 20)
            }
            .safeAreaInset(edge: .bottom) { runBar }
            .navigationTitle(Week.title(store.monday, days: store.openDays))
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button(tr("Previous week"), systemImage: "chevron.left") { store.moveWeek(-1) }
                    Button(tr("Next week"), systemImage: "chevron.right") { store.moveWeek(1) }
                }
                ToolbarItem(placement: .topBarLeading) {
                    if store.lastWeekRota != nil && store.rota.days.isEmpty {
                        Button(tr("Copy last week")) { store.copyLastWeek() }
                    }
                }
            }
            .alert(tr("Add a person"), isPresented: $addsPerson) {
                TextField(tr("Name"), text: $newName)
                Button(tr("Add")) { store.addPerson(newName) }
                Button(tr("Cancel"), role: .cancel) {}
            }
            .sheet(item: $editing) { ShiftEditor(edit: $0) }
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            Color.clear.frame(width: 76, height: 1)
            ForEach(store.openDays, id: \.self) { day in
                VStack(spacing: 0) {
                    Text(Week.shortNames[day])
                    Text("\(Week.number(day, store.monday))")
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func row(_ person: Person) -> some View {
        HStack(spacing: 6) {
            Text(person.name)
                .fontWeight(.semibold)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(width: 76, alignment: .leading)
            ForEach(store.openDays, id: \.self) { cell(person, $0) }
        }
    }

    private func cell(_ person: Person, _ day: Int) -> some View {
        let shift = store.rota.shift(person.id, day)
        return Button { store.cycleShift(person, day) } label: {
            ShiftLabel(shift: shift, compact: store.openDays.count > 5)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(person.name), \(Week.names[day])")
        .accessibilityValue(shift.map { "\($0.kind.title), \(store.data.settings.hours($0).text)" } ?? tr("Off"))
        .contextMenu {
            Button(tr("Early {}", store.data.settings.early.text)) { store.setShift(Shift(kind: .early), person, day) }
            Button(tr("Late {}", store.data.settings.late.text)) { store.setShift(Shift(kind: .late), person, day) }
            Button(tr("Off")) { store.setShift(nil, person, day) }
            Button(tr("Other hours…")) { editing = ShiftEdit(person: person, day: day, shift: shift ?? Shift(kind: .early)) }
        }
    }

    private var runBar: some View {
        VStack(spacing: 8) {
            Button { Task { await store.runPlan() } } label: {
                HStack(spacing: 10) {
                    if store.isPlanning { ProgressView().tint(.white) }
                    Text(tr(store.isPlanning ? "Planning…" : store.plan == nil ? "Run the plan" : "Run again"))
                }
                .font(.body.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 36)
            }
            .buttonStyle(.borderedProminent)
            .disabled(!store.canRun || store.isPlanning)
            Text(status)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(.bar)
    }

    private var status: String {
        if store.plan == nil { return tr("Nothing is planned until you tap Run.") }
        return tr(store.planIsOutOfDate ? "Something changed since the last run." : "This week is planned.")
    }
}

private struct ShiftLabel: View {
    let shift: Shift?
    let compact: Bool

    var body: some View {
        content
            .font(.subheadline.weight(.semibold))
            .lineLimit(2)
            .minimumScaleFactor(0.6)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, minHeight: 44, maxHeight: 44)
            .foregroundStyle(shift?.kind == .late ? Color.white : shift == nil ? Color.secondary : Color.primary)
            .background {
                let shape = RoundedRectangle(cornerRadius: 10)
                switch shift?.kind {
                case .early: shape.fill(Palette.office)
                case .late: shape.fill(Palette.blue)
                case nil: shape.strokeBorder(.tertiary, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                }
            }
            .contentShape(Rectangle())
    }

    @ViewBuilder private var content: some View {
        if let custom = shift?.custom {
            Text("\(clock(custom.start))\n\(clock(custom.end))").font(.caption.weight(.semibold))
        } else if let shift {
            Text(compact ? String(shift.kind.title.prefix(1)) : shift.kind.title)
        } else {
            Text(compact ? "–" : tr("Off"))
        }
    }
}

struct ShiftEdit: Identifiable {
    let id = UUID()
    var person: Person
    var day: Int
    var shift: Shift
}

private struct ShiftEditor: View {
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    let edit: ShiftEdit
    @State private var kind = ShiftKind.early
    @State private var span = TimeSpan(start: 0, end: 0)

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker(tr("Shift"), selection: $kind) {
                        ForEach(ShiftKind.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    SpanRows(span: $span)
                } footer: {
                    Text(tr("Early or late decides which tasks they can get."))
                }
            }
            .navigationTitle("\(edit.person.name), \(Week.names[edit.day])")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("Cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("Save")) {
                        store.setShift(Shift(kind: kind, custom: span), edit.person, edit.day)
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium])
        .onAppear {
            kind = edit.shift.kind
            span = store.data.settings.hours(edit.shift)
        }
    }
}
