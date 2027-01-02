import SwiftUI

struct FairnessView: View {
    @EnvironmentObject private var store: Store
    @State private var includesHistory = false

    private var totals: [UUID: Totals] {
        Totals.by(person: (store.plan?.days ?? []) + (includesHistory ? store.history : []))
    }

    var body: some View {
        let totals = totals
        let people = store.data.people.filter { totals[$0.id] != nil }
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Picker(tr("Period"), selection: $includesHistory) {
                        Text(tr("This week")).tag(false)
                        Text(tr("With the {} weeks before", "\(Store.historyWeeks)")).tag(true)
                    }
                    .pickerStyle(.segmented)
                    if people.isEmpty {
                        ContentUnavailableView(tr("No plan yet"), systemImage: "scalemass",
                                               description: Text(tr("Run a week’s plan to see how evenly it is shared.")))
                            .padding(.vertical, 40)
                    } else {
                        Text(summary(people.compactMap { totals[$0.id] })).foregroundStyle(.secondary)
                        overview(people, totals)
                        ForEach(officeGaps(people) + turns(people), id: \.self) { Text($0).font(.footnote).foregroundStyle(.secondary) }
                        Text(tr("Who does which task")).font(.title3.weight(.semibold)).padding(.top, 8)
                        taskTable(people, totals)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 20)
            }
            .navigationTitle(tr("Fairness"))
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    /// People whose set back office time could not be met this week, or was exceeded.
    private func officeGaps(_ people: [Person]) -> [String] {
        guard let plan = store.plan else { return [] }
        let week = Totals.by(person: plan.days)
        return people.compactMap { person in
            guard let target = plan.backOfficeTarget(person.id), let total = week[person.id],
                  total.backOfficeMinutes != target else { return nil }
            return tr("{} has {} of back office this week instead of {}.", person.name,
                      hoursText(total.backOfficeMinutes), hoursText(target))
        }
    }

    /// Who has no back office this week because it isn't their turn.
    private func turns(_ people: [Person]) -> [String] {
        let names = people.filter { store.plan?.withoutOffice?.contains($0.id) == true }.map(\.name)
        return names.isEmpty ? [] : [tr("Not their turn for back office this week: {}", names.joined(separator: ", "))]
    }

    private func summary(_ totals: [Totals]) -> String {
        let customers = totals.map(\.customerMinutes)
        let low = customers.min() ?? 0, high = customers.max() ?? 0
        let time = low == high ? tr("Everyone has {} with customers.", hoursText(low))
            : tr("Everyone has {} to {} with customers. People who work fewer hours get less.", hoursText(low), hoursText(high))
        let most = totals.flatMap(\.tasks.values).max() ?? 0
        return most == 1 ? time + " " + tr("Nobody repeats a task.") : time
    }

    private func overview(_ people: [Person], _ totals: [UUID: Totals]) -> some View {
        let most = max(1, totals.values.map(\.customerMinutes).max() ?? 1)
        return Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 10) {
            GridRow(alignment: .bottom) {
                Text(tr("Name"))
                Text(tr("Customers"))
                Text(tr("Back\noffice")).gridColumnAlignment(.trailing).multilineTextAlignment(.trailing)
                Text(tr("Middle\nbreaks")).gridColumnAlignment(.trailing).multilineTextAlignment(.trailing)
                Text(tr("Tasks")).gridColumnAlignment(.trailing)
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            ForEach(people) { person in
                let total = totals[person.id] ?? Totals()
                GridRow {
                    Text(person.name).fontWeight(.semibold).lineLimit(1)
                    CustomerBar(share: Double(total.customerMinutes) / Double(most), text: hoursText(total.customerMinutes))
                    Text(hoursText(total.backOfficeMinutes)).monospacedDigit().fixedSize()
                    Text(tr("{} of {}", "\(total.breaks[.middle] ?? 0)", "\(total.breakCount)")).monospacedDigit()
                    Text("\(total.taskCount)").monospacedDigit().fontWeight(.semibold)
                }
                Divider()
            }
        }
    }

    private func taskTable(_ people: [Person], _ totals: [UUID: Totals]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Grid(horizontalSpacing: 14, verticalSpacing: 10) {
                GridRow {
                    Text(tr("Task")).gridColumnAlignment(.leading)
                    ForEach(people) { Text($0.name) }
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                ForEach(store.data.settings.tasks) { task in
                    GridRow {
                        Text(task.title).fontWeight(.semibold)
                        ForEach(people) { person in
                            let count = totals[person.id]?.tasks[task.id] ?? 0
                            Text("\(count)")
                                .monospacedDigit()
                                .fontWeight(count > 0 ? .bold : .regular)
                                .foregroundStyle(count > 0 ? Color.white : Color.secondary)
                                .frame(minWidth: 28, minHeight: 28)
                                .background(count > 0 ? Palette.blue : Color.clear, in: Capsule())
                        }
                    }
                }
            }
        }
    }
}

private struct CustomerBar: View {
    let share: Double
    let text: String

    var body: some View {
        GeometryReader { space in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 6).fill(Color(.secondarySystemBackground))
                let width = space.size.width * share
                // Short bars have no room for the text, so it goes behind them.
                let fits = width >= 60
                RoundedRectangle(cornerRadius: 6).fill(Palette.blue).frame(width: width)
                Text(text)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(fits ? Color.white : Color.primary)
                    .padding(.leading, fits ? 8 : width + 6)
            }
        }
        .frame(height: 24)
    }
}
