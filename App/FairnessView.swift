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
                    Picker("Period", selection: $includesHistory) {
                        Text("This week").tag(false)
                        Text("With the \(Store.historyWeeks) weeks before").tag(true)
                    }
                    .pickerStyle(.segmented)
                    if people.isEmpty {
                        ContentUnavailableView("No plan yet", systemImage: "scalemass",
                                               description: Text("Run a week’s plan to see how evenly it is shared."))
                            .padding(.vertical, 40)
                    } else {
                        Text(summary(people.compactMap { totals[$0.id] })).foregroundStyle(.secondary)
                        overview(people, totals)
                        Text("Who does which task").font(.title3.weight(.semibold)).padding(.top, 8)
                        taskTable(people, totals)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 20)
            }
            .navigationTitle("Fairness")
        }
    }

    private func hours(_ minutes: Int) -> String {
        (Double(minutes) / 60).formatted(.number.precision(.fractionLength(0...2))) + " h"
    }

    private func summary(_ totals: [Totals]) -> String {
        let customers = totals.map(\.customerMinutes)
        let low = customers.min() ?? 0, high = customers.max() ?? 0
        let time = low == high ? "Everyone has \(hours(low)) with customers."
            : "Everyone has \(hours(low)) to \(hours(high)) with customers. People who work fewer hours get less."
        let most = totals.flatMap(\.tasks.values).max() ?? 0
        return most == 1 ? time + " Nobody repeats a task." : time
    }

    private func overview(_ people: [Person], _ totals: [UUID: Totals]) -> some View {
        let most = max(1, totals.values.map(\.customerMinutes).max() ?? 1)
        return Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
            GridRow(alignment: .bottom) {
                Text("Name")
                Text("Customers")
                Text("Middle\nbreaks").gridColumnAlignment(.trailing).multilineTextAlignment(.trailing)
                Text("Tasks").gridColumnAlignment(.trailing)
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            ForEach(people) { person in
                let total = totals[person.id] ?? Totals()
                GridRow {
                    Text(person.name).fontWeight(.semibold).lineLimit(1)
                    CustomerBar(share: Double(total.customerMinutes) / Double(most), text: hours(total.customerMinutes))
                    Text("\(total.breaks[.middle] ?? 0) of \(total.breakCount)").monospacedDigit()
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
                    Text("Task").gridColumnAlignment(.leading)
                    ForEach(people) { Text($0.name) }
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                ForEach(store.data.settings.tasks) { task in
                    GridRow {
                        Text(task.name).fontWeight(.semibold)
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
                RoundedRectangle(cornerRadius: 6).fill(Palette.blue)
                    .frame(width: max(56, space.size.width * share))
                Text(text).font(.footnote.weight(.semibold)).foregroundStyle(.white).padding(.leading, 8)
            }
        }
        .frame(height: 24)
    }
}
