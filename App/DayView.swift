import SwiftUI

struct DayView: View {
    @EnvironmentObject private var store: Store
    @State private var selected: UUID?
    @State private var exports = false

    private var dayPlan: DayPlan? { store.plan?.days.first { $0.day == store.day } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    dayPicker
                    if store.planIsOutOfDate {
                        notice("The week or set-up changed since this plan. Run it again from Week.", "clock.arrow.circlepath")
                    }
                    if let dayPlan {
                        ForEach(dayPlan.problems, id: \.self) { notice($0, "exclamationmark.triangle.fill") }
                        timeline(dayPlan)
                    } else {
                        ContentUnavailableView(store.plan == nil ? "No plan yet" : "Nobody works this day",
                                               systemImage: "calendar",
                                               description: Text("Set the week’s shifts, then tap Run the plan."))
                            .padding(.vertical, 40)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 20)
            }
            .navigationTitle(Week.format(Week.date(store.day, store.monday), "EEEE d MMMM"))
            .toolbar {
                Button("Export", systemImage: "square.and.arrow.up") { exports = true }
                    .disabled(store.plan?.days.isEmpty ?? true)
            }
            .sheet(isPresented: $exports) { ExportView() }
        }
    }

    private var dayPicker: some View {
        HStack(spacing: 6) {
            ForEach(store.openDays, id: \.self) { day in
                let isOn = day == store.day
                Button { store.day = day } label: {
                    VStack(spacing: 0) {
                        Text(Week.shortNames[day]).font(.footnote)
                        Text("\(Week.number(day, store.monday))").fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .foregroundStyle(isOn ? Color(.systemBackground) : .primary)
                    .background(isOn ? Color.primary : Color(.secondarySystemBackground),
                                in: RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Week.names[day])
                .accessibilityAddTraits(isOn ? .isSelected : [])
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

    private func timeline(_ plan: DayPlan) -> some View {
        let first = (plan.people.map(\.hours.start).min() ?? 0) / 60
        let last = ((plan.people.map(\.hours.end).max() ?? 60) + 59) / 60
        let range = first * 60 ..< max(first + 1, last) * 60
        return VStack(alignment: .leading, spacing: 8) {
            legend
            HourScale(range: range)
            ForEach(plan.people) { person in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(person.name).fontWeight(.semibold)
                        Spacer()
                        Text(person.hours.text).font(.footnote).foregroundStyle(.secondary)
                    }
                    PersonBar(person: person, range: range).frame(height: 28)
                    if selected == person.id { details(person) }
                }
                .contentShape(Rectangle())
                .onTapGesture { withAnimation { selected = selected == person.id ? nil : person.id } }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(person.name), \(person.hours.text)")
                .accessibilityValue(person.blocks.map { "\($0.title) \($0.span.text)" }.joined(separator: ", "))
                Divider()
            }
            Text("Tap a person to see their times.").font(.footnote).foregroundStyle(.secondary)
        }
    }

    private var legend: some View {
        HStack(spacing: 14) {
            ForEach(Activity.allCases, id: \.self) { activity in
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 3).fill(Palette.fill(activity)).frame(width: 12, height: 12)
                    Text(activity.title).lineLimit(1).minimumScaleFactor(0.7)
                }
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
    }

    private func details(_ person: PersonDay) -> some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 4) {
            ForEach(person.blocks, id: \.self) { block in
                GridRow {
                    Text(block.span.text).monospacedDigit().foregroundStyle(.secondary)
                    Text(block.activity == .breakTime ? "Break, \(breakText(person))" : block.title)
                }
            }
        }
        .font(.subheadline)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
    }

    private func breakText(_ person: PersonDay) -> String {
        guard let offset = person.breakOffset, let position = person.breakPosition else { return "" }
        switch position {
        case .middle: return "in the middle"
        case .early: return "\(-offset) min before the middle"
        case .late: return "\(offset) min after the middle"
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

private struct PersonBar: View {
    let person: PersonDay
    let range: Range<Int>

    var body: some View {
        GeometryReader { space in
            let minute = space.size.width / CGFloat(range.count)
            ForEach(person.blocks, id: \.self) { block in
                RoundedRectangle(cornerRadius: 5)
                    .fill(Palette.fill(block.activity))
                    .frame(width: max(2, CGFloat(block.span.minutes) * minute - 2))
                    .offset(x: CGFloat(block.span.start - range.lowerBound) * minute)
            }
        }
    }
}
