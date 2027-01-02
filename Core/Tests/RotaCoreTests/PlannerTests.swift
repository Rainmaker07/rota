import XCTest
@testable import RotaCore

final class PlannerTests: XCTestCase {
    let people = ["Amira", "Ben", "Carla", "Dev", "Elif", "Finn", "Grace", "Hugo"].map { Person(name: $0) }

    func rota(_ rows: [String]) -> WeekRota {
        var rota = WeekRota()
        for (person, row) in zip(people, rows) {
            for (day, letter) in row.enumerated() where letter != "-" {
                rota.set(Shift(kind: letter == "E" ? "early" : "late"), person.id, day)
            }
        }
        return rota
    }

    override func setUp() { Language.current = .english }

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
                XCTAssertTrue(person.spans(.backOffice).allSatisfy { $0.start >= plan.settings.backOfficeFrom }, file: file, line: line)
                // One hour at a time, never two in a row.
                let turns = person.spans(.customers)
                XCTAssertTrue(turns.allSatisfy { $0.minutes == 60 && $0.start % 60 == 0 }, "\(turns)", file: file, line: line)
                XCTAssertTrue(zip(turns, turns.dropFirst()).allSatisfy { $0.end < $1.start }, file: file, line: line)
            }
            for need in plan.settings.customerTimes {
                for time in stride(from: need.span.start, to: need.span.end, by: slotMinutes) {
                    let serving = day.people.filter { $0.spans(.customers).contains { $0.start <= time && time < $0.end } }
                    XCTAssertEqual(serving.count, need.people, "day \(day.day) at \(clock(time))", file: file, line: line)
                }
            }
        }
    }

    func testBreaksSitInTheMiddleWhereTheyCan() {
        var settings = Settings()
        settings.peopleOnBreakAtOnce = 2
        let plan = Planner.plan(settings: settings, people: people, rota: rota(week), seed: 1)
        check(plan)
        // Two early and two late can be exactly in the middle every day, and nobody else is
        // more than half an hour away from it.
        for day in plan.days {
            let offsets = day.people.compactMap(\.breakOffset).map(abs)
            XCTAssertEqual(offsets.filter { $0 == 0 }.count, min(2, day.people.filter { $0.kind == "early" }.count)
                + min(2, day.people.filter { $0.kind == "late" }.count), "day \(day.day): \(offsets)")
            XCTAssertLessThanOrEqual(offsets.max() ?? 0, 30, "day \(day.day): \(offsets)")
        }
    }

    func testNormalWeekIsFair() {
        for seed in UInt64(1)...3 {
            let plan = Planner.plan(settings: Settings(), people: people, rota: rota(week), seed: seed)
            check(plan)
            XCTAssertEqual(plan.days.flatMap(\.problems), [])
            let totals = Totals.by(person: plan.days)
            let customers = totals.values.map(\.customerMinutes)
            XCTAssertLessThanOrEqual(customers.max()! - customers.min()!, 60)
            let middles = totals.values.map { $0.breaks[.middle] ?? 0 }
            XCTAssertLessThanOrEqual(middles.max()! - middles.min()!, 1)
            XCTAssertEqual(middles.reduce(0, +), 10, "one middle break per shift per day, the most that fits")
            XCTAssertEqual(totals.values.flatMap(\.tasks.values).max(), 1, "nobody repeats a task")
            let counts = totals.values.map(\.taskCount)
            XCTAssertLessThanOrEqual(counts.max()! - counts.min()!, 1)
            XCTAssertEqual(plan.days.flatMap(\.people).map(\.taskIDs.count).max(), 1, "nobody gets two tasks in a day")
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
        XCTAssertLessThanOrEqual(customers.max()! - customers.min()!, 60)
    }

    func testCustomHoursAndQuarterHours() {
        var settings = Settings()
        settings.breakMinutes = 45
        settings.tasks[0].minutes = 15
        var rota = rota(week)
        rota.set(Shift(kind: "early", custom: TimeSpan(start: 9 * 60 + 15, end: 13 * 60)), people[0].id, 0)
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
        XCTAssertTrue(plan.days[0].problems.contains { $0.text.hasPrefix("Too few people for customers") })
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

    /// The most people on a break or in the back office at once, during customer times.
    func mostAway(_ day: DayPlan) -> Int {
        stride(from: 8 * 60, to: 20 * 60, by: slotMinutes).map { time in
            day.people.filter { ($0.spans(.breakTime) + $0.spans(.backOffice)).contains { $0.start <= time && time < $0.end } }.count
        }.max()!
    }

    /// With too few people to take turns, the gap is reported and nobody gets two hours in a row.
    func testTwoWithCustomersButThreeAtWork() {
        var settings = Settings()
        settings.customerTimes[0].people = 2
        let plan = Planner.plan(settings: settings, people: people, rota: rota(week), seed: 1)
        for day in plan.days {
            print("SHORT", day.problems.map(\.text))
            XCTAssertFalse(day.problems.isEmpty)
            for person in day.people {
                let turns = person.spans(.customers)
                XCTAssertTrue(turns.allSatisfy { $0.minutes == 60 })
                XCTAssertTrue(zip(turns, turns.dropFirst()).allSatisfy { $0.end < $1.start })
            }
        }
    }

    func testWeeklyBackOffice() {
        for (hours, own) in [(3, 3), (4, 7)] {
            var settings = Settings()
            settings.backOfficeWeek = hours * 60
            settings.fullWeekDays = 4
            settings.backOfficeWeekByPerson = [people[2].id: own * 60]
            settings.breakFromShiftMinutes = 4 * 60
            for seed in UInt64(1)...2 {
                let plan = Planner.plan(settings: settings, people: people, rota: rota(week), seed: seed)
                let totals = Totals.by(person: plan.days)
                let office = people.map { totals[$0.id]!.backOfficeMinutes }
                let offsets = plan.days.flatMap(\.people).compactMap(\.breakOffset)
                let blocks = plan.days.flatMap(\.people).flatMap { $0.spans(.backOffice) }
                print("OFFICE", hours, office, "away", plan.days.map(mostAway), "offsets", offsets.map(abs).max()!,
                      "mids", offsets.filter { $0 == 0 }.count, "blocks", blocks.count, "customers", people.map { totals[$0.id]!.customerMinutes },
                      plan.days.flatMap(\.problems).map(\.text))
                check(plan)
                XCTAssertEqual(office, people.map { settings.backOfficeWeek($0.id)! })
                if own == 3 {
                    XCTAssertEqual(plan.days.flatMap(\.problems), [])
                    XCTAssertEqual(plan.days.map(mostAway).max(), 1, "breaks and back office never overlap")
                } else {
                    // 35 hours and all the breaks barely fit after 11:00, so a few overlaps are fine.
                    XCTAssertLessThanOrEqual(plan.days.map(mostAway).max()!, 2)
                }
                XCTAssertLessThanOrEqual(offsets.map(abs).max()!, 60, "breaks stay near the middle")
            }
        }
    }

    /// Early and late overlap from 11:30 to 16:30, so that is when the most people are left.
    func testBackOfficeIsWhenMostPeopleAreThere() {
        var settings = Settings()
        settings.backOfficeWeek = 90
        settings.fullWeekDays = 4
        for seed in UInt64(1)...2 {
            let plan = Planner.plan(settings: settings, people: people, rota: rota(week), seed: seed)
            check(plan)
            let spans = plan.days.flatMap(\.people).flatMap { $0.spans(.backOffice) }
            print("PRESENT", spans.map(\.text))
            XCTAssertEqual(spans.map(\.minutes).reduce(0, +), 8 * 90)
            XCTAssertTrue(spans.allSatisfy { $0.start >= 11 * 60 + 30 && $0.end <= 16 * 60 + 30 })
            XCTAssertLessThanOrEqual(plan.days.map(mostAway).max()!, 1)
        }
    }

    /// Even when two people may be on break together, they are only if it helps.
    func testOverlapStaysLowUnderALooseLimit() {
        var settings = Settings()
        settings.backOfficeWeek = 2 * 60
        settings.fullWeekDays = 4
        settings.peopleOnBreakAtOnce = 4
        let plan = Planner.plan(settings: settings, people: people, rota: rota(week), seed: 1)
        print("OFFICE loose", plan.days.map(mostAway))
        // With a loose limit, breaks share the middle of the shift. Back office still doesn't
        // pile on: more than two are only away together when they are all on their break.
        for day in plan.days {
            for time in stride(from: 11 * 60, to: 20 * 60, by: slotMinutes) {
                func on(_ spans: [TimeSpan]) -> Bool { spans.contains { $0.start <= time && time < $0.end } }
                let away = day.people.filter { on($0.spans(.breakTime) + $0.spans(.backOffice)) }.count
                let resting = day.people.filter { on($0.spans(.breakTime)) }.count
                XCTAssertTrue(away <= 2 || resting == away, "day \(day.day) at \(clock(time))")
            }
        }
    }

    func testFourShifts() {
        var settings = Settings()
        settings.shifts.insert(ShiftType(id: "middle", name: "Middle", span: TimeSpan(start: 10 * 60, end: 18 * 60)), at: 1)
        settings.shifts.append(ShiftType(id: "short", name: "Late 2", span: TimeSpan(start: 15 * 60, end: 20 * 60)))
        settings.backOfficeWeek = 4 * 60
        settings.fullWeekDays = 4
        settings.tasks += [
            DailyTask(name: "Window", shifts: ["middle"], start: 10 * 60, minutes: 30),
            DailyTask(name: "Bins", shifts: ["late", "short"], start: nil, minutes: 15),
            DailyTask(name: "Mail"),
        ]
        var rota = rota(week)
        let extra = [(0, 4), (1, 2), (2, 1), (3, 3), (4, 0), (5, 2)]
        for (index, (person, day)) in extra.enumerated() {
            rota.set(Shift(kind: index % 2 == 0 ? "middle" : "short"), people[person].id, day)
        }
        let plan = Planner.plan(settings: settings, people: people, rota: rota, seed: 1)
        check(plan)
        for day in plan.days {
            for task in settings.tasks {
                let owners = day.people.filter { $0.taskIDs.contains(task.id) }
                let canBeDone = day.people.contains { task.suits($0.kind) }
                XCTAssertEqual(owners.count, canBeDone ? 1 : 0, "\(task.name) on day \(day.day)")
                XCTAssertTrue(owners.allSatisfy { task.suits($0.kind) })
            }
            for problem in day.problems {
                switch problem {
                // 32 hours of back office after 11:00 cannot all be kept apart.
                case .task("Window", _), .away: break
                default: XCTFail(problem.text)
                }
            }
        }
        XCTAssertEqual(people.map { Totals.by(person: plan.days)[$0.id]!.backOfficeMinutes }, people.map { _ in 240 })

        settings.removeShift("middle")
        XCTAssertFalse(settings.tasks.contains { $0.name == "Window" }, "a task no shift can get is removed")
        settings.removeShift("short")
        XCTAssertEqual(settings.tasks.first { $0.name == "Bins" }?.shifts, ["late"])
        settings.removeShift("early"); settings.removeShift("late")
        XCTAssertEqual(settings.shifts.count, 1)
    }

    /// Tasks may leave out the start, the length or both.
    func testTasksWithoutTimes() {
        var settings = Settings()
        settings.tasks = [
            DailyTask(name: "Mail", shifts: ["early"], start: nil, minutes: nil),
            DailyTask(name: "Alarm", shifts: ["early"], start: 12 * 60, minutes: nil),
            DailyTask(name: "Shelves", shifts: ["early"], start: nil, minutes: 45),
            DailyTask(name: "Cash up", shifts: ["late"], start: 19 * 60, minutes: 30),
            DailyTask(name: "Bins", shifts: ["late"], start: nil, minutes: 30),
        ]
        for seed in UInt64(1)...3 {
            let plan = Planner.plan(settings: settings, people: people, rota: rota(week), seed: seed)
            check(plan)
            XCTAssertEqual(plan.days.flatMap(\.problems), [])
            for day in plan.days {
                for task in settings.tasks {
                    let owners = day.people.filter { $0.taskIDs.contains(task.id) }
                    XCTAssertEqual(owners.count, 1, task.name)
                    XCTAssertTrue(task.suits(owners.first!.kind))
                    let block = owners.first?.blocks.first { $0.taskID == task.id }
                    XCTAssertEqual(block?.span.minutes, task.minutes, task.name)
                }
                let alarm = day.people.first { $0.duties.contains { $0.title == "Alarm" } }!
                XCTAssertFalse(alarm.spans(.breakTime).contains { $0.start <= 720 && 720 < $0.end })
                XCTAssertTrue(alarm.taskTexts.contains("Alarm 12:00"))
            }
            let counts = Totals.by(person: plan.days).values.flatMap(\.tasks.values)
            XCTAssertLessThanOrEqual(counts.max()!, 2)
        }
        let table = ExportLayout.halfHourGrid.table(
            Planner.plan(settings: settings, people: people, rota: rota(week), seed: 1, rounds: 1_000).days[0],
            title: "", sheetName: "")
        XCTAssertEqual(table.rows[0][0].text, "Tasks")
        XCTAssertTrue(table.rows[0].contains { $0.text.contains("Mail") })
    }

    /// What version 1.0 saved on the phone must still open.
    func testOpensVersionOnePlans() throws {
        let id = UUID().uuidString, task = UUID().uuidString
        let day = """
        {"day":0,"problems":["Too few people"],"people":[{"personID":"\(id)","name":"A","kind":"early",
        "hours":{"start":480,"end":540},"blocks":[{"activity":"task","label":"Open","taskID":"\(task)","span":{"start":480,"end":540}}]}]}
        """
        let plan = try JSONDecoder().decode(DayPlan.self, from: Data(day.utf8))
        XCTAssertEqual(plan.problems.map(\.text), ["Too few people"])
        XCTAssertEqual(plan.people[0].taskTexts, ["Open 08:00"])
        let old = "{\"id\":\"\(id)\",\"name\":\"Open\",\"kind\":\"early\",\"start\":480,\"minutes\":30}"
        XCTAssertEqual(try JSONDecoder().decode(DailyTask.self, from: Data(old.utf8)).start, 480)
        // Version 1.0 settings lack the weekly back office keys.
        var saved = try JSONSerialization.jsonObject(with: JSONEncoder().encode(Settings())) as! [String: Any]
        saved["shifts"] = nil
        saved["early"] = ["start": 420, "end": 900]
        saved["late"] = ["start": 720, "end": 1200]
        saved["backOfficeWeek"] = nil
        saved["backOfficeWeekByPerson"] = nil
        let settings = try JSONDecoder().decode(Settings.self, from: JSONSerialization.data(withJSONObject: saved))
        XCTAssertNil(settings.backOfficeWeek)
        XCTAssertEqual(settings.tasks.count, 6)
        XCTAssertEqual(settings.shifts.map(\.id), ["early", "late"])
        XCTAssertEqual(settings.shifts[0].span, TimeSpan(start: 420, end: 900))
        let task1 = try JSONDecoder().decode(DailyTask.self, from: Data(old.utf8))
        XCTAssertEqual(task1.shifts, ["early"])
        // Rotas and version 1.0 and 1.1 plans name the shift the same way as now.
        let shift = try JSONDecoder().decode(Shift.self, from: Data("{\"kind\":\"late\"}".utf8))
        XCTAssertEqual(settings.hours(shift).start, 720)
    }

    /// Every text passed to `tr` in the app must have a German version with the same gaps.
    func testEverythingIsTranslated() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        var found = 0
        for folder in ["App", "Core/Sources/RotaCore"] {
            let url = root.appendingPathComponent(folder)
            for file in try FileManager.default.contentsOfDirectory(atPath: url.path) where file.hasSuffix(".swift") {
                let source = try String(contentsOf: url.appendingPathComponent(file), encoding: .utf8)
                for call in source.components(separatedBy: "tr(").dropFirst() {
                    // The first argument, up to a comma or bracket outside quotes.
                    var quoted = false, depth = 0, texts: [String] = [], text = ""
                    for letter in call {
                        if letter == "\"" {
                            if quoted { texts.append(text); text = "" }
                            quoted.toggle()
                        } else if quoted { text.append(letter)
                        } else if letter == "(" { depth += 1
                        } else if letter == ")" { if depth == 0 { break }; depth -= 1
                        } else if letter == ",", depth == 0 { break }
                    }
                    for text in texts {
                        let key = text.replacingOccurrences(of: "\\n", with: "\n")
                        XCTAssertNotNil(german[key], "\(file): \(key)")
                        found += 1
                    }
                }
            }
        }
        XCTAssertGreaterThan(found, 100)
        for (english, translation) in german {
            XCTAssertEqual(english.components(separatedBy: "{}").count, translation.components(separatedBy: "{}").count, english)
        }
        Language.current = .german
        XCTAssertEqual(tr("{} of {}", "1", "4"), "1 von 4")
        XCTAssertEqual(Settings().shifts[0].title, "Früh")
    }

    func testExcelFile() throws {
        XCTAssertEqual(ZipWriter.crc32(Data("123456789".utf8)), 0xCBF4_3926)
        XCTAssertEqual(ExcelWriter.columnName(27), "AB")
        var staff = people
        staff[0].name = "Zoë & <Sam>"
        var settings = Settings()
        settings.tasks.append(DailyTask(name: "Filialmail checken", shifts: ["early"], start: nil, minutes: nil))
        let plan = Planner.plan(settings: settings, people: staff, rota: rota(week), seed: 1)
        Language.current = .german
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
