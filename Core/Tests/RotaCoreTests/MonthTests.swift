import XCTest
@testable import RotaCore

/// Back office a few times a month.
final class MonthTests: XCTestCase {
    let people = ["Amira", "Ben", "Carla", "Dev", "Elif", "Finn"].map { Person(name: $0) }

    override func setUp() { Language.current = .english }

    var rota: WeekRota {
        var rota = WeekRota()
        for (i, person) in people.enumerated() {
            for day in 0..<5 { rota.set(Shift(kind: i % 2 == 0 ? "early" : "late"), person.id, day) }
        }
        return rota
    }

    func testMondaysOfAMonth() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        func date(_ m: Int, _ d: Int) -> Date { calendar.date(from: DateComponents(year: 2027, month: m, day: d))! }
        XCTAssertEqual(mondays(ofMonthWith: date(1, 18), calendar: calendar), [4, 11, 18, 25].map { date(1, $0) })
        XCTAssertEqual(mondays(ofMonthWith: date(3, 1), calendar: calendar).count, 5)
    }

    func testEveryoneGetsTheirTimesInDifferentWeeks() {
        for (times, weeks) in [(1, 4), (2, 4), (3, 5), (4, 5)] {
            var settings = Settings()
            settings.backOfficeWeek = 60
            settings.backOfficeWeeks = times
            var plans: [WeekPlan] = []
            var turns = [Int](repeating: 0, count: weeks)
            for index in 0..<weeks {
                let skipped = settings.withoutOffice(people, index: index, count: weeks, earlier: plans, later: [])
                let plan = Planner.plan(settings: settings, people: people, rota: rota, seed: 1, rounds: 20_000,
                                        withoutOffice: skipped)
                let totals = Totals.by(person: plan.days)
                for person in people {
                    let minutes = totals[person.id]!.backOfficeMinutes
                    XCTAssertEqual(minutes, skipped.contains(person.id) ? 0 : 60, "\(times) of \(weeks), week \(index)")
                    XCTAssertEqual(plan.backOfficeTarget(person.id), minutes)
                }
                turns[index] = people.count - skipped.count
                plans.append(plan)
            }
            XCTAssertEqual(turns.reduce(0, +), times * people.count)
            XCTAssertLessThan(turns.max()!, people.count + (times > 2 ? 1 : 0), "not all in the same week")
        }
    }

    func testAMissedTurnComesRoundAndOwnNumbersCount() {
        var settings = Settings()
        settings.backOfficeWeek = 60
        settings.backOfficeWeeks = 1
        settings.backOfficeWeeksByPerson[people[0].id] = Settings.everyWeek
        XCTAssertNil(settings.officeWeeks(people[0].id))
        // Nothing was had in the first three weeks, so everyone is due in the last.
        XCTAssertTrue(settings.withoutOffice(people, index: 3, count: 4, earlier: [], later: []).isEmpty)
        // Once had, not again that month, also when the later week was planned first.
        let full = Planner.plan(settings: settings, people: people, rota: rota, seed: 1, rounds: 2_000)
        let skipped = settings.withoutOffice(people, index: 3, count: 4, earlier: [full], later: [])
        XCTAssertEqual(skipped, Set(people.dropFirst().map(\.id)))
        XCTAssertEqual(settings.withoutOffice(people, index: 3, count: 4, earlier: [], later: [full]), skipped)
    }

    func testBlockedDaysGetNoBackOffice() {
        for amount in [nil, 120] {
            var settings = Settings()
            settings.backOfficeWeek = amount
            settings.officeBlockedDays = [0, 4]
            settings.backOfficeTimes = [StaffedTime(span: TimeSpan(start: 12 * 60, end: 13 * 60), people: 1)]
            let plan = Planner.plan(settings: settings, people: people, rota: rota, seed: 1)
            for day in plan.days {
                let minutes = day.people.reduce(0) { $0 + $1.minutes(.backOffice) }
                if settings.officeBlockedDays.contains(day.day) {
                    XCTAssertEqual(minutes, 0, "day \(day.day)")
                } else {
                    XCTAssertGreaterThan(minutes, 0, "day \(day.day)")
                }
                XCTAssertEqual(day.findProblems(settings), day.problems)
                if settings.officeBlockedDays.contains(day.day) {
                    XCTAssertEqual(day.problems, [], "day \(day.day)")
                }
            }
            if let amount {
                let totals = Totals.by(person: plan.days)
                XCTAssertEqual(people.map { totals[$0.id]!.backOfficeMinutes }, people.map { _ in amount })
            }
        }
    }

    func testAnAmountForEveryDay() {
        var settings = Settings()
        settings.backOfficeWeek = 60
        settings.officeBlockedDays = [2]
        settings.backOfficeWeeksByPerson[people[0].id] = Settings.everyDay
        for common in [nil, Settings.everyDay] {
            settings.backOfficeWeeks = common
            XCTAssertNil(settings.officeWeeks(people[0].id))
            let plan = Planner.plan(settings: settings, people: people, rota: rota, seed: 1)
            let daily = common == nil ? [people[0]] : people
            for person in daily {
                XCTAssertEqual(plan.backOfficeTarget(person.id), 4 * 60)
                for day in plan.days {
                    let minutes = day.people.first { $0.personID == person.id }!.minutes(.backOffice)
                    XCTAssertEqual(minutes, day.day == 2 ? 0 : 60, "\(person.name), day \(day.day)")
                }
            }
        }
    }
}
