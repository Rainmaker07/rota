import XCTest
@testable import RotaCore

/// Reading a rota from another system. The positions follow its real layout, with made-up names.
final class RosterTests: XCTestCase {
    override func setUp() { Language.current = .english }

    private func box(_ text: String, _ x: Double, _ y: Double, _ w: Double, _ h: Double = 22) -> TextBox {
        TextBox(text: text, x: x / 592, y: y / 644, width: w / 592, height: h / 644)
    }

    private var picture: [TextBox] {
        var boxes = [box("37", 47, 22, 26), box("Mo. 4", 260, 12, 57), box("Di. 5", 466, 12, 52)]
        // Row one: away on both days.
        boxes += [box("FA", 8, 105, 30), box("Fred Muster", 66, 75, 100, 20)]
        for x in [200.0, 405] { boxes += [box("00:00 - 00:00", x, 83, 140), box("Abwesenheit", x, 106, 90, 15)] }
        // Row two: a shift here, then one with the break time under it.
        boxes += [box("AB", 8, 340, 30), box("Anna Beispiel", 66, 340, 100, 20)]
        for (x, start, end) in [(200.0, "08:00 -", "17:00 8.0"), (405, "11:00 -", "20:00 8.0")] {
            boxes += [box(start, x, 307, 80), box(end, x, 335, 120), box("R-1. OG", x, 362, 60, 15),
                      box("☕ 13:00–14:00", x, 380, 110, 15)]
        }
        // Row three: free, then a short day elsewhere than the ticked place.
        boxes += [box("JP", 10, 575, 30), box("Jo Probe", 66, 575, 90, 20),
                  box("00:00 - 00:00", 200, 555, 140), box("R-Freier Tag", 200, 580, 90, 15),
                  box("15:00 -", 405, 555, 80), box("20:00 5.0", 405, 583, 120), box("R-1. 0G", 405, 610, 60, 15)]
        return boxes
    }

    func testReadsNamesDaysAndOnlyShiftsAtThePlace() {
        let roster = Roster.read(picture, place: "R-1. OG")
        XCTAssertEqual(roster.dates, [0: 4, 1: 5])
        XCTAssertEqual(roster.rows.map(\.name), ["Fred Muster", "Anna Beispiel", "Jo Probe"])
        XCTAssertEqual(roster.rows[0].days.values.compactMap(\.span), [])
        XCTAssertEqual(roster.rows[1].days[0]?.span, TimeSpan(start: 8 * 60, end: 17 * 60))
        XCTAssertEqual(roster.rows[1].days[1]?.span, TimeSpan(start: 11 * 60, end: 20 * 60))
        XCTAssertEqual(roster.rows[2].days[0], Roster.Cell(span: nil))
        XCTAssertEqual(roster.rows[2].days[1]?.span, TimeSpan(start: 15 * 60, end: 20 * 60))
        XCTAssertTrue(Roster.read(picture, place: "R-2. OG").rows.allSatisfy { $0.days.values.allSatisfy { $0.span == nil } })
        XCTAssertTrue(Roster.read([box("hello", 10, 10, 40)], place: "").rows.isEmpty)
    }

    /// Some readers give every line the same height, so the size of the print can't be relied on.
    func testBreakTimesAreToldApartWhateverTheirSize() {
        let boxes = picture.map { item in
            var item = item
            item.height = 16 / 644
            return item
        }
        let roster = Roster.read(boxes, place: "R-1. OG")
        XCTAssertEqual(roster.rows.map { $0.days[0]?.span?.text }, [nil, "08:00–17:00", nil])
        XCTAssertEqual(roster.rows.map { $0.days[1]?.span?.text }, [nil, "11:00–20:00", "15:00–20:00"])
    }

    func testFindsTheWeekAndThePeople() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        func date(_ y: Int, _ m: Int, _ d: Int) -> Date { calendar.date(from: DateComponents(year: y, month: m, day: d))! }
        let roster = Roster(dates: [0: 4, 1: 5])
        XCTAssertEqual(roster.monday(near: date(2026, 12, 28), calendar: calendar), date(2027, 1, 4))
        let people = [Person(name: "Anna"), Person(name: "Jo"), Person(name: "Fred", rosterName: "F. M.")]
        XCTAssertEqual(Roster.match("Anna Beispiel", in: people), people[0].id)
        XCTAssertEqual(Roster.match("F. M.", in: people), people[2].id)
        XCTAssertNil(Roster.match("Joanna Doe", in: people))
        XCTAssertNil(Roster.match("Anna Jo", in: people))
    }

    func testImportingFillsTheWeek() {
        var data = SavedData(people: [Person(name: "Anna")])
        let anna = data.people[0].id
        var week = WeekRota()
        week.set(.sick, anna, 2)
        week.set(Shift(kind: "late"), anna, 0)
        week.set(Shift(kind: "late"), anna, 3)
        data.rotas["2027-01-04"] = week
        let settings = Settings()
        let early = settings.shift(for: TimeSpan(start: 8 * 60, end: 17 * 60))
        XCTAssertEqual(early, Shift(kind: "early", custom: TimeSpan(start: 8 * 60, end: 17 * 60)))
        XCTAssertEqual(settings.shift(for: settings.shifts[1].span), Shift(kind: "late"))
        data.importRows([
            ImportRow(name: "Anna Beispiel", target: .person(anna), days: [0: nil, 1: early, 2: nil, 5: early]),
            ImportRow(name: "Jo Probe", target: .new, days: [1: early]),
            ImportRow(name: "Fred Muster", target: .new, days: [1: nil]),
            ImportRow(name: "Max", target: .skip, days: [1: early]),
        ], week: "2027-01-04", from: 1)
        XCTAssertEqual(data.people.map(\.name), ["Anna", "Jo Probe"])
        XCTAssertEqual(data.people[0].rosterName, "Anna Beispiel")
        let result = data.rotas["2027-01-04"]!
        XCTAssertEqual(result.shift(anna, 0), Shift(kind: "late"))  // before `first`
        XCTAssertEqual(result.shift(anna, 1), early)
        XCTAssertEqual(result.absence(anna, 2), .sick)
        XCTAssertEqual(result.shift(anna, 3), Shift(kind: "late"))  // not in the file
        XCTAssertNil(result.shift(anna, 5))  // closed
        XCTAssertEqual(result.shift(data.people[1].id, 1), early)
    }
}
