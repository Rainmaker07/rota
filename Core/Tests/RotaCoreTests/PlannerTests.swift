import XCTest
@testable import RotaCore

final class PlannerTests: XCTestCase {
    let people = ["Amira", "Ben", "Carla", "Dev", "Elif", "Finn", "Grace", "Hugo"].map { Person(name: $0) }

    func rota(_ rows: [String]) -> WeekRota {
        var rota = WeekRota()
        for (person, row) in zip(people, rows) {
            for (day, letter) in row.enumerated() where letter != "-" {
                rota.set(Shift(kind: letter == "E" ? .early : .late), person.id, day)
            }
        }
        return rota
    }

    let week = ["EELL-", "LE-EL", "E-ELL", "LLE-E", "-LLEE", "EL-LE", "-EELL", "LELE-"]

    /// Everyone's blocks must fill their shift exactly, and cover must match the settings.
    func check(_ plan: WeekPlan, file: StaticString = #filePath, line: UInt = #line) {
        for day in plan.days {
            for person in day.people {
                var time = person.hours.start
                for block in person.blocks {
                    XCTAssertEqual(block.span.start, time, file: file, line: line)
                    time = block.span.end
                }
                XCTAssertEqual(time, person.hours.end, file: file, line: line)
            }
            for need in plan.settings.customerTimes {
                for time in stride(from: need.span.start, to: need.span.end, by: slotMinutes) {
                    let serving = day.people.filter { $0.spans(.customers).contains { $0.start <= time && time < $0.end } }
                    XCTAssertEqual(serving.count, need.people, "day \(day.day) at \(clock(time))", file: file, line: line)
                }
            }
        }
    }

    func testNormalWeekIsFair() {
        for seed in UInt64(1)...3 {
            let plan = Planner.plan(settings: Settings(), people: people, rota: rota(week), seed: seed)
            check(plan)
            XCTAssertEqual(plan.days.flatMap(\.problems), [])
            let totals = Totals.by(person: plan.days)
            let customers = totals.values.map(\.customerMinutes)
            XCTAssertLessThanOrEqual(customers.max()! - customers.min()!, 30)
            let middles = totals.values.map { $0.breaks[.middle] ?? 0 }
            XCTAssertLessThanOrEqual(middles.max()! - middles.min()!, 1)
            XCTAssertEqual(middles.reduce(0, +), 10, "one middle break per shift per day, the most that fits")
            XCTAssertEqual(totals.values.flatMap(\.tasks.values).max(), 1, "nobody repeats a task")
            let counts = totals.values.map(\.taskCount)
            XCTAssertLessThanOrEqual(counts.max()! - counts.min()!, 1)
            let blocks = plan.days.flatMap(\.people).flatMap { $0.spans(.customers) }
            XCTAssertLessThanOrEqual(blocks.count, 32 * 5 / 2, "customer time comes in a few longer stretches")
            print("blocks", blocks.count, "quarter", blocks.filter { $0.start % 30 != 0 || $0.end % 30 != 0 }.count)
            XCTAssertEqual(plan.days.flatMap(\.people).map(\.tasks.count).max(), 1, "nobody gets two tasks in a day")
            print("customers", customers, "middles", middles, "tasks", counts)
        }
    }

    func testHistoryEvensOut() {
        var history: [DayPlan] = []
        for seed in UInt64(1)...4 {
            history += Planner.plan(settings: Settings(), people: people, rota: rota(week), history: history, seed: seed).days
        }
        let totals = Totals.by(person: history)
        let middles = totals.values.map { $0.breaks[.middle] ?? 0 }
        let customers = totals.values.map(\.customerMinutes)
        print("4 weeks: middles", middles, "customers", customers)
        XCTAssertLessThanOrEqual(middles.max()! - middles.min()!, 1)
        XCTAssertLessThanOrEqual(customers.max()! - customers.min()!, 30)
    }

    func testCustomHoursAndQuarterHours() {
        var settings = Settings()
        settings.breakMinutes = 45
        settings.tasks[0].minutes = 15
        var rota = rota(week)
        rota.set(Shift(kind: .early, custom: TimeSpan(start: 9 * 60 + 15, end: 13 * 60)), people[0].id, 0)
        let plan = Planner.plan(settings: settings, people: people, rota: rota, seed: 5, rounds: 20_000)
        check(plan)
        let short = plan.days[0].people.first { $0.personID == people[0].id }!
        XCTAssertNil(short.breakPosition, "a shift under four hours gets no break")
    }

    func testBackOfficeTimeIsKept() {
        var settings = Settings()
        settings.backOfficeTimes = [StaffedTime(span: TimeSpan(start: 14 * 60, end: 16 * 60), people: 2)]
        let plan = Planner.plan(settings: settings, people: people, rota: rota(week), seed: 6, rounds: 20_000)
        check(plan)
        XCTAssertEqual(plan.days.flatMap(\.problems), [])
    }

    func testTooFewPeopleIsReportedNotHidden() {
        let plan = Planner.plan(settings: Settings(), people: people, rota: rota(["E", "L"]), seed: 1, rounds: 5_000)
        XCTAssertTrue(plan.days[0].problems.contains { $0.hasPrefix("Too few people for customers") })
    }

    func testEmptyAndClosedDays() {
        XCTAssertTrue(Planner.plan(settings: Settings(), people: people, rota: WeekRota(), seed: 1).days.isEmpty)
        XCTAssertTrue(Planner.plan(settings: Settings(), people: people, rota: rota(["-----E"]), seed: 1).days.isEmpty)
        var settings = Settings()
        settings.tasks = []; settings.customerTimes = []; settings.breakMinutes = 0
        XCTAssertEqual(Planner.plan(settings: settings, people: people, rota: rota(["E"]), seed: 1).days.count, 1)
    }

    func testSavedDataRoundTrips() throws {
        let plan = Planner.plan(settings: Settings(), people: people, rota: rota(week), seed: 1, rounds: 1_000)
        XCTAssertEqual(try JSONDecoder().decode(WeekPlan.self, from: JSONEncoder().encode(plan)), plan)
    }

    func testExcelFile() throws {
        XCTAssertEqual(ZipWriter.crc32(Data("123456789".utf8)), 0xCBF4_3926)
        XCTAssertEqual(ExcelWriter.columnName(27), "AB")
        var staff = people
        staff[0].name = "Zoë & <Sam>"
        let plan = Planner.plan(settings: Settings(), people: staff, rota: rota(week), seed: 1)
        for layout in ExportLayout.allCases {
            let tables = plan.days.map { layout.table($0, title: "Day \($0.day)", sheetName: "Day \($0.day)") }
            let data = ExcelWriter.workbook(tables)
            XCTAssertEqual(data.prefix(2), Data("PK".utf8))
            if let folder = ProcessInfo.processInfo.environment["ROTA_EXPORT_DIR"] {
                try data.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(layout.rawValue).xlsx"))
            }
        }
    }
}
