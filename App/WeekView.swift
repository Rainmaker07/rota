import SwiftUI

struct WeekView: View {
    @EnvironmentObject private var store: Store
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var editing: ShiftEdit?
    @State private var addsPerson = false
    @State private var newName = ""
    @State private var asksToCopy = false
    @State private var asksToSaveUsual = false
    @State private var imports = false
    @State private var makesRota = false

    /// Whether any task is tied to event days. The row also stays while a day here is ticked.
    private var showsEvents: Bool { store.data.settings.tasks.contains(where: \.eventOnly) || !store.rota.events.isEmpty }

    /// With many days or large text, names go above the days so that each day stays easy to tap.
    private var isStacked: Bool { store.openDays.count > 5 || typeSize.isAccessibilitySize }

    var body: some View {
        let warnings = store.warnings
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: isStacked ? 10 : 6) {
                    if store.data.people.isEmpty {
                        ContentUnavailableView(tr("Add your team"), systemImage: "person.2",
                                               description: Text(tr("Add each person once. Then set who works which shift.")))
                            .padding(.vertical, 40)
                        Button(tr("Import rota"), systemImage: "doc.viewfinder") { imports = true }
                            .fontWeight(.semibold)
                            .frame(minHeight: 44)
                    } else {
                        header
                        if showsEvents { eventRow }
                        if store.data.settings.goodsIn.isOn { deliveryRow }
                        ForEach(store.data.people) { person in
                            WeekRow(person: person, isStacked: isStacked,
                                    warned: Set(warnings.filter { $0.personID == person.id }.map(\.day)),
                                    editing: $editing)
                        }
                        ForEach(warnings, id: \.self) { warning in
                            Label(warning.text, systemImage: "exclamationmark.triangle.fill")
                                .font(.footnote)
                                .foregroundStyle(Palette.warning)
                                .padding(.top, 4)
                        }
                    }
                    Button(tr("Add a person"), systemImage: "person.badge.plus") { newName = ""; addsPerson = true }
                        .fontWeight(.semibold)
                        .frame(minHeight: 44)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 12)
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                if !store.data.people.isEmpty { BrushBar() }
            }
            .safeAreaInset(edge: .bottom) { RunBar() }
            .navigationTitle(Week.title(store.monday))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { tools }
            .alert(tr("Add a person"), isPresented: $addsPerson) {
                TextField(tr("Name"), text: $newName)
                Button(tr("Add")) { store.addPerson(newName) }
                Button(tr("Cancel"), role: .cancel) {}
            }
            .sheet(item: $editing) { ShiftEditor(edit: $0) }
            .sheet(isPresented: $imports) { ImportView() }
            .sheet(isPresented: $makesRota) { MonthView() }
            .confirmationDialog(tr("Copy last week?"), isPresented: $asksToCopy, titleVisibility: .visible) {
                Button(tr("Copy last week")) { store.copyLastWeek() }
            } message: {
                Text(tr("Days from today on are replaced by last week’s shifts. Earlier days stay as they are."))
            }
            .confirmationDialog(tr("Save this week as the usual one?"), isPresented: $asksToSaveUsual, titleVisibility: .visible) {
                Button(tr("Save as the usual week")) { store.saveAsUsualWeek() }
            } message: {
                Text(tr("This replaces everyone’s usual week. Holidays and sick days keep what was usual before."))
            }
        }
    }

    @ToolbarContentBuilder private var tools: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarLeading) {
            Button(tr("Previous week"), systemImage: "chevron.left") { store.moveWeek(-1) }
            Button(tr("Next week"), systemImage: "chevron.right") { store.moveWeek(1) }
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            if !store.isThisWeek {
                Button(tr("This week"), systemImage: "calendar.badge.clock") { store.showToday() }
            }
            Menu {
                UndoButton()
                Divider()
                Button(tr("Monthly rota…"), systemImage: "calendar") { makesRota = true }
                Button(tr("Import rota"), systemImage: "doc.viewfinder") { imports = true }
                Button(tr("Copy last week"), systemImage: "doc.on.doc") { asksToCopy = true }
                    .disabled(!store.canCopyLastWeek)
                Button(tr("Fill in the usual week"), systemImage: "wand.and.stars") { store.fillInUsualWeek() }
                    .disabled(!store.canFillInUsualWeek)
                Button(tr("Save as the usual week"), systemImage: "square.and.arrow.down") { asksToSaveUsual = true }
                    .disabled(store.rota.days.isEmpty)
            } label: {
                Label(tr("More"), systemImage: "ellipsis.circle")
            }
        }
    }

    /// Tick the days with an event, so that the tasks for those days get done.
    private var eventRow: some View {
        VStack(alignment: .leading, spacing: 2) {
            if isStacked { Text("EVT").font(.footnote.weight(.semibold)) }
            HStack(spacing: 6) {
                if !isStacked {
                    Text("EVT").font(.footnote.weight(.semibold)).frame(width: WeekRow.nameWidth, alignment: .leading)
                }
                ForEach(store.openDays, id: \.self) { day in
                    let isOn = store.rota.events.contains(day)
                    Button { store.toggleEvent(day) } label: {
                        Image(systemName: isOn ? "checkmark.square.fill" : "square")
                            .font(.title3)
                            .foregroundStyle(isOn ? Palette.blue : Color.secondary)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(tr("Event on {}", Week.names[day]))
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
        }
    }

    /// Untick a day when no delivery comes.
    private var deliveryRow: some View {
        VStack(alignment: .leading, spacing: 2) {
            if isStacked { Text(tr("GI")).font(.footnote.weight(.semibold)) }
            HStack(spacing: 6) {
                if !isStacked {
                    Text(tr("GI")).font(.footnote.weight(.semibold)).frame(width: WeekRow.nameWidth, alignment: .leading)
                }
                ForEach(store.openDays, id: \.self) { day in
                    let isDue = store.data.settings.goodsIn.isDue(on: day)
                    let isOn = isDue && !store.rota.noGoods.contains(day)
                    Button { store.toggleDelivery(day) } label: {
                        Image(systemName: isOn ? "checkmark.square.fill" : "square")
                            .font(.title3)
                            .foregroundStyle(isOn ? Palette.blue : Color.secondary)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!isDue)
                    .opacity(isDue ? 1 : 0.3)
                    .accessibilityLabel(tr("Delivery on {}", Week.names[day]))
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            if !isStacked { Color.clear.frame(width: WeekRow.nameWidth, height: 1) }
            ForEach(store.openDays, id: \.self) { day in
                let isToday = store.isToday(day)
                VStack(spacing: 0) {
                    Text(Week.shortNames[day])
                    Text("\(Week.number(day, store.monday))")
                }
                .font(isToday ? .footnote.bold() : .footnote)
                .foregroundStyle(isToday ? Palette.blue : Color.secondary)
                .frame(maxWidth: .infinity)
            }
        }
        .padding(.top, 8)
    }
}

/// Choose a shift here, then tap days to fill it in.
private struct BrushBar: View {
    @EnvironmentObject private var store: Store

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(store.data.settings.shifts.enumerated()), id: \.element.id) { index, type in
                        let color = Palette.shift(index).fill
                        chip(.shift(type.id), title: type.title, detail: type.span.text) {
                            RoundedRectangle(cornerRadius: 4).fill(color).frame(width: 14, height: 14)
                        }
                    }
                    chip(.off, title: tr("Off"), detail: nil) { Image(systemName: "eraser") }
                    ForEach(Absence.allCases, id: \.self) { absence in
                        chip(.absence(absence), title: absence.title, detail: nil) {
                            Image(systemName: Palette.symbol(absence))
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 2)
            }
            Text(tr("Choose one, then tap days. Hold a day for other hours."))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 20)
        }
        .padding(.vertical, 8)
        .background(.bar)
    }

    private func chip<Icon: View>(_ brush: Brush, title: String, detail: String?,
                                  @ViewBuilder icon: () -> Icon) -> some View {
        let isOn = store.currentBrush == brush
        return Button { store.brush = brush } label: {
            HStack(spacing: 6) {
                icon()
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).font(.subheadline.weight(.semibold))
                    if let detail { Text(detail).font(.caption2).foregroundStyle(.secondary) }
                }
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12).strokeBorder(isOn ? Palette.blue : Color.clear, lineWidth: 2)
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

private struct WeekRow: View {
    static let nameWidth: CGFloat = 76

    @EnvironmentObject private var store: Store
    let person: Person
    let isStacked: Bool
    /// Days with a working time warning.
    let warned: Set<Int>
    @Binding var editing: ShiftEdit?


    var body: some View {
        Group {
            if isStacked {
                VStack(alignment: .leading, spacing: 4) { name; cells }
            } else {
                HStack(spacing: 6) { name.frame(width: Self.nameWidth, alignment: .leading); cells }
            }
        }
    }

    private var name: some View {
        Text(person.name).fontWeight(.semibold).lineLimit(1).minimumScaleFactor(0.7)
    }

    private var cells: some View {
        HStack(spacing: 6) {
            ForEach(store.openDays, id: \.self) { cell($0) }
        }
    }

    private func edit(_ day: Int) {
        let usual = Shift(kind: store.data.settings.shifts.first?.id ?? "")
        editing = ShiftEdit(person: person, day: day, shift: store.rota.shift(person.id, day) ?? usual)
    }

    private func tap(_ day: Int) {
        // Opening special hours, rather than replacing them, keeps a stray tap from losing them.
        if store.rota.shift(person.id, day)?.custom != nil { edit(day) } else { store.tap(person, day) }
    }

    private func cell(_ day: Int) -> some View {
        let shift = store.rota.shift(person.id, day), absence = store.rota.absence(person.id, day)
        return ShiftLabel(shift: shift, absence: absence, settings: store.data.settings)
            .overlay(alignment: .topTrailing) {
                if warned.contains(day) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption2)
                        .foregroundStyle(Palette.warning)
                        .padding(2)
                        .background(Color(.systemBackground), in: Circle())
                        .offset(x: 4, y: -4)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { tap(day) }
            .contextMenu { choices(day) }
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel("\(person.name), \(Week.names[day])")
            .accessibilityValue(spoken(shift, absence))
            .accessibilityAction { tap(day) }
            .accessibilityAction(named: Text(tr("Other hours…"))) { edit(day) }
    }

    private func spoken(_ shift: Shift?, _ absence: Absence?) -> String {
        let settings = store.data.settings
        if let shift { return "\(settings.type(shift.kind)?.title ?? ""), \(settings.hours(shift).text)" }
        return absence?.title ?? tr("Off")
    }

    /// A menu line with a tick beside what the day has now.
    private func choice(_ title: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Toggle(title, isOn: Binding { isOn } set: { _ in action() })
    }

    @ViewBuilder private func choices(_ day: Int) -> some View {
        Button(tr("Other hours…"), systemImage: "clock") { edit(day) }
        let shift = store.rota.shift(person.id, day), absence = store.rota.absence(person.id, day)
        ForEach(store.data.settings.shifts) { type in
            choice("\(type.title) \(type.span.text)", isOn: shift == Shift(kind: type.id)) {
                store.setShift(Shift(kind: type.id), person, day)
            }
        }
        choice(tr("Off"), isOn: shift == nil && absence == nil) { store.paint(.off, person, day) }
        ForEach(Absence.allCases, id: \.self) { item in
            choice(item.title, isOn: absence == item) { store.paint(.absence(item), person, day) }
        }
    }
}

private struct RunBar: View {
    @EnvironmentObject private var store: Store
    @State private var asksAboutPast = false

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                Button {
                    if store.isOver, store.plan != nil { asksAboutPast = true } else { run(from: store.mainReplanDay ?? 0) }
                } label: {
                    HStack(spacing: 10) {
                        if store.isPlanning { ProgressView().tint(.white) }
                        Text(title)
                    }
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 36)
                }
                .buttonStyle(.borderedProminent)
                if !store.replanDays.isEmpty {
                    Menu {
                        ForEach(store.replanDays, id: \.self) { day in
                            Button(tr(store.isToday(day) ? "Replan from today" : "Replan from tomorrow")) { run(from: day) }
                        }
                        Button(tr("Replan the whole week")) { run(from: 0) }
                    } label: {
                        Image(systemName: "chevron.up").frame(minWidth: 24, minHeight: 36)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel(tr("More ways to replan"))
                }
            }
            .disabled(!store.canRun || store.isPlanning)
            Text(status).font(.footnote).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(.bar)
        .confirmationDialog(tr("Replan a week that is over?"), isPresented: $asksAboutPast, titleVisibility: .visible) {
            Button(tr("Replan the whole week")) { run(from: 0) }
        } message: {
            Text(tr("The record of who did what that week changes, and with it the fairness of later weeks."))
        }
    }

    private func run(from day: Int) { Task { await store.runPlan(from: day) } }

    private var title: String {
        if store.isPlanning { return tr("Planning…") }
        if store.plan == nil { return tr("Run the plan") }
        return tr(store.mainReplanDay == nil ? "Run again" : "Replan from today")
    }

    private var status: String {
        if store.plan == nil { return tr("Nothing is planned until you tap Run.") }
        if store.planIsOutOfDate { return tr("Something changed since the last run.") }
        return tr(store.mainReplanDay == nil ? "This week is planned." : "Planned. Earlier days stay.")
    }
}

private struct ShiftLabel: View {
    let shift: Shift?
    let absence: Absence?
    let settings: Settings

    private var colors: (fill: Color, text: Color)? {
        if absence != nil { return (Color(.secondarySystemBackground), .secondary) }
        guard let shift else { return nil }
        guard let index = settings.shifts.firstIndex(where: { $0.id == shift.kind }) else {
            // The shift was removed, but this earlier day still shows its hours.
            return (Color(.secondarySystemBackground), .primary)
        }
        return Palette.shift(index)
    }

    var body: some View {
        content
            .minimumScaleFactor(0.6)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 2)
            .frame(maxWidth: .infinity, minHeight: 46)
            .foregroundStyle(colors?.text ?? Color.secondary)
            .background {
                let shape = RoundedRectangle(cornerRadius: 10)
                if let colors {
                    shape.fill(colors.fill)
                } else {
                    shape.strokeBorder(.tertiary, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                }
            }
    }

    @ViewBuilder private var content: some View {
        if let absence {
            Image(systemName: Palette.symbol(absence))
        } else if let shift {
            // Every shift shows its hours; the colour says which shift it is.
            let hours = settings.hours(shift)
            Text("\(clock(hours.start))\n\(clock(hours.end))").font(.caption.weight(.semibold)).monospacedDigit().lineLimit(2)
        } else {
            Text("–")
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
    @State private var span = TimeSpan(start: 8 * 60, end: 16 * 60)

    /// Choosing another shift brings its hours along.
    private var chosenKind: Binding<ShiftID> {
        Binding { kind } set: { new in
            kind = new
            if let type = store.data.settings.type(new) { span = type.span }
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker(tr("Shift"), selection: chosenKind) {
                        ForEach(store.data.settings.shifts) { Text($0.title).tag($0.id) }
                    }
                    SpanRows(span: $span)
                } footer: {
                    Text(tr("The shift decides which tasks they can get."))
                }
                Section {
                    Button(tr("Make this day free"), role: .destructive) { finish(nil) }
                }
            }
            .navigationTitle("\(edit.person.name), \(Week.names[edit.day])")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("Cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("Save")) {
                        // The usual hours are not special, so the day keeps following the shift.
                        let isUsual = store.data.settings.type(kind)?.span == span
                        finish(Shift(kind: kind, custom: isUsual ? nil : span))
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .onAppear {
            let shifts = store.data.settings.shifts
            kind = shifts.contains { $0.id == edit.shift.kind } ? edit.shift.kind : shifts.first?.id ?? ""
            let hours = store.data.settings.hours(edit.shift)
            if hours.minutes > 0 { span = hours }
        }
    }

    private func finish(_ shift: Shift?) {
        store.setShift(shift, edit.person, edit.day)
        dismiss()
    }
}
