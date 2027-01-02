import Foundation

// Back office that is only due in some weeks of a month. A week belongs to the month its Monday
// is in.

/// The Mondays of the month that `monday` belongs to, in order.
func mondays(ofMonthWith monday: Date, calendar: Calendar) -> [Date] {
    let month = calendar.component(.month, from: monday)
    return (-4...4).compactMap { calendar.date(byAdding: .day, value: 7 * $0, to: monday) }
        .filter { calendar.component(.month, from: $0) == month }
}

extension Settings {
    /// In how many weeks of a month someone gets their back office time. Nil means every week.
    func officeWeeks(_ person: UUID) -> Int? {
        let count = backOfficeWeeksByPerson[person] ?? backOfficeWeeks
        return count.flatMap { $0 < Settings.everyWeek ? $0 : nil }
    }

    /// A month has at most five weeks, so five stands for every one.
    static let everyWeek = 5
    /// The amount is then what someone gets on each day they work, not in a week.
    static let everyDay = 6

    func isDailyOffice(_ person: UUID) -> Bool {
        backOfficeWeek(person) != nil && (backOfficeWeeksByPerson[person] ?? backOfficeWeeks) == Settings.everyDay
    }

    /// The people who get no back office in a week, because it isn't their turn.
    ///
    /// `earlier` and `later` are the plans of the other weeks of the same month. The week is
    /// number `index` of `count`, starting at 0. People take their turns in different weeks, and
    /// a turn missed through holiday or sickness comes round again in the next week.
    func withoutOffice(_ people: [Person], index: Int, count: Int, earlier: [WeekPlan], later: [WeekPlan]) -> Set<UUID> {
        func weeksWithOffice(_ plans: [WeekPlan], _ person: UUID) -> Int {
            plans.filter { plan in
                plan.days.contains { day in day.people.contains { $0.personID == person && $0.minutes(.backOffice) > 0 } }
            }.count
        }
        return Set(people.enumerated().compactMap { place, person -> UUID? in
            guard backOfficeWeek(person.id) != nil, let wanted = officeWeeks(person.id), wanted < count else { return nil }
            let had = weeksWithOffice(earlier, person.id)
            let dueByNow = ((index + 1) * wanted + place % count) / count
            let isDue = had < dueByNow && had + weeksWithOffice(later, person.id) < wanted
            return isDue ? nil : person.id
        })
    }
}
