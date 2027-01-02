import XCTest
@testable import RotaCore

/// The team's own day sheet.
final class OwnSheetTests: XCTestCase {
    override func setUp() { Language.current = .german }
    override func tearDown() { Language.current = .english }

    static var plan: (plan: DayPlan, settings: Settings) {
        let people = ["Amira", "Ben", "Carla", "Dev", "Elif"].map { Person(name: $0) }
        var settings = Settings()
        settings.areas = ["Crime", "Travel", "Kids", "Cooking", "Games"].map { Area(name: $0) }
        settings.backOfficeWeek = 60
        settings.tasks.append(DailyTask(name: "Check the displays"))
        var rota = WeekRota()
        for (i, person) in people.enumerated() { rota.set(Shift(kind: i < 2 ? "early" : "late"), person.id, 4) }
        let week = Planner.plan(settings: settings, people: people, rota: rota, seed: 1, rounds: 5_000)
        return (week.days[0], settings)
    }

    func testLayout() {
        var (plan, settings) = Self.plan
        settings.morningList = ["Open up", "", " Switch on lights "]
        settings.eveningList = ["20:00 Lock up"]
        let timed = settings.tasks.firstIndex { $0.start != nil }!
        settings.tasks[timed].showsTime = true
        let page = SheetPage(plan, date: "09.01.2027", settings: settings)
        let lines = page.rows.flatMap(\.cells).filter { $0.column == 5 }.map(\.text)
        // Only the chosen task has its time in front.
        XCTAssertEqual(lines.filter { $0.first?.isNumber == true }.count, 1)
        XCTAssertTrue(lines.contains { $0.hasSuffix(taskName(settings.tasks[timed].name)) && $0.first?.isNumber == true })
        let texts = page.rows.flatMap(\.cells).map(\.text)
        XCTAssertEqual(page.rows[2].cells.map(\.text), ["Name", "Dienst", "Pause", "Kunden", "BO", "Aufgaben"])
        XCTAssertTrue(texts.contains("Tageseinsatzplan"))
        XCTAssertTrue(texts.contains("Switch on lights"))
        XCTAssertTrue(texts.contains("Morgens"))
        XCTAssertTrue(texts.contains { $0.hasPrefix("Aufräumrunde ") })
        // Every person's block is as many rows as their boxed cells reach over.
        var row = 3
        for _ in plan.people {
            let first = page.rows[row].cells[0]
            XCTAssertGreaterThanOrEqual(first.rows, 5)
            XCTAssertTrue(page.rows[row].cells.last!.style.bold)
            row += first.rows
        }
        XCTAssertTrue(page.rows[row].cells.isEmpty)
    }

    func testExcelFile() throws {
        var (plan, settings) = Self.plan
        settings.morningList = ["Open up"]
        settings.eveningList = ["Lock up"]
        let page = SheetPage(plan, date: "09.01.2027", settings: settings)
        let data = ExcelWriter.workbook([(name: "Samstag 9.1.", page: page)])
        XCTAssertEqual(data.prefix(2), Data("PK".utf8))
        if let path = ProcessInfo.processInfo.environment["SHEET_OUT"] { try data.write(to: URL(fileURLWithPath: path)) }
    }
}
