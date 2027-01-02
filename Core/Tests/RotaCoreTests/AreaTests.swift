import XCTest
@testable import RotaCore

/// Tasks for everyone, areas of the shop and tidying at closing.
final class AreaTests: XCTestCase {
    var people = ["Amira", "Ben", "Carla", "Dev", "Elif", "Finn"].map { Person(name: $0) }
    let areas = ["Crime", "Travel", "Kids", "Cooking"].map { Area(name: $0) }

    override func setUp() { Language.current = .english }

    var rota: WeekRota {
        var rota = WeekRota()
        for (i, person) in people.enumerated() {
            for day in 0..<5 { rota.set(Shift(kind: i < 3 ? "early" : "late"), person.id, day) }
        }
        return rota
    }

    func testEveryoneOnTheShiftGetsATask() throws {
        var settings = Settings()
        var meeting = DailyTask(name: "Meeting", shifts: ["early"], start: 16 * 60, minutes: 15)
        meeting.everyone = true
        var count = DailyTask(name: "Count", shifts: ["late"], minutes: 30)
        count.everyone = true
        var read = DailyTask(name: "Read mail")
        read.everyone = true
        settings.tasks += [meeting, count, read]
        let plan = Planner.plan(settings: settings, people: people, rota: rota, seed: 1)
        for day in plan.days {
            XCTAssertEqual(day.problems, [])
            for person in day.people {
                XCTAssertEqual(person.taskIDs.filter { $0 == meeting.id }.count, person.kind == "early" ? 1 : 0)
                XCTAssertEqual(person.taskIDs.filter { $0 == count.id }.count, person.kind == "late" ? 1 : 0)
                XCTAssertEqual(person.duties.filter { $0.taskID == read.id }.count, 1)
                var time = person.hours.start
                for block in person.blocks {
                    XCTAssertEqual(block.span.start, time)
                    time = block.span.end
                }
                XCTAssertEqual(time, person.hours.end)
                for block in person.blocks where block.taskID == meeting.id {
                    XCTAssertTrue(day.colleagues(for: block, of: person, settings: settings).isEmpty)
                }
            }
        }
        XCTAssertEqual(try JSONDecoder().decode(WeekPlan.self, from: JSONEncoder().encode(plan)), plan)
    }

    func testAreasAndTidying() throws {
        var settings = Settings()
        settings.areas = areas
        for i in 0..<5 { people[i].area = areas[i % 3].id }
        let plan = Planner.plan(settings: settings, people: people, rota: rota, seed: 1, rounds: 2_000)
        for day in plan.days {
            for (i, person) in people.enumerated() {
                let entry = day.people.first { $0.personID == person.id }!
                if i < 5 { XCTAssertEqual(entry.area, areas[i % 3]) }
                // Only the late shift is there at closing.
                XCTAssertEqual(entry.tidy.isEmpty, i < 3)
            }
            XCTAssertEqual(day.people.first { $0.personID == people[5].id }!.area, areas[3])
            // Three people and four areas: none is left out.
            XCTAssertEqual(Set(day.people.flatMap(\.tidy)), Set(areas))
            XCTAssertTrue(day.people.filter { !$0.tidy.isEmpty }.allSatisfy { $0.tidy.contains($0.area!) })
        }
        XCTAssertEqual(try JSONDecoder().decode(WeekPlan.self, from: JSONEncoder().encode(plan)), plan)

        // Changes by hand are kept when planning again.
        var changed = plan
        changed.days[1].toggleArea(areas[0], of: people[0].id, areas: areas)
        changed.days[1].toggleArea(areas[2], of: people[0].id, areas: areas)
        changed.days[1].toggleTidy(areas[0], of: people[1].id)
        let again = Planner.plan(settings: settings, people: people, rota: rota, previous: changed, seed: 2, rounds: 2_000)
        XCTAssertEqual(again.days[1].people.first { $0.personID == people[0].id }!.area, areas[2])
        XCTAssertEqual(again.days[1].people.first { $0.personID == people[1].id }!.tidy, [areas[0]])
        XCTAssertEqual(again.days[0].people.first { $0.personID == people[0].id }!.area, areas[0])
    }

    func testSeveralAreasForOnePerson() throws {
        var settings = Settings()
        settings.areas = areas
        people[0].areas = [areas[0].id, areas[1].id]
        let plan = Planner.plan(settings: settings, people: people, rota: rota, seed: 1)
        for day in plan.days {
            let entry = day.people.first { $0.personID == people[0].id }!
            XCTAssertEqual(entry.areas, [areas[0], areas[1]])
            XCTAssertEqual(entry.areaNames, "Crime, Travel")
        }
        XCTAssertEqual(plan.areasMadeWith[people[0].id], people[0].areas)
        var old = plan
        (old.ownAreas, old.fixedAreas) = (nil, [people[0].id: areas[0].id])
        XCTAssertEqual(old.areasMadeWith, [people[0].id: [areas[0].id]])
        XCTAssertEqual(try JSONDecoder().decode(WeekPlan.self, from: JSONEncoder().encode(plan)), plan)
    }
}
