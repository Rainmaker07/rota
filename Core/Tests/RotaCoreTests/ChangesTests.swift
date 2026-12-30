import XCTest
@testable import RotaCore

/// Replanning, absences, changes by hand and the rules for who does what when.
final class ChangesTests: XCTestCase {
    let people = ["Amira", "Ben", "Carla", "Dev", "Elif", "Finn", "Grace", "Hugo"].map { Person(name: $0) }

    override func setUp() { Language.current = .english }

    var rota: WeekRota {
        var rota = WeekRota()
        for (person, row) in zip(people, ["EELL-", "LE-EL", "E-ELL", "LLE-E", "-LLEE", "EL-LE", "-EELL", "LELE-"]) {
            for (day, letter) in row.enumerated() where letter != "-" {
                rota.set(Shift(kind: letter == "E" ? "early" : "late"), person.id, day)
            }
        }
        return rota
    }

    /// Everyone's blocks must fill their shift exactly, one hour with customers at a time.
    func checkBlocks(_ day: DayPlan, line: UInt = #line) {
        for person in day.people {
            var time = person.hours.start
            for block in person.blocks {
                XCTAssertEqual(block.span.start, time, person.name, line: line)
                time = block.span.end
            }
            XCTAssertEqual(time, person.hours.end, person.name, line: line)
            let turns = person.spans(.customers)
            XCTAssertTrue(turns.allSatisfy { $0.minutes == 60 }, line: line)
            XCTAssertTrue(zip(turns, turns.dropFirst()).allSatisfy { $0.end < $1.start }, line: line)
        }
    }

    func testReplanKeepsEarlierDaysAndEvensOutTheRest() {
        var settings = Settings()
        settings.backOfficeWeek = 3 * 60
        settings.fullWeekDays = 4
        let before = Planner.plan(settings: settings, people: people, rota: rota, seed: 1)
        var changed = rota
        changed.set(.sick, people[0].id, 2)
        XCTAssertTrue(before.isOutOfDate(rota: changed, settings: settings, from: 2))
        XCTAssertFalse(before.isOutOfDate(rota: changed, settings: settings, from: 3), "past days don't count")
        let after = Planner.plan(settings: settings, people: people, rota: changed, previous: before, from: 2, seed: 2)
        XCTAssertEqual(after.days.prefix(2), before.days.prefix(2))
        XCTAssertEqual(after.days.map(\.day), [0, 1, 2, 3, 4])
        XCTAssertFalse(after.days[2].people.contains { $0.personID == people[0].id })
        after.days.forEach { checkBlocks($0) }
        let totals = Totals.by(person: after.days)
        XCTAssertEqual(people.map { totals[$0.id]!.backOfficeMinutes },
                       people.map { settings.backOfficeTarget($0.id, in: changed)! })
        XCTAssertLessThanOrEqual(totals.values.flatMap(\.tasks.values).max()!, 2)
        XCTAssertFalse(after.isOutOfDate(rota: changed, settings: settings, from: 2))
    }

    func testOnlyRealChangesMakeAPlanOutOfDate() {
        var settings = Settings()
        let plan = Planner.plan(settings: settings, people: people, rota: rota, seed: 1, rounds: 100)
        settings.shifts.reverse(); settings.tasks.reverse(); settings.shifts[0].name = "Evening"
        settings.checksWorkingTime = false
        XCTAssertFalse(plan.isOutOfDate(rota: rota, settings: settings, from: 0))
        settings.breakMinutes = 45
        XCTAssertTrue(plan.isOutOfDate(rota: rota, settings: settings, from: 0))
    }

    func testBackOfficeIsFairForPeopleWhoWorkLess() {
        var settings = Settings(), rota = WeekRota()
        settings.backOfficeWeek = 5 * 60
        for day in 0..<5 { rota.set(Shift(kind: "early"), people[0].id, day) }
        for day in 0..<2 { rota.set(Shift(kind: "early"), people[1].id, day); rota.set(Shift(kind: "late"), people[2].id, day) }
        rota.set(.holiday, people[2].id, 2)
        rota.set(.sick, people[2].id, 3)
        settings.backOfficeWeekByPerson[people[2].id] = 4 * 60
        func target(_ index: Int) -> Int? { settings.backOfficeTarget(people[index].id, in: rota) }
        XCTAssertEqual(target(0), 300)
        XCTAssertEqual(target(1), 120, "two of five days")
        XCTAssertEqual(target(2), 120, "an own amount shrinks only for absences")
        XCTAssertEqual(target(3), 0)
        settings.backOfficeWeek = nil
        XCTAssertNil(target(0))
    }

    func testTasksKeepToTheirPeopleAndDays() {
        var settings = Settings()
        settings.tasks[2].days = [1, 3]                                    // Deliveries
        settings.tasks[4].excluded = Set(people.map(\.id)).subtracting([people[1].id, people[3].id])  // Cash up
        settings.customerTimes[0].days = [0, 1, 2, 3]
        settings.customerTimes.append(StaffedTime(span: TimeSpan(start: 10 * 60, end: 12 * 60), people: 1, days: [4]))
        let plan = Planner.plan(settings: settings, people: people, rota: rota, seed: 1)
        for day in plan.days {
            checkBlocks(day)
            XCTAssertEqual(day.people.contains { $0.taskIDs.contains(settings.tasks[2].id) }, [1, 3].contains(day.day))
            let cash = day.people.first { $0.taskIDs.contains(settings.tasks[4].id) }
            let isPossible = [1, 3].contains { rota.shift(people[$0].id, day.day)?.kind == "late" }
            XCTAssertEqual(cash != nil, isPossible)
            XCTAssertTrue(cash.map { [people[1].id, people[3].id].contains($0.personID) } ?? true)
            XCTAssertEqual(day.problems, isPossible ? [] : [.task("Cash up", 19 * 60)])
        }
        XCTAssertEqual(plan.days[4].people.flatMap { $0.spans(.customers) }.map(\.start).sorted(), [600, 660])
    }

    func testChangesByHandAreKept() throws {
        var settings = Settings()
        settings.backOfficeWeek = 3 * 60
        var plan = Planner.plan(settings: settings, people: people, rota: rota, seed: 1)
        // Hand over the first customer hour that someone else can take.
        var moved: (block: Block, from: UUID, to: UUID)?
        for person in plan.days[1].people where moved == nil {
            for block in person.blocks where block.activity == .customers && moved == nil {
                if let other = plan.days[1].colleagues(for: block, of: person, settings: settings).first {
                    moved = (block, person.personID, other.personID)
                }
            }
        }
        let move = try XCTUnwrap(moved)
        plan.days[1].hand(move.block, from: move.from, to: move.to, settings: settings)
        checkBlocks(plan.days[1])
        XCTAssertEqual(plan.days[1].problems, [], "nobody is missing after a swap")
        // Move a break, lock a task.
        let resting = try XCTUnwrap(plan.days[1].people.first { !$0.otherBreakStarts().isEmpty })
        let start = resting.otherBreakStarts().last!
        plan.days[1].moveBreak(of: resting.personID, to: start, settings: settings)
        checkBlocks(plan.days[1])
        let worker = try XCTUnwrap(plan.days[2].people.first { !$0.spans(.task).isEmpty })
        plan.days[2].setLock(true, on: worker.blocks.first { $0.activity == .task }!, of: worker.personID)
        XCTAssertTrue(plan.days[1].hasLocks)

        for seed in UInt64(3)...4 {
            let again = Planner.plan(settings: settings, people: people, rota: rota, previous: plan, seed: seed)
            again.days.forEach { checkBlocks($0) }
            for day in [1, 2] {
                for person in plan.days[day].people {
                    let now = again.days[day].people.first { $0.personID == person.personID }!
                    for block in person.blocks where block.isLocked { XCTAssertTrue(now.blocks.contains(block)) }
                }
            }
            XCTAssertEqual(again.days.flatMap { $0.people.flatMap(\.blocks) }.filter(\.isLocked).count,
                           plan.days.flatMap { $0.people.flatMap(\.blocks) }.filter(\.isLocked).count)
        }
        plan.days[1].removeLocks()
        XCTAssertFalse(plan.days[1].hasLocks)
        XCTAssertEqual(try JSONDecoder().decode(WeekPlan.self, from: JSONEncoder().encode(plan)), plan)
    }

    func testEveryPossibleHandOverIsValid() {
        let settings = Settings()
        let plan = Planner.plan(settings: settings, people: people, rota: rota, seed: 5, rounds: 20_000)
        var count = 0
        for day in plan.days {
            for person in day.people {
                for block in person.blocks {
                    for other in day.colleagues(for: block, of: person, settings: settings) {
                        var copy = day
                        copy.hand(block, from: person.personID, to: other.personID, settings: settings)
                        checkBlocks(copy)
                        XCTAssertEqual(copy.problems, day.problems)
                        XCTAssertNotEqual(copy, day)
                        count += 1
                    }
                }
                for start in person.otherBreakStarts() {
                    var copy = day
                    copy.moveBreak(of: person.personID, to: start, settings: settings)
                    checkBlocks(copy)
                    XCTAssertEqual(copy.people.first { $0.personID == person.personID }!.spans(.breakTime).map(\.start), [start])
                }
            }
        }
        print("HANDOVERS", count)
        XCTAssertGreaterThan(count, 20)
    }

    /// A task that moves to another shift must not make its earlier owners look overworked.
    func testMovingATaskToAnotherShiftStaysFair() {
        var settings = Settings()
        let last = Planner.plan(settings: settings, people: people, rota: rota, seed: 1, rounds: 20_000)
        settings.tasks[0].shifts = ["late"]
        settings.tasks[0].start = 18 * 60
        let next = Planner.plan(settings: settings, people: people, rota: rota, history: last.days, seed: 2)
        let counts = Totals.by(person: next.days).values.map(\.taskCount)
        XCTAssertLessThanOrEqual(counts.max()! - counts.min()!, 2)
    }

    func testWorkingTimeWarnings() {
        var settings = Settings(), rota = WeekRota(), lastWeek = WeekRota()
        settings.openDays = Set(0..<7)
        lastWeek.set(Shift(kind: "late"), people[0].id, 6)
        rota.set(Shift(kind: "early", custom: TimeSpan(start: 6 * 60, end: 12 * 60)), people[0].id, 0)   // 10 h rest
        rota.set(Shift(kind: "early"), people[0].id, 1)
        rota.set(Shift(kind: "early", custom: TimeSpan(start: 8 * 60, end: 19 * 60)), people[1].id, 0)   // 10.5 h
        rota.set(Shift(kind: "late"), people[2].id, 0)
        rota.set(Shift(kind: "early"), people[2].id, 1)                                                  // 12 h rest
        func find() -> [WorkingTimeWarning.Reason] {
            WorkingTimeWarning.find(rota, lastWeek: lastWeek, settings: settings, people: people).map(\.reason)
        }
        XCTAssertEqual(find(), [.rest(600), .longDay(630), .shortBreak(30, needs: 45)])
        settings.breakMinutes = 15
        XCTAssertTrue(find().contains(.shortBreak(15, needs: 30)))
        settings.checksWorkingTime = false
        XCTAssertEqual(find(), [])
    }

    func testAbsencesReplaceShiftsAndOldWeeksOpen() throws {
        var rota = rota
        rota.set(.holiday, people[0].id, 0)
        XCTAssertNil(rota.shift(people[0].id, 0))
        XCTAssertEqual(try JSONDecoder().decode(WeekRota.self, from: JSONEncoder().encode(rota)), rota)
        rota.set(Shift(kind: "early"), people[0].id, 0)
        XCTAssertEqual(rota, self.rota)
        XCTAssertTrue(try JSONDecoder().decode(WeekRota.self, from: Data(#"{"days":{}}"#.utf8)).isEmpty)
    }

    func testEventTasksOnlyOnEventDays() throws {
        var settings = Settings()
        var task = DailyTask(name: "Release table", shifts: ["early"], start: nil, minutes: 60)
        task.eventOnly = true
        settings.tasks.append(task)
        var rota = rota
        let plain = Planner.plan(settings: settings, people: people, rota: rota, seed: 1)
        XCTAssertFalse(plain.days.contains { $0.people.contains { $0.taskIDs.contains(task.id) } })
        XCTAssertEqual(plain.days.flatMap(\.problems), [])
        rota.events = [1, 3]
        XCTAssertTrue(plain.isOutOfDate(rota: rota, settings: settings, from: 0))
        XCTAssertFalse(plain.isOutOfDate(rota: rota, settings: settings, from: 4))
        let plan = Planner.plan(settings: settings, people: people, rota: rota, previous: plain, seed: 1)
        for day in plan.days {
            checkBlocks(day)
            XCTAssertEqual(day.people.filter { $0.taskIDs.contains(task.id) }.count, rota.events.contains(day.day) ? 1 : 0)
            XCTAssertEqual(day.problems, [])
            XCTAssertEqual(day.findProblems(settings), [])
        }
        // An event day with nobody to do it says so, also after being saved.
        var empty = plan.days[1]
        for index in empty.people.indices { empty.people[index].blocks.removeAll { $0.taskID == task.id } }
        XCTAssertTrue(empty.findProblems(settings).contains(.task("Release table", nil)))
        XCTAssertEqual(try JSONDecoder().decode(WeekPlan.self, from: JSONEncoder().encode(plan)), plan)
        XCTAssertEqual(try JSONDecoder().decode(WeekRota.self, from: JSONEncoder().encode(rota)), rota)
    }

    /// Version 1.2 saved the same things without the newer keys.
    func testOpensVersionTwelveData() throws {
        var settings = Settings()
        settings.backOfficeWeek = 120
        settings.backOfficeWeekByPerson[people[0].id] = 60
        settings.tasks.append(DailyTask(name: "Mail"))
        let plan = Planner.plan(settings: settings, people: people, rota: rota, seed: 1, rounds: 1_000)
        let new: Set = ["absences", "excluded", "fullWeekDays", "checksWorkingTime", "locked", "usual", "events", "event", "eventOnly"]
        func strip(_ value: Any) -> Any {
            if let list = value as? [Any] { return list.map(strip) }
            guard var object = value as? [String: Any] else { return value }
            // Only tasks and customer times gained "days"; weeks and plans always had it.
            if object["span"] != nil || object["shifts"] != nil && object["name"] != nil { object["days"] = nil }
            return object.filter { !new.contains($0.key) }.mapValues(strip)
        }
        let old = strip(try JSONSerialization.jsonObject(with: JSONEncoder().encode(plan)))
        let text = String(decoding: try JSONSerialization.data(withJSONObject: old), as: UTF8.self)
        XCTAssertFalse(text.contains("absences") || text.contains("excluded") || text.contains("fullWeekDays"))
        XCTAssertEqual(try JSONDecoder().decode(WeekPlan.self, from: Data(text.utf8)), plan)
        let team = strip(try JSONSerialization.jsonObject(with: JSONEncoder().encode(people)))
        XCTAssertEqual(try JSONDecoder().decode([Person].self, from: JSONSerialization.data(withJSONObject: team)), people)
    }
}
