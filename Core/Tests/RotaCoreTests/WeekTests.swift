import XCTest
@testable import RotaCore

/// Whole-week actions, saving, and the fixes of version 1.5.
final class WeekTests: XCTestCase {
    let people = ["Amira", "Ben", "Carla", "Dev", "Elif", "Finn"].map { Person(name: $0) }

    override func setUp() { Language.current = .english }

    var rota: WeekRota {
        var rota = WeekRota()
        for (i, person) in people.enumerated() {
            for day in 0..<5 { rota.set(Shift(kind: (i + day) % 2 == 0 ? "early" : "late"), person.id, day) }
        }
        return rota
    }

    func testSavingTheUsualWeekKeepsDaysAway() {
        var person = people[0]
        person.saveUsual(from: rota, days: [0, 1, 2, 3, 4])
        let before = person.usual
        var week = rota
        week.set(.sick, person.id, 1)
        week.set(nil, person.id, 2)
        person.saveUsual(from: week, days: [0, 1, 2, 3, 4])
        XCTAssertEqual(person.usual?[1], before?[1])
        XCTAssertNil(person.usual?[2])
    }

    func testCopyingLeavesPastDaysAndPeopleWhoWereAway() {
        let ben = people[1]
        var last = rota
        last.set(.holiday, ben.id, 2)
        last.set(.sick, ben.id, 3)
        var week = WeekRota()
        week.set(Shift(kind: "late"), ben.id, 0)
        week.set(Shift(kind: "late"), ben.id, 2)
        var person = ben
        person.usual = [3: Shift(kind: "early")]
        week.copy(last, people: [person], settings: Settings(), from: 1)
        XCTAssertEqual(week.shift(ben.id, 0), Shift(kind: "late"))
        XCTAssertEqual(week.shift(ben.id, 1), last.shift(ben.id, 1))
        XCTAssertEqual(week.shift(ben.id, 2), Shift(kind: "late"))
        XCTAssertEqual(week.shift(ben.id, 3), Shift(kind: "early"))
        var empty = WeekRota()
        empty.fillInUsual([person], settings: Settings(), from: 4)
        XCTAssertNil(empty.shift(ben.id, 3))
    }

    func testPinningKeepsPastHours() {
        var week = rota
        let old = Settings().shifts[0].span
        week.pin("early", to: old, before: 2)
        XCTAssertEqual(week.shift(people[0].id, 0)?.custom, old)
        XCTAssertNil(week.shift(people[0].id, 2)?.custom)
        XCTAssertNil(week.shift(people[1].id, 0)?.custom)
    }

    func testLockedBackOfficeStaysWithoutAWeeklyAmount() {
        let settings = Settings()
        var plan = Planner.plan(settings: settings, people: people, rota: rota, seed: 1)
        let person = plan.days[0].people[0]
        let block = person.blocks.last { $0.activity == .backOffice }!
        plan.days[0].setLock(true, on: block, of: person.personID)
        for seed in 2...4 {
            let again = Planner.plan(settings: settings, people: people, rota: rota, previous: plan, seed: UInt64(seed))
            let kept = again.days[0].people.first { $0.personID == person.personID }!
            XCTAssertTrue(kept.blocks.contains { $0.isLocked && $0.activity == .backOffice && $0.span == block.span })
            XCTAssertEqual(again.days.flatMap(\.problems), [])
        }
    }

    func testBreakDoesNotMoveOntoATaskWithoutALength() {
        var settings = Settings()
        settings.tasks = [DailyTask(name: "Alarm", start: 14 * 60)]
        let plan = Planner.plan(settings: settings, people: people, rota: rota, seed: 1)
        for person in plan.days.flatMap(\.people) where !person.duties.isEmpty {
            let length = person.spans(.breakTime).first?.minutes ?? 0
            XCTAssertFalse(person.otherBreakStarts().contains { $0 <= 14 * 60 && 14 * 60 < $0 + length })
        }
    }

    func testOldWeeksGoToASecondFile() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let plan = Planner.plan(settings: Settings(), people: people, rota: rota, seed: 1, rounds: 100)
        var data = SavedData(people: people)
        data.rotas = ["2026-01-05": rota, "2027-01-04": rota]
        data.plans = ["2026-01-05": plan]
        let files = SaveFiles(folder: folder)
        XCTAssertTrue(try files.load().rotas.isEmpty)
        try files.write(data, oldBefore: "2026-10-05")
        XCTAssertEqual(try SaveFiles(folder: folder).load(), data)
        let main = try JSONDecoder().decode(SavedData.self, from: Data(contentsOf: folder.appendingPathComponent("rota.json")))
        XCTAssertEqual(main.rotas.keys.sorted(), ["2027-01-04"])
        XCTAssertTrue(main.plans.isEmpty)
        // Removing an old week reaches the second file too.
        data.rotas["2026-01-05"] = nil
        data.plans = [:]
        try files.write(data, oldBefore: "2026-10-05")
        XCTAssertEqual(try SaveFiles(folder: folder).load(), data)
    }

    func testNamesHoursAndClosedDays() {
        XCTAssertEqual([hoursText(450), hoursText(600), hoursText(0)], ["7.5 h", "10 h", "0 h"])
        XCTAssertEqual(taskName("Kassenabschluss"), "Cash up")
        Language.current = .german
        XCTAssertEqual(taskName("Cash up"), "Kassenabschluss")
        XCTAssertEqual(taskName("Mail"), "Mail")
        XCTAssertEqual(hoursText(450), "7,5 Std.")
        var task = DailyTask(name: "Mail")
        task.days = [5]
        XCTAssertTrue(task.isNever(openDays: [0, 1]))
        XCTAssertFalse(task.isNever(openDays: [5]))
    }
}
