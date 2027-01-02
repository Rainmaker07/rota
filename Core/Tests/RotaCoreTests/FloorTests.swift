import XCTest
@testable import RotaCore

/// Floors, roles, goods in and whole days in the back office.
final class FloorTests: XCTestCase {
    var people = ["Amira", "Ben", "Carla", "Dev", "Elif", "Finn"].map { Person(name: $0) }
    let floors = [Floor(name: "Ground", people: 2), Floor(name: "First", people: 1)]

    override func setUp() { Language.current = .english }

    var settings: Settings {
        var settings = Settings()
        (settings.floorsOn, settings.floors) = (true, floors)
        settings.customerTimes = [StaffedTime(span: TimeSpan(start: 11 * 60, end: 17 * 60), people: 1)]
        return settings
    }

    var rota: WeekRota {
        var rota = WeekRota()
        for (i, person) in people.enumerated() {
            for day in 0..<5 { rota.set(Shift(kind: i < 3 ? "early" : "late"), person.id, day) }
        }
        return rota
    }

    func testEveryFloorKeepsItsPeople() throws {
        people[0].floor = floors[1].id
        people[1].role = .manager
        var settings = settings
        var task = DailyTask(name: "Upstairs only", start: 12 * 60, minutes: 30)
        task.floor = floors[1].id
        var sign = DailyTask(name: "Sign off")
        sign.roles = [.manager]
        settings.tasks += [task, sign]
        let plan = Planner.plan(settings: settings, people: people, rota: rota, seed: 1)
        for day in plan.days {
            XCTAssertEqual(day.problems, [])
            XCTAssertEqual(day.people.first { $0.personID == people[0].id }!.floor, floors[1])
            for person in day.people {
                XCTAssertNotNil(person.floor)
                if person.taskIDs.contains(task.id) { XCTAssertEqual(person.floor, floors[1]) }
                XCTAssertEqual(person.taskIDs.contains(sign.id), person.personID == people[1].id)
            }
        }
        XCTAssertEqual(try JSONDecoder().decode(WeekPlan.self, from: JSONEncoder().encode(plan)), plan)
    }

    func testSomeoneMovesOverForABreak() {
        var day = DayPlan(day: 0, people: [], problems: [])
        func entry(_ i: Int, _ floor: Floor, pause: Int) -> PersonDay {
            var person = PersonDay(personID: people[i].id, name: people[i].name, kind: "early",
                                   hours: TimeSpan(start: 11 * 60, end: 17 * 60), blocks: [
                Block(activity: .customers, span: TimeSpan(start: 11 * 60, end: pause)),
                Block(activity: .breakTime, span: TimeSpan(start: pause, end: pause + 30)),
                Block(activity: .customers, span: TimeSpan(start: pause + 30, end: 17 * 60)),
            ])
            person.floor = floor
            return person
        }
        day.people = [entry(0, floors[0], pause: 12 * 60), entry(1, floors[0], pause: 13 * 60),
                      entry(2, floors[0], pause: 14 * 60), entry(3, floors[1], pause: 15 * 60)]
        day.coverFloors(settings)
        XCTAssertEqual(day.floorProblems(settings), [])
        let moves = day.people.flatMap(\.moves)
        XCTAssertEqual(moves.map(\.span), [TimeSpan(start: 15 * 60, end: 15 * 60 + 30)])
        XCTAssertEqual(moves.first?.floor, floors[1])
        // Covering again changes nothing, and a move made by hand stays.
        day.move(people[0].id, to: floors[1], during: TimeSpan(start: 16 * 60, end: 16 * 60 + 30))
        day.coverFloors(settings)
        day.coverFloors(settings)
        XCTAssertEqual(day.people.flatMap(\.moves).count, 2)
        let page = SheetPage(day, date: "1", settings: settings, floor: floors[1])
        let texts = page.rows.flatMap(\.cells).map(\.text)
        XCTAssertTrue(texts.contains("Dev"))
        XCTAssertFalse(texts.contains("Ben"))
        XCTAssertTrue(texts.contains("16-16:30 Amira (Ground)"))
    }

    func testGoodsInAndOfficeDays() {
        var settings = Settings()
        settings.tasks = []
        settings.customerTimes = [StaffedTime(span: TimeSpan(start: 11 * 60, end: 17 * 60), people: 1)]
        settings.goodsIn = GoodsIn(isOn: true, people: 2, span: TimeSpan(start: 8 * 60, end: 10 * 60), offDays: [2])
        var office = ShiftType(id: "office", name: "Office", span: TimeSpan(start: 9 * 60, end: 17 * 60))
        office.isOffice = true
        settings.shifts.append(office)
        people[0].role = .manager
        var rota = rota
        rota.noGoods = [3]
        rota.set(Shift(kind: "office"), people[0].id, 1)
        let plan = Planner.plan(settings: settings, people: people, rota: rota, seed: 1)
        let ids = Set(settings.allTasks.filter(\.isGoodsIn).map(\.id))
        XCTAssertEqual(ids.count, 2)
        for day in plan.days {
            XCTAssertEqual(day.problems, [])
            let doing = day.people.filter { !ids.isDisjoint(with: $0.taskIDs) }
            XCTAssertEqual(doing.count, day.day == 2 || day.day == 3 ? 0 : 2, "day \(day.day)")
            XCTAssertEqual(day.findProblems(settings), [])
        }
        let manager = plan.days[1].people.first { $0.personID == people[0].id }!
        XCTAssertEqual(manager.officeDay, true)
        XCTAssertEqual(Set(manager.blocks.map(\.activity)), [.backOffice, .breakTime])
        XCTAssertEqual(manager.minutes(.backOffice), 8 * 60 - 30)
    }

    func testRotaHasPeopleForGoodsInAndOfficeDays() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        var settings = Settings()
        settings.goodsIn = GoodsIn(isOn: true, people: 2, span: TimeSpan(start: 6 * 60, end: 9 * 60), offDays: [4])
        var office = ShiftType(id: "office", name: "Office", span: TimeSpan(start: 9 * 60, end: 17 * 60 + 30))
        office.isOffice = true
        settings.shifts.append(office)
        for day in 0..<5 { settings.staffing[day] = Staffing(people: 3, openers: 1, closers: 1) }
        people[0].role = .manager
        people[0].work = WorkDetails()
        people[0].work!.officeDays = 1
        let maker = RotaMaker(people: people, settings: settings, rotas: [:], calendar: calendar)
        let result = maker.make("2027-02", today: "2027-01-01")
        for week in result.weeks.values {
            for day in 0..<4 {
                let early = people.filter { week.shift($0.id, day).map { settings.hours($0).start == 6 * 60 } ?? false }
                XCTAssertGreaterThanOrEqual(early.count, 2)
            }
            let offices = people.map { person in (0..<5).filter { week.shift(person.id, $0)?.kind == "office" }.count }
            XCTAssertEqual(offices, [1, 0, 0, 0, 0, 0])
        }
    }

    func testAManagerOrDeputyIsThereWhenPossible() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        var settings = Settings()
        for day in 0..<5 { settings.staffing[day] = Staffing(people: 3, openers: 1, closers: 1) }
        people[0].role = .manager
        people[1].role = .deputy
        let maker = RotaMaker(people: people, settings: settings, rotas: [:], calendar: calendar)
        let result = maker.make("2027-02", today: "2027-01-01")
        for week in result.weeks.values {
            for day in 0..<5 {
                XCTAssertTrue(week.shift(people[0].id, day) != nil || week.shift(people[1].id, day) != nil, "day \(day)")
            }
        }
        // With both away it is only said, and the day is still staffed.
        for i in 0..<2 {
            people[i].work = WorkDetails()
            people[i].work!.timeOff = [TimeOff(from: "2027-02-01", to: "2027-02-01", kind: .cannot)]
        }
        let away = RotaMaker(people: people, settings: settings, rotas: [:], calendar: calendar)
            .make("2027-02", today: "2027-01-01")
        XCTAssertTrue(away.problems.contains("Monday 01.02.: no manager or deputy"), "\(away.problems)")
    }

    func testHelpersHaveNoUsualFloor() {
        people[0].role = .bookseller
        people[1].role = .helper
        for i in 0..<2 { people[i].floor = floors[1].id }
        XCTAssertEqual(people[0].usualFloor, floors[1].id)
        XCTAssertNil(people[1].usualFloor)
        XCTAssertFalse(Role.bookseller.leadsShop || Role.helper.leadsShop)
        XCTAssertFalse(Role.bookseller.canHaveOfficeDays || Role.helper.canHaveOfficeDays)
        XCTAssertTrue(Role.floorManager.canHaveOfficeDays)
    }

    func testTheTeamIsListedByFloorRoleAndHours() {
        let roles: [Role?] = [.helper, .bookseller, .deputy, .manager, .bookseller, .deputyFloorManager]
        for (i, role) in roles.enumerated() { people[i].role = role }
        people[4].work = WorkDetails()
        people[4].work!.minutes = 30 * 60
        var settings = Settings()
        // Finn, Ben and Elif: the booksellers by hours.
        XCTAssertEqual(teamGroups(people, settings: settings).flatMap(\.people).map(\.name),
                       ["Dev", "Carla", "Finn", "Ben", "Elif", "Amira"])
        (settings.floorsOn, settings.floors) = (true, floors)
        for i in [0, 1, 3] { people[i].floor = floors[1].id }
        people[2].floor = floors[0].id
        let groups = teamGroups(people, settings: settings)
        XCTAssertEqual(groups.map { $0.floor?.name }, ["Ground", "First", nil])
        // A helper's floor is not used.
        XCTAssertEqual(groups.map { $0.people.map(\.name) }, [["Carla"], ["Dev", "Ben"], ["Finn", "Elif", "Amira"]])
    }

    func testGoodsInPeopleDoGoodsIn() {
        var settings = Settings()
        settings.goodsIn = GoodsIn(isOn: true, people: 2, span: TimeSpan(start: 8 * 60, end: 10 * 60))
        for i in [1, 2] { people[i].goodsIn = true }
        people[1].floor = floors[0].id
        XCTAssertNil(people[1].usualFloor)
        let ids = Set(settings.allTasks.filter(\.isGoodsIn).map(\.id))
        let plan = Planner.plan(settings: settings, people: people, rota: rota, seed: 1)
        for day in plan.days {
            let doing = day.people.filter { !ids.isDisjoint(with: $0.taskIDs) }.map(\.personID)
            XCTAssertEqual(Set(doing), [people[1].id, people[2].id], "day \(day.day)")
        }
        let groups = teamGroups(people, settings: settings)
        XCTAssertEqual(groups.map(\.isGoodsIn), [false, true])
        XCTAssertEqual(groups[1].people.map(\.name), ["Ben", "Carla"])
    }
}
