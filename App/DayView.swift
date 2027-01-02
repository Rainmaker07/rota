import SwiftUI

struct DayView: View {
    @EnvironmentObject private var store: Store
    @State private var exports = false

    private var dayPlan: DayPlan? { store.plan?.days.first { $0.day == store.day } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    DayPicker()
                    if store.planIsOutOfDate {
                        notice(tr("The week or set-up changed since this plan. Run it again from Week."), "clock.arrow.circlepath")
                    }
                    if let dayPlan {
                        ForEach(dayPlan.problems, id: \.self) { notice($0.text, "exclamationmark.triangle.fill") }
                        if dayPlan.event == true {
                            Label(tr("EVT day"), systemImage: "checkmark.square.fill").font(.subheadline.weight(.semibold))
                        }
                        if store.isToday(store.day) {
                            // Redraws every minute, so that the "now" line moves along.
                            TimelineView(.everyMinute) { context in
                                let now = Week.minute(of: context.date)
                                VStack(alignment: .leading, spacing: 14) {
                                    NowCard(plan: dayPlan, now: now)
                                    Timeline(plan: dayPlan, now: now)
                                }
                            }
                        } else {
                            Timeline(plan: dayPlan, now: nil)
                        }
                    } else {
                        ContentUnavailableView(tr(store.plan == nil ? "No plan yet" : "Nobody works this day"),
                                               systemImage: "calendar",
                                               description: Text(tr("Set the week’s shifts, then tap Run the plan.")))
                            .padding(.vertical, 40)
                    }
                    absences
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 20)
            }
            .navigationTitle(Week.shortDay(Week.date(store.day, store.monday)))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Menu {
                        UndoButton()
                        if dayPlan?.hasLocks == true {
                            Button(tr("Unlock this day"), systemImage: "lock.open") { store.editDay { $0.removeLocks() } }
                        }
                    } label: {
                        Label(tr("More"), systemImage: "ellipsis.circle")
                    }
                    Button(tr("Export"), systemImage: "square.and.arrow.up") { exports = true }
                        .disabled(store.plan?.days.isEmpty ?? true)
                }
            }
            .sheet(isPresented: $exports) { ExportView() }
        }
    }

    @ViewBuilder private var absences: some View {
        let away = store.data.people.filter { store.rota.absence($0.id, store.day) != nil }
        ForEach(away) { person in
            if let absence = store.rota.absence(person.id, store.day) {
                Label("\(person.name): \(absence.title)", systemImage: Palette.symbol(absence))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func notice(_ text: String, _ symbol: String) -> some View {
        Label(text, systemImage: symbol)
            .font(.subheadline)
            .foregroundStyle(Palette.ink)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Palette.pause, in: RoundedRectangle(cornerRadius: 12))
    }
}

private struct DayPicker: View {
    @EnvironmentObject private var store: Store

    var body: some View {
        HStack(spacing: 6) {
            ForEach(store.openDays, id: \.self) { day in
                let isOn = day == store.day
                Button { store.day = day } label: {
                    VStack(spacing: 0) {
                        Text(Week.shortNames[day]).font(.footnote)
                        Text("\(Week.number(day, store.monday))").fontWeight(.semibold)
                    }
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .foregroundStyle(isOn ? Color(.systemBackground) : store.isToday(day) ? Palette.blue : Color.primary)
                    .background(isOn ? Color.primary : Color(.secondarySystemBackground),
                                in: RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Week.names[day])
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
    }
}

/// Who does what at this moment.
private struct NowCard: View {
    let plan: DayPlan
    let now: Int

    private func names(_ activity: Activity) -> [String] {
        plan.people.compactMap { person in
            let block = person.blocks.first { $0.span.start <= now && now < $0.span.end }
            guard let block, block.activity == activity else { return nil }
            return activity == .task ? "\(person.name) (\(block.title))" : person.name
        }
    }

    var body: some View {
        let groups = Activity.allCases.map { (activity: $0, names: names($0)) }.filter { !$0.names.isEmpty }
        if !groups.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(tr("Right now, {}", clock(now))).font(.headline)
                ForEach(groups, id: \.activity) { group in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: Palette.symbol(group.activity)).frame(width: 24)
                        Text(group.activity.title).foregroundStyle(.secondary)
                        Spacer(minLength: 8)
                        Text(group.names.joined(separator: ", ")).fontWeight(.semibold).multilineTextAlignment(.trailing)
                    }
                    .font(.subheadline)
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(14)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
        }
    }
}

private struct Timeline: View {
    @EnvironmentObject private var store: Store
    let plan: DayPlan
    let now: Int?
    @State private var selected: UUID?

    private var range: Range<Int> {
        let first = (plan.people.map(\.hours.start).min() ?? 0) / 60
        let last = ((plan.people.map(\.hours.end).max() ?? 60) + 59) / 60
        return first * 60 ..< max(first + 1, last) * 60
    }

    var body: some View {
        let range = range
        let troubles = plan.problems.flatMap(\.spans)
        // Floor by floor, in the order they are set up.
        let floors = store.data.settings.activeFloors.map(\.id)
        let place: (PersonDay) -> Int = { person in floors.firstIndex { $0 == person.floor?.id } ?? floors.count }
        let people = plan.people.enumerated().sorted {
            (place($0.element), $0.offset) < (place($1.element), $1.offset)
        }.map(\.element)
        VStack(alignment: .leading, spacing: 8) {
            legend
            HourScale(range: range)
            if !troubles.isEmpty { TroubleBar(spans: troubles, range: range).frame(height: 8) }
            ForEach(people) { person in
                VStack(alignment: .leading, spacing: 4) {
                    row(person, range)
                    if selected == person.id { PersonDetails(person: person, plan: plan) }
                }
                Divider()
            }
            Text(tr("Tap a person to see and change their times.")).font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func row(_ person: PersonDay, _ range: Range<Int>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(person.name).fontWeight(.semibold)
                Spacer()
                Text(person.hours.text).font(.footnote).foregroundStyle(.secondary)
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(selected == person.id ? 180 : 0))
            }
            PersonBar(person: person, range: range, now: now).frame(height: 34)
            if let floor = person.floor, !store.data.settings.activeFloors.isEmpty {
                Label(([floor.name] + person.moveTexts).joined(separator: ", "), systemImage: "stairs")
                    .font(.footnote.weight(.semibold))
            }
            if let names = person.areaNames { Label(names, systemImage: "mappin.and.ellipse").font(.footnote.weight(.semibold)) }
            if let tidy = person.tidyTexts.first { Label(tidy, systemImage: "sparkles").font(.footnote) }
            // Blocks are often too narrow for a name, and some tasks have no block at all.
            if !person.taskTexts.isEmpty {
                Label(person.taskTexts.joined(separator: ", "), systemImage: "checklist").font(.footnote)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { withAnimation { selected = selected == person.id ? nil : person.id } }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("\(person.name), \(person.hours.text)")
        .accessibilityValue(([person.areaNames].compactMap { $0 } + person.blocks.map { "\($0.title) \($0.span.text)" }
            + person.duties.map(\.text) + person.tidyTexts)
            .joined(separator: ", "))
    }

    private var legend: some View {
        let used = Activity.allCases.filter { activity in plan.people.contains { !$0.spans(activity).isEmpty } }
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), alignment: .leading)], alignment: .leading, spacing: 6) {
            ForEach(used, id: \.self) { activity in
                HStack(spacing: 6) {
                    Image(systemName: Palette.symbol(activity))
                        .font(.system(size: 10))
                        .foregroundStyle(Palette.text(activity))
                        .frame(width: 20, height: 20)
                        .background(Palette.fill(activity), in: RoundedRectangle(cornerRadius: 5))
                    Text(activity.title).lineLimit(1).minimumScaleFactor(0.7)
                }
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
    }
}

/// One person's blocks. Each can be locked, moved or given to someone else.
private struct PersonDetails: View {
    @EnvironmentObject private var store: Store
    let person: PersonDay
    let plan: DayPlan

    private var settings: Settings { store.data.settings }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !settings.activeFloors.isEmpty, person.officeDay != true {
                Menu { floorChoices } label: {
                    line(tr("Floor"), person.floor?.name ?? tr("None"), isLocked: person.floorByHand == true, isMenu: true)
                }
                .buttonStyle(.plain)
                ForEach(person.moves, id: \.self) { move in
                    line(move.span.text, tr("On {}", move.floor.name), isLocked: move.byHand == true, isMenu: false)
                }
            }
            if !settings.areas.isEmpty, person.officeDay != true {
                Menu { areaChoices } label: {
                    line(tr("Areas"), person.areaNames ?? tr("None"), isLocked: person.areaByHand == true, isMenu: true)
                }
                .buttonStyle(.plain)
                Menu { tidyChoices } label: {
                    line(tr("Closing"), person.tidyTexts.first ?? tr("Nothing to tidy"), isLocked: person.tidyByHand == true,
                         isMenu: true)
                }
                .buttonStyle(.plain)
            }
            ForEach(person.blocks, id: \.self) { block in
                if block.activity == .flexible, settings.activeFloors.isEmpty {
                    line(block.span.text, block.title, isLocked: false, isMenu: false)
                } else {
                    Menu { actions(block) } label: {
                        line(block.span.text, title(block), isLocked: block.isLocked, isMenu: true)
                    }
                    .buttonStyle(.plain)
                }
            }
            ForEach(person.duties, id: \.self) { duty in
                Menu { actions(duty) } label: {
                    line(duty.start.map(clock) ?? tr("No time"), taskName(duty.title), isLocked: duty.isLocked, isMenu: true)
                }
                .buttonStyle(.plain)
            }
        }
        .font(.subheadline)
        .padding(.horizontal, 12)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
    }

    @ViewBuilder private var floorChoices: some View {
        ForEach(settings.activeFloors) { floor in
            Toggle(floor.name, isOn: Binding { person.floor?.id == floor.id } set: { _ in
                store.editDay { $0.setFloor(floor, of: person.personID, areas: settings.areas) }
            })
        }
    }

    @ViewBuilder private var areaChoices: some View {
        ForEach(settings.areas) { area in
            Toggle(area.name, isOn: Binding { person.areas.contains { $0.id == area.id } } set: { _ in
                store.editDay { $0.toggleArea(area, of: person.personID, areas: settings.areas) }
            })
        }
    }

    @ViewBuilder private var tidyChoices: some View {
        ForEach(settings.areas) { area in
            Toggle(area.name, isOn: Binding { person.tidy.contains { $0.id == area.id } } set: { _ in
                store.editDay { $0.toggleTidy(area, of: person.personID) }
            })
        }
    }

    private func line(_ time: String, _ title: String, isLocked: Bool, isMenu: Bool) -> some View {
        HStack(spacing: 10) {
            Text(time).monospacedDigit().foregroundStyle(.secondary)
            Text(title).multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            if isLocked { Image(systemName: "lock.fill").foregroundStyle(.secondary).accessibilityLabel(tr("Locked")) }
            if isMenu { Image(systemName: "ellipsis").foregroundStyle(Palette.blue).accessibilityHidden(true) }
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    @ViewBuilder private func actions(_ block: Block) -> some View {
        if block.activity == .customers || block.activity == .task {
            let others = plan.colleagues(for: block, of: person, settings: settings)
            Section(others.isEmpty ? tr("Nobody else is free then") : tr("Swap with")) {
                ForEach(others) { other in
                    Button(other.name) {
                        store.editDay { $0.hand(block, from: person.personID, to: other.personID, settings: settings) }
                    }
                }
            }
        }
        if block.activity == .breakTime {
            Menu(tr("Move to"), systemImage: "clock") {
                ForEach(person.otherBreakStarts(), id: \.self) { start in
                    Button(clock(start)) {
                        store.editDay { $0.moveBreak(of: person.personID, to: start, settings: settings) }
                    }
                }
            }
        }
        if !settings.activeFloors.isEmpty, block.activity != .breakTime, block.activity != .backOffice {
            Menu(tr("Work on another floor"), systemImage: "stairs") {
                ForEach(settings.activeFloors) { floor in
                    Button(tr("Move to {}", floor.name)) {
                        store.editDay { $0.move(person.personID, to: floor, during: block.span) }
                    }
                }
            }
        }
        lockButton(block.isLocked) { store.editDay { $0.setLock(!block.isLocked, on: block, of: person.personID) } }
    }

    @ViewBuilder private func actions(_ duty: Duty) -> some View {
        let others = plan.colleagues(for: duty, of: person, settings: settings)
        Section(others.isEmpty ? tr("Nobody else is free then") : tr("Give to")) {
            ForEach(others) { other in
                Button(other.name) { store.editDay { $0.hand(duty, from: person.personID, to: other.personID) } }
            }
        }
        lockButton(duty.isLocked) { store.editDay { $0.setLock(!duty.isLocked, on: duty, of: person.personID) } }
    }

    private func lockButton(_ isLocked: Bool, action: @escaping () -> Void) -> some View {
        Button(tr(isLocked ? "Unlock" : "Keep when planning again"), systemImage: isLocked ? "lock.open" : "lock",
               action: action)
    }

    private func title(_ block: Block) -> String {
        guard block.activity == .breakTime, let offset = person.breakOffset, let position = person.breakPosition
        else { return block.title }
        switch position {
        case .middle: return tr("Break, in the middle")
        case .early: return tr("Break, {} min before the middle", "\(-offset)")
        case .late: return tr("Break, {} min after the middle", "\(offset)")
        }
    }
}

private struct HourScale: View {
    let range: Range<Int>

    var body: some View {
        let hours = Array(stride(from: range.lowerBound / 60, through: range.upperBound / 60, by: 2))
        GeometryReader { space in
            ForEach(hours, id: \.self) { hour in
                let place = CGFloat(hour * 60 - range.lowerBound) / CGFloat(range.count)
                Text(String(format: "%02d", hour))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize()
                    .position(x: min(max(8, place * space.size.width), space.size.width - 8), y: 8)
            }
        }
        .frame(height: 16)
        .accessibilityHidden(true)
    }
}

/// Marks in red when the plan falls short. The notices above say why.
private struct TroubleBar: View {
    let spans: [TimeSpan]
    let range: Range<Int>

    var body: some View {
        GeometryReader { space in
            let minute = space.size.width / CGFloat(range.count)
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.flexible)
                ForEach(spans, id: \.self) { span in
                    Capsule()
                        .fill(Palette.warning)
                        .frame(width: max(4, CGFloat(span.minutes) * minute))
                        .offset(x: CGFloat(span.start - range.lowerBound) * minute)
                }
            }
        }
        .accessibilityHidden(true)
    }
}

private struct PersonBar: View {
    let person: PersonDay
    let range: Range<Int>
    let now: Int?

    var body: some View {
        GeometryReader { space in
            let minute = space.size.width / CGFloat(range.count)
            ForEach(person.blocks, id: \.self) { block in
                let width = max(2, CGFloat(block.span.minutes) * minute - 2)
                BlockView(block: block, width: width)
                    .offset(x: CGFloat(block.span.start - range.lowerBound) * minute)
            }
            if let now, range.contains(now) {
                Rectangle()
                    .fill(Palette.warning)
                    .frame(width: 2, height: space.size.height + 8)
                    .offset(x: CGFloat(now - range.lowerBound) * minute - 1, y: -4)
            }
        }
    }
}

/// A coloured block with its task's name, or a symbol where there is no room for words.
private struct BlockView: View {
    let block: Block
    let width: CGFloat

    var body: some View {
        RoundedRectangle(cornerRadius: 5)
            .fill(Palette.fill(block.activity))
            .overlay { label.foregroundStyle(Palette.text(block.activity)) }
            .overlay(alignment: .topTrailing) {
                if block.isLocked, width >= 12 {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 7))
                        .foregroundStyle(Palette.text(block.activity))
                        .padding(2)
                }
            }
            .frame(width: width)
    }

    @ViewBuilder private var label: some View {
        if block.activity == .task, width >= 40 {
            Text(block.title).font(.system(size: 10, weight: .semibold)).lineLimit(2).minimumScaleFactor(0.7).padding(.horizontal, 3)
        } else if block.activity != .flexible, width >= 9 {
            // Half an hour is about 12 points wide on a small iPhone.
            Image(systemName: Palette.symbol(block.activity)).font(.system(size: min(12, width * 0.6)))
        }
    }
}
