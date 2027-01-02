import Foundation

// Makes a month of shifts. A month is the weeks whose Monday is in it, so that weekly hours
// come out whole. Like the day planner, it changes one thing at a time and keeps what helps.

/// A day as "2027-02-03".
func dayKey(_ date: Date, _ calendar: Calendar) -> String {
    let parts = calendar.dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
}

/// The Mondays in a month such as "2027-02".
func rotaMondays(_ month: String, _ calendar: Calendar) -> [Date] {
    let parts = month.split(separator: "-").compactMap { Int($0) }
    guard parts.count == 2, let first = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: 1))
    else { return [] }
    let toMonday = (9 - calendar.component(.weekday, from: first)) % 7
    return (0..<5).compactMap { calendar.date(byAdding: .day, value: toMonday + 7 * $0, to: first) }
        .filter { calendar.component(.month, from: $0) == parts[1] }
}

/// Berlin's public holidays, when the shop is shut.
func publicHolidays(_ year: Int, _ calendar: Calendar) -> Set<String> {
    // Easter Sunday by the usual arithmetic for the Gregorian calendar.
    let a = year % 19, b = year / 100, c = year % 100
    let h = (19 * a + b - b / 4 - (b - (b + 8) / 25 + 1) / 3 + 15) % 30
    let l = (32 + 2 * (b % 4) + 2 * (c / 4) - h - c % 4) % 7
    let m = (a + 11 * h + 22 * l) / 451
    let month = (h + l - 7 * m + 114) / 31, day = (h + l - 7 * m + 114) % 31 + 1
    func key(_ month: Int, _ day: Int, plus: Int = 0) -> String? {
        calendar.date(from: DateComponents(year: year, month: month, day: day))
            .flatMap { calendar.date(byAdding: .day, value: plus, to: $0) }
            .map { dayKey($0, calendar) }
    }
    let fixed = [(1, 1), (3, 8), (5, 1), (10, 3), (12, 25), (12, 26)].compactMap { key($0.0, $0.1) }
    // Good Friday, Easter Monday, Ascension and Whit Monday.
    return Set(fixed + [-2, 1, 39, 50].compactMap { key(month, day, plus: $0) })
}

/// What one person's month comes to.
struct RotaHours: Equatable {
    var person: UUID
    var name: String
    var worked = 0
    /// Holidays, sick days and public holidays, which count as worked.
    var credited = 0
    var contract = 0
    /// Extra minutes carried in from earlier months.
    var carried = 0

    /// What is carried on to the next month.
    var balance: Int { carried + worked + credited - contract }
}

struct RotaResult {
    /// By week key.
    var weeks: [String: WeekRota]
    var hours: [RotaHours]
    var problems: [String]
}

struct RotaMaker {
    var people: [Person]
    var settings: Settings
    /// Every saved week, by its Monday.
    var rotas: [String: WeekRota]
    var calendar: Calendar

    /// Fills in the month from `today` on. Earlier days, sick days and holidays stay.
    func make(_ month: String, today: String, seed: UInt64 = 1, rounds: Int = 600_000) -> RotaResult {
        var board = Board(self, month, today: today, fill: true)
        var random = SeededRandom(seed: seed)
        board.improve(rounds: rounds, &random)
        return board.result()
    }

    /// The hours and problems of the month as it is saved now.
    func check(_ month: String) -> RotaResult {
        Board(self, month, today: "9999", fill: false).result()
    }

    /// Extra minutes someone has from the months made before this one.
    private func balance(_ person: Person, before month: String) -> Int {
        settings.rotaMonths.filter { $0 < month }.sorted().reduce(person.workDetails.startBalance) { sum, earlier in
            let board = Board(self, earlier, today: "9999", fill: false, carries: false)
            guard let p = board.people.firstIndex(where: { $0.id == person.id }) else { return sum }
            let hours = board.hours(p)
            return sum + hours.worked + hours.credited - hours.contract
        }
    }

    // MARK: The month as a board of choices

    private struct Choice {
        var shift: Shift?
        var minutes = 0
        var opens = false
        var closes = false
        /// Early is -1, late 1, neither 0.
        var side = 0
        var isShort = false
        var coversGoods = false
        var isOffice = false
    }

    private struct Day {
        var key: String
        var week: Int
        var weekday: Int
        /// Days since the month's first Monday.
        var number: Int
        var isHoliday: Bool
        var needsGoods: Bool
        var need: Staffing
    }

    private struct Cell {
        var choice = 0
        var isFixed = false
        var absence: Absence?
        var wish = false
    }

    private struct Board {
        let people: [Person]
        let days: [Day]
        let weekKeys: [String]
        let settings: Settings
        let rotas: [String: WeekRota]
        /// What each person can be given. The first is a free day.
        var choices: [[Choice]] = []
        var cells: [[Cell]] = []
        var carried: [Int] = []
        /// Days worked without a break just before the month, and how the last one was.
        var runBefore: [Int] = []
        var sideBefore: [Int] = []
        let today: String

        init(_ maker: RotaMaker, _ month: String, today: String, fill: Bool, carries: Bool = true) {
            let calendar = maker.calendar, settings = maker.settings
            people = maker.people
            self.settings = settings
            rotas = maker.rotas
            self.today = today
            let mondays = rotaMondays(month, calendar)
            weekKeys = mondays.map { dayKey($0, calendar) }
            var holidays: Set<String> = []
            for monday in mondays { holidays.formUnion(publicHolidays(calendar.component(.year, from: monday), calendar)) }
            var days: [Day] = []
            for (week, monday) in mondays.enumerated() {
                for weekday in settings.openDays.sorted() {
                    guard let date = calendar.date(byAdding: .day, value: weekday, to: monday) else { continue }
                    let key = dayKey(date, calendar)
                    var need = settings.staffing[weekday] ?? Staffing()
                    // Every floor needs its people from opening to closing.
                    let floors = settings.activeFloors.reduce(0) { $0 + $1.people }
                    (need.people, need.openers, need.closers) = (max(need.people, floors), max(need.openers, floors),
                                                                max(need.closers, floors))
                    need.people += settings.extraDays.filter { $0.day == key }.reduce(0) { $0 + $1.people }
                    days.append(Day(key: key, week: week, weekday: weekday, number: week * 7 + weekday,
                                    isHoliday: holidays.contains(key),
                                    needsGoods: settings.goodsIn.isDue(on: weekday)
                                        && maker.rotas[weekKeys[week]]?.noGoods.contains(weekday) != true,
                                    need: need))
                }
            }
            self.days = days

            let usual = settings.shifts.filter { $0.isOffice != true }
            let opening = usual.map(\.span.start).min() ?? 0
            let closing = usual.map(\.span.end).max() ?? 0
            let goods = settings.goodsIn.span
            func choice(_ shift: Shift, short: Bool) -> Choice {
                let span = settings.hours(shift)
                let opens = span.start <= opening, closes = span.end >= closing
                let office = settings.isOfficeShift(shift.kind)
                return Choice(shift: shift, minutes: span.minutes - settings.breakLength(for: span), opens: opens && !office,
                              closes: closes && !office, side: office || opens == closes ? 0 : opens ? -1 : 1, isShort: short,
                              coversGoods: !office && span.start <= goods.start && span.end >= goods.end, isOffice: office)
            }

            for person in people {
                let work = person.workDetails
                var list = [Choice()]
                // Back office days are only for managers who are given some.
                let officeTypes = work.officeDays > 0 && person.role?.canHaveOfficeDays == true
                    ? settings.shifts.filter { $0.isOffice == true } : []
                for type in officeTypes { list.append(choice(Shift(kind: type.id), short: false)) }
                let types = usual.filter { work.shifts.isEmpty || work.shifts.contains($0.id) }
                for type in types {
                    list.append(choice(Shift(kind: type.id), short: false))
                    // Shorter days, cut from the end that does not matter: a closing shift starts later.
                    for hours in stride(from: settings.minShiftMinutes, to: type.span.minutes - 59, by: 60) {
                        let closes = type.span.end >= closing && type.span.start > opening
                        let span = closes ? TimeSpan(start: type.span.end - hours, end: type.span.end)
                            : TimeSpan(start: type.span.start, end: type.span.start + hours)
                        list.append(choice(Shift(kind: type.id, custom: span), short: true))
                    }
                }
                // No shift is there for the whole delivery, so goods in gets hours of its own.
                if settings.goodsIn.isOn, let type = types.first, !types.contains(where: {
                    $0.span.start <= goods.start && $0.span.end >= goods.end
                }) {
                    let end = max(goods.end, goods.start + type.span.minutes)
                    list.append(choice(Shift(kind: type.id, custom: TimeSpan(start: goods.start, end: end)), short: false))
                }
                var row: [Cell] = []
                for day in days {
                    var cell = Cell()
                    let week = weekKeys[day.week]
                    let saved = maker.rotas[week]
                    let off = work.timeOff.filter { $0.covers(day.key) }
                    cell.wish = off.contains { $0.kind == .wish }
                    let isPast = day.key < today
                    if !fill || isPast {
                        cell.isFixed = true
                        cell.absence = saved?.absence(person.id, day.weekday)
                    } else if saved?.absence(person.id, day.weekday) == .sick {
                        (cell.isFixed, cell.absence) = (true, .sick)
                    } else if off.contains(where: { $0.kind == .holiday }) || saved?.absence(person.id, day.weekday) == .holiday {
                        (cell.isFixed, cell.absence) = (true, .holiday)
                    } else if day.isHoliday || work.cannot.contains(day.weekday) || off.contains(where: { $0.kind == .cannot }) {
                        cell.isFixed = true
                    }
                    if !fill || isPast, let shift = saved?.shift(person.id, day.weekday) {
                        if let index = list.firstIndex(where: { $0.shift == shift }) {
                            cell.choice = index
                        } else {
                            list.append(choice(shift, short: shift.custom != nil))
                            cell.choice = list.count - 1
                        }
                    }
                    row.append(cell)
                }
                choices.append(list)
                cells.append(row)

                // The days up to the month's start, from the week before it.
                var run = 0, side = 0
                if let first = mondays.first, let monday = calendar.date(byAdding: .day, value: -7, to: first),
                   let before = maker.rotas[dayKey(monday, calendar)] {
                    for weekday in stride(from: 6, through: 0, by: -1) {
                        // A closed Sunday ends the run.
                        guard let shift = before.shift(person.id, weekday) else { break }
                        if weekday == 6 { side = choice(shift, short: false).side }
                        run += 1
                    }
                }
                runBefore.append(run)
                sideBefore.append(side)
                carried.append(carries ? maker.balance(person, before: month) : 0)
            }
        }

        // MARK: What a person's month comes to

        func hours(_ p: Int) -> RotaHours {
            let work = people[p].workDetails
            var result = RotaHours(person: people[p].id, name: people[p].name, carried: carried[p])
            for week in weekKeys.indices {
                var paidDays = 0
                var holidays = 0
                for (d, day) in days.enumerated() where day.week == week {
                    result.worked += choices[p][cells[p][d].choice].minutes
                    if cells[p][d].absence != nil { paidDays += 1 } else if day.isHoliday { holidays += 1 }
                }
                guard work.contract != .temp else { continue }
                result.credited += min(paidDays, work.daysPerWeek) * work.minutes / max(1, work.daysPerWeek)
                result.credited += holidays * work.minutes / max(1, settings.openDays.count)
                result.contract += work.minutes
            }
            if work.contract == .temp { result.contract = work.minutes }
            return result
        }

        // MARK: Costs

        private var hasKeyHolders: Bool { people.contains { $0.workDetails.hasKeys } }

        private struct Count { var people = 0, openers = 0, closers = 0, openKeys = 0, closeKeys = 0, goods = 0, leads = 0 }

        private func count(_ d: Int) -> Count {
            var result = Count()
            for p in people.indices {
                let choice = choices[p][cells[p][d].choice]
                // A day in the back office still counts as being there to lead.
                if choice.shift != nil, people[p].role?.leadsShop == true { result.leads += 1 }
                // Someone in the back office all day is not one of the people needed.
                guard choice.shift != nil, !choice.isOffice else { continue }
                if choice.coversGoods { result.goods += 1 }
                let keys = people[p].workDetails.hasKeys ? 1 : 0
                result.people += 1
                if choice.opens { result.openers += 1; result.openKeys += keys }
                if choice.closes { result.closers += 1; result.closeKeys += keys }
            }
            return result
        }

        private var hasLeads: Bool { people.contains { $0.role?.leadsShop == true } }

        private func dayCost(_ d: Int) -> Double {
            guard !days[d].isHoliday else { return 0 }
            let need = days[d].need, have = count(d)
            var cost = 1000 * max(0, need.people - have.people) + 6 * max(0, have.people - need.people)
            cost += 800 * max(0, need.openers - have.openers) + 800 * max(0, need.closers - have.closers)
            if days[d].needsGoods { cost += 900 * max(0, settings.goodsIn.people - have.goods) }
            // Wanted where possible, so it gives way to having enough people.
            if hasLeads, have.leads == 0 { cost += 500 }
            if hasKeyHolders { cost += (have.openKeys == 0 ? 900 : 0) + (have.closeKeys == 0 ? 900 : 0) }
            return Double(cost)
        }

        private func personCost(_ p: Int) -> Double {
            let work = people[p].workDetails
            var cost = 0.0
            var run = runBefore[p], last = -2, side = sideBefore[p]
            if run > 0 { last = -1 }
            var saturdays = 0, freeSaturdays = 0
            var worked = [Int](repeating: 0, count: weekKeys.count)
            var paid = [Int](repeating: 0, count: weekKeys.count)
            var holidays = [Int](repeating: 0, count: weekKeys.count)
            var daysIn = [Int](repeating: 0, count: weekKeys.count)
            var early = [Int](repeating: 0, count: weekKeys.count)
            var late = [Int](repeating: 0, count: weekKeys.count)
            var offices = [Int](repeating: 0, count: weekKeys.count)
            for (d, day) in days.enumerated() {
                let cell = cells[p][d], choice = choices[p][cell.choice]
                if cell.absence != nil { paid[day.week] += 1 } else if day.isHoliday { holidays[day.week] += 1 }
                if day.weekday == 5, !day.isHoliday {
                    if choice.shift == nil { freeSaturdays += 1 } else { saturdays += 1 }
                }
                guard choice.shift != nil else { continue }
                // Seven days a week apart, so a free Sunday ends a run.
                let follows = last == day.number - 1
                run = follows ? run + 1 : 1
                if run > 5 { cost += 1000 }
                // A late day and then an early one is the thing to avoid.
                if follows, side == 1, choice.side == -1 { cost += 60 }
                (last, side) = (day.number, choice.side)
                worked[day.week] += choice.minutes
                daysIn[day.week] += 1
                if choice.side == -1 { early[day.week] += 1 }
                if choice.side == 1 { late[day.week] += 1 }
                if choice.isOffice { offices[day.week] += 1 }
                if choice.isShort { cost += work.contract == .fullTime ? 30 : 6 }
                // The goods in team is best there when a delivery comes.
                if people[p].goodsIn == true, day.needsGoods, !choice.coversGoods { cost += 80 }
                if cell.wish { cost += 70 }
            }
            func hoursCost(_ difference: Int) -> Double {
                let hours = Double(abs(difference)) / 60
                return 6 * hours * hours + 12 * hours
            }
            // What was carried in is worked off over the month, a few hours a week at most.
            if work.contract == .temp {
                cost += hoursCost(worked.reduce(0, +) - work.minutes + carried[p])
            }
            for week in weekKeys.indices {
                // Weekly and week by week: a whole week of one kind of shift is best.
                cost += 14 * Double(min(early[week], late[week]))
                cost += 400 * Double(max(0, daysIn[week] + min(paid[week], work.daysPerWeek) - work.daysPerWeek))
                if choices[p].contains(where: \.isOffice) { cost += 250 * Double(abs(offices[week] - work.officeDays)) }
                guard work.contract != .temp else { continue }
                let off = max(-240, min(240, carried[p] / max(1, weekKeys.count)))
                let credit = min(paid[week], work.daysPerWeek) * work.minutes / max(1, work.daysPerWeek)
                    + holidays[week] * work.minutes / max(1, settings.openDays.count)
                cost += hoursCost(worked[week] + credit - work.minutes + off)
            }
            if work.contract == .fullTime, settings.openDays.contains(5), freeSaturdays == 0, saturdays > 0 { cost += 700 }
            cost += 2 * Double(saturdays * saturdays)
            return cost
        }

        // MARK: Search

        mutating func improve<R: RandomNumberGenerator>(rounds: Int, _ random: inout R) {
            let open = people.indices.map { p in days.indices.filter { !cells[p][$0].isFixed } }
            let movable = people.indices.filter { !open[$0].isEmpty && choices[$0].count > 1 }
            guard !movable.isEmpty else { return }
            var day = days.indices.map(dayCost), person = people.indices.map(personCost)
            var total = day.reduce(0, +) + person.reduce(0, +)
            var best = total, bestCells = cells
            let start = 400.0, end = 1.0
            var temperature = start
            let cooling = pow(end / start, 1 / Double(max(1, rounds)))

            for _ in 0..<rounds {
                temperature *= cooling
                let p = movable.randomElement(using: &random)!
                let d = open[p].randomElement(using: &random)!
                var changes = [(p: p, d: d, choice: cells[p][d].choice)]
                switch Int.random(in: 0..<10, using: &random) {
                case 0..<5:
                    changes[0].choice = Int.random(in: 0..<choices[p].count, using: &random)
                case 5..<8:
                    // Move a day to another one of the same week, or trade two days.
                    guard let other = open[p].filter({ days[$0].week == days[d].week && $0 != d }).randomElement(using: &random)
                    else { continue }
                    changes[0].choice = cells[p][other].choice
                    changes.append((p, other, cells[p][d].choice))
                default:
                    // Two people trade what they do that day.
                    let q = movable.randomElement(using: &random)!
                    guard q != p, !cells[q][d].isFixed,
                          let mine = choices[p].firstIndex(where: { $0.shift == choices[q][cells[q][d].choice].shift }),
                          let theirs = choices[q].firstIndex(where: { $0.shift == choices[p][cells[p][d].choice].shift })
                    else { continue }
                    changes[0].choice = mine
                    changes.append((q, d, theirs))
                }
                if changes.allSatisfy({ cells[$0.p][$0.d].choice == $0.choice }) { continue }
                let before = changes.map { cells[$0.p][$0.d].choice }
                for change in changes { cells[change.p][change.d].choice = change.choice }
                var newDays: [Int: Double] = [:], newPeople: [Int: Double] = [:]
                for change in changes {
                    if newDays[change.d] == nil { newDays[change.d] = dayCost(change.d) }
                    if newPeople[change.p] == nil { newPeople[change.p] = personCost(change.p) }
                }
                let difference = newDays.reduce(0) { $0 + $1.value - day[$1.key] }
                    + newPeople.reduce(0) { $0 + $1.value - person[$1.key] }
                if difference <= 0 || Double.random(in: 0..<1, using: &random) < exp(-difference / temperature) {
                    total += difference
                    for (key, value) in newDays { day[key] = value }
                    for (key, value) in newPeople { person[key] = value }
                    if total < best - 0.5 { (best, bestCells) = (total, cells) }
                } else {
                    for (change, old) in zip(changes, before) { cells[change.p][change.d].choice = old }
                }
            }
            cells = bestCells
        }

        // MARK: Result

        func result() -> RotaResult {
            var weeks: [String: WeekRota] = [:]
            for (week, key) in weekKeys.enumerated() {
                var rota = rotas[key] ?? WeekRota()
                for (d, day) in days.enumerated() where day.week == week && day.key >= today {
                    for p in people.indices {
                        if let absence = cells[p][d].absence {
                            rota.set(absence, people[p].id, day.weekday)
                        } else {
                            rota.set(choices[p][cells[p][d].choice].shift, people[p].id, day.weekday)
                        }
                    }
                }
                weeks[key] = rota
            }
            return RotaResult(weeks: weeks, hours: people.indices.map(hours), problems: problems())
        }

        private func problems() -> [String] {
            var result: [String] = []
            if !hasKeyHolders, !people.isEmpty { result.append(tr("Nobody is marked as having keys, so opening and closing are not checked for them.")) }
            func date(_ day: Day) -> String {
                let parts = day.key.split(separator: "-")
                return "\(tr(dayNames[day.weekday])) \(parts[2]).\(parts[1])."
            }
            for (d, day) in days.enumerated() where !day.isHoliday {
                let have = count(d)
                var missing: [String] = []
                if have.people < day.need.people { missing.append(tr("{} of {} people", "\(have.people)", "\(day.need.people)")) }
                if have.openers < day.need.openers { missing.append(tr("{} of {} to open", "\(have.openers)", "\(day.need.openers)")) }
                if have.closers < day.need.closers { missing.append(tr("{} of {} to close", "\(have.closers)", "\(day.need.closers)")) }
                if day.needsGoods, have.goods < settings.goodsIn.people {
                    missing.append(tr("{} of {} for goods in", "\(have.goods)", "\(settings.goodsIn.people)"))
                }
                if hasKeyHolders, have.openKeys == 0 { missing.append(tr("no key to open")) }
                if hasKeyHolders, have.closeKeys == 0 { missing.append(tr("no key to close")) }
                if hasLeads, have.leads == 0 { missing.append(tr("no manager or deputy")) }
                if !missing.isEmpty { result.append("\(date(day)): \(missing.joined(separator: ", "))") }
            }
            for p in people.indices {
                let name = people[p].name
                var run = runBefore[p], last = run > 0 ? -1 : -2, side = sideBefore[p]
                var saturdays = 0, freeSaturdays = 0, turns = 0, tooLong = false
                var wished: [String] = []
                for (d, day) in days.enumerated() {
                    let choice = choices[p][cells[p][d].choice]
                    if day.weekday == 5, !day.isHoliday {
                        if choice.shift == nil { freeSaturdays += 1 } else { saturdays += 1 }
                    }
                    guard choice.shift != nil else { continue }
                    let follows = last == day.number - 1
                    run = follows ? run + 1 : 1
                    if run > 5 { tooLong = true }
                    if follows, side == 1, choice.side == -1 { turns += 1 }
                    (last, side) = (day.number, choice.side)
                    if cells[p][d].wish { wished.append(date(day)) }
                }
                if tooLong { result.append(tr("{} works more than 5 days in a row.", name)) }
                if people[p].workDetails.contract == .fullTime, freeSaturdays == 0, saturdays > 0 {
                    result.append(tr("{} has no Saturday off.", name))
                }
                if turns > 0 { result.append(tr("{} has an early shift after a late one: {}×", name, "\(turns)")) }
                if !wished.isEmpty { result.append(tr("{} wished to be off: {}", name, wished.joined(separator: ", "))) }
            }
            return result
        }
    }
}
