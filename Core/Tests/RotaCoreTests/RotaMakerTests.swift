import XCTest
@testable import RotaCore

/// Making a month's rota.
final class RotaMakerTests: XCTestCase {
    var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    override func setUp() { Language.current = .english }

    var settings: Settings {
        var settings = Settings()
        settings.openDays = [0, 1, 2, 3, 4, 5]
        settings.breakMinutes = 60
        settings.shifts = [ShiftType(id: "early", span: TimeSpan(start: 8 * 60, end: 17 * 60)),
                           ShiftType(id: "late", span: TimeSpan(start: 11 * 60, end: 20 * 60))]
        for day in 0..<6 { settings.staffing[day] = Staffing(people: day == 5 ? 5 : 4, openers: 2, closers: 2) }
        return settings
    }

    var team: [Person] {
        ["Amira", "Ben", "Carla", "Dev", "Elif", "Finn", "Gül", "Hana"].enumerated().map { i, name in
            var person = Person(name: name)
            var work = WorkDetails()
            if i >= 5 { (work.contract, work.minutes, work.daysPerWeek) = (.partTime, 20 * 60, 4) }
            if i == 7 { (work.contract, work.minutes) = (.temp, 40 * 60) }
            work.hasKeys = i < 4
            person.work = work
            return person
        }
    }

    func testDates() {
        XCTAssertEqual(rotaMondays("2027-02", calendar).map { dayKey($0, calendar) },
                       ["2027-02-01", "2027-02-08", "2027-02-15", "2027-02-22"])
        XCTAssertEqual(rotaMondays("2027-03", calendar).count, 5)
        XCTAssertEqual(publicHolidays(2027, calendar),
                       ["2027-01-01", "2027-03-08", "2027-03-26", "2027-03-29", "2027-05-01", "2027-05-06",
                        "2027-05-17", "2027-10-03", "2027-12-25", "2027-12-26"])
    }

    func testAMonthKeepsTheRules() throws {
        var people = team
        people[0].work!.timeOff = [TimeOff(from: "2027-02-08", to: "2027-02-13", kind: .holiday)]
        people[1].work!.timeOff = [TimeOff(from: "2027-02-03", to: "2027-02-03", kind: .cannot),
                                   TimeOff(from: "2027-02-17", to: "2027-02-17", kind: .wish)]
        people[5].work!.cannot = [0]
        people[6].work!.shifts = ["late"]
        let maker = RotaMaker(people: people, settings: settings, rotas: [:], calendar: calendar)
        let result = maker.make("2027-02", today: "2027-01-01")
        XCTAssertEqual(result.weeks.count, 4)
        let weeks = result.weeks.keys.sorted().map { result.weeks[$0]! }

        XCTAssertEqual((0..<6).filter { weeks[1].absence(people[0].id, $0) == .holiday }.count, 6)
        XCTAssertNil(weeks[0].shift(people[1].id, 2))
        XCTAssertNil(weeks[2].shift(people[1].id, 2), "the wish is granted")
        XCTAssertTrue(weeks.allSatisfy { $0.shift(people[5].id, 0) == nil })
        XCTAssertTrue(weeks.allSatisfy { week in (0..<6).allSatisfy { week.shift(people[6].id, $0)?.kind != "early" } })

        var late = 0
        for week in weeks {
            for day in 0..<6 {
                let spans = people.compactMap { person in week.shift(person.id, day).map { (person, settings.hours($0)) } }
                XCTAssertGreaterThanOrEqual(spans.count, day == 5 ? 5 : 4)
                for edge in [spans.filter { $0.1.start == 8 * 60 }, spans.filter { $0.1.end == 20 * 60 }] {
                    XCTAssertGreaterThanOrEqual(edge.count, 2)
                    XCTAssertTrue(edge.contains { $0.0.work!.hasKeys })
                }
            }
            for person in people {
                XCTAssertLessThanOrEqual((0..<6).filter { week.shift(person.id, $0) != nil }.count, person.work!.daysPerWeek)
            }
        }
        for person in people.prefix(5) {
            XCTAssertTrue(weeks.contains { $0.shift(person.id, 5) == nil }, "a Saturday off")
        }
        var run = [UUID: Int]()
        for week in weeks {
            for day in 0..<7 {
                for person in people {
                    run[person.id] = week.shift(person.id, day) == nil ? 0 : run[person.id, default: 0] + 1
                    XCTAssertLessThanOrEqual(run[person.id]!, 5)
                    if day > 0, let a = week.shift(person.id, day - 1), let b = week.shift(person.id, day),
                       settings.hours(a).end == 20 * 60, settings.hours(b).start == 8 * 60 { late += 1 }
                }
            }
        }
        XCTAssertLessThanOrEqual(late, 3, "early after late should be rare")
        for (hours, person) in zip(result.hours, people) {
            let allowed = person.work!.contract == .temp ? 4 * 60 : 8 * 60
            XCTAssertLessThanOrEqual(abs(hours.balance), allowed, "\(person.name) \(hours)")
        }
        XCTAssertFalse(result.problems.contains { $0.contains("people") || $0.contains("key") }, "\(result.problems)")
    }

    func testHoursCarryOverAndPastDaysStay() {
        var people = team
        people[0].work!.startBalance = 10 * 60
        var settings = settings
        let maker = RotaMaker(people: people, settings: settings, rotas: [:], calendar: calendar)
        let february = maker.make("2027-02", today: "2027-01-01")
        XCTAssertEqual(february.hours[0].carried, 10 * 60)
        settings.rotaMonths = ["2027-02"]
        let later = RotaMaker(people: people, settings: settings, rotas: february.weeks, calendar: calendar)
        XCTAssertEqual(later.check("2027-03").hours[0].carried, february.hours[0].balance)
        XCTAssertEqual(later.check("2027-02").hours, february.hours)
        XCTAssertEqual(later.check("2027-02").problems, february.problems)

        let again = later.make("2027-02", today: "2027-02-16", seed: 7, rounds: 50_000)
        XCTAssertEqual(again.weeks["2027-02-01"], february.weeks["2027-02-01"])
        for person in people {
            XCTAssertEqual(again.weeks["2027-02-15"]!.shift(person.id, 0), february.weeks["2027-02-15"]!.shift(person.id, 0))
        }
    }

    func testPublicHolidaysAreShut() {
        let maker = RotaMaker(people: team, settings: settings, rotas: [:], calendar: calendar)
        let result = maker.make("2027-03", today: "2027-01-01", rounds: 100_000)
        XCTAssertTrue(team.allSatisfy { result.weeks["2027-03-08"]!.shift($0.id, 0) == nil })
        XCTAssertGreaterThan(result.hours[0].credited, 0)
    }
}
