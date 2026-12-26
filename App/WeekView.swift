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
                                               description: Text(tr("Add each person once. Then set who works which shift.")))
                            .padding(.vertical, 40)
                    } else {
                        Text(tr(opensMenu ? "Tap a day to choose a shift or other hours." : "Tap a day to switch shift. Hold for other hours."))
                            .foregroundStyle(.secondary)
                            .padding(.bottom, 8)
                        header
                        ForEach(store.data.people) { row($0) }
                        legend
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

    /// Tapping through more than three shifts takes too long, so a tap lists them instead.
    private var opensMenu: Bool { store.data.settings.shifts.count > 3 }

    private var legend: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(store.data.settings.shifts.enumerated()), id: \.element.id) { index, type in
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 4).fill(Palette.shift(index).fill).frame(width: 16, height: 16)
                    Text(type.title)
                    Text(type.span.text).foregroundStyle(.secondary)
                }
                .font(.footnote)
            }
        }
        .padding(.top, 10)
    }

    private func cell(_ person: Person, _ day: Int) -> some View {
        let shift = store.rota.shift(person.id, day)
        let settings = store.data.settings
        let label = ShiftLabel(shift: shift, settings: settings, compact: store.openDays.count > 5)
        return Group {
            if opensMenu {
                Menu { choices(person, day, shift) } label: { label }
            } else {
                Button { store.cycleShift(person, day) } label: { label }
                    .contextMenu { choices(person, day, shift) }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(person.name), \(Week.names[day])")
        .accessibilityValue(shift.map { "\(settings.type($0.kind)?.title ?? ""), \(settings.hours($0).text)" } ?? tr("Off"))
    }

    @ViewBuilder private func choices(_ person: Person, _ day: Int, _ shift: Shift?) -> some View {
        ForEach(store.data.settings.shifts) { type in
            Button("\(type.title) \(type.span.text)") { store.setShift(Shift(kind: type.id), person, day) }
        }
        Button(tr("Off")) { store.setShift(nil, person, day) }
        Button(tr("Other hours…")) {
            let usual = Shift(kind: store.data.settings.shifts.first?.id ?? "")
            editing = ShiftEdit(person: person, day: day, shift: shift ?? usual)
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
    let settings: Settings
    let compact: Bool

    private var type: ShiftType? { shift.flatMap { settings.type($0.kind) } }

    private var colors: (fill: Color, text: Color)? {
        guard let shift else { return nil }
        guard let index = settings.shifts.firstIndex(where: { $0.id == shift.kind }) else {
            // The shift was removed, but this earlier week still shows its hours.
            return (Color(.secondarySystemBackground), .primary)
        }
        return Palette.shift(index)
    }

    var body: some View {
        content
            .minimumScaleFactor(0.6)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 2)
            .frame(maxWidth: .infinity, minHeight: 44, maxHeight: 44)
            .foregroundStyle(colors?.text ?? Color.secondary)
            .background {
                let shape = RoundedRectangle(cornerRadius: 10)
                if let colors {
                    shape.fill(colors.fill)
                } else {
                    shape.strokeBorder(.tertiary, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                }
            }
            .contentShape(Rectangle())
    }

    @ViewBuilder private var content: some View {
        if let custom = shift?.custom {
            Text("\(clock(custom.start))\n\(clock(custom.end))").font(.caption.weight(.semibold)).lineLimit(2)
        } else if let type {
            Text(compact ? type.shortTitle(among: settings.shifts) : type.title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(type.title.contains(" ") ? 2 : 1)
        } else {
            Text(compact ? "–" : tr("Off")).font(.subheadline.weight(.semibold)).lineLimit(1)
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
    @State private var kind: ShiftID = ""
    @State private var span = TimeSpan(start: 0, end: 0)

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker(tr("Shift"), selection: $kind) {
                        ForEach(store.data.settings.shifts) { Text($0.title).tag($0.id) }
                    }
                    SpanRows(span: $span)
                } footer: {
                    Text(tr("The shift decides which tasks they can get."))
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
            let shifts = store.data.settings.shifts
            kind = shifts.contains { $0.id == edit.shift.kind } ? edit.shift.kind : shifts.first?.id ?? ""
            span = store.data.settings.hours(edit.shift)
        }
    }
}
