import Foundation

/// Repeatable random numbers, so tests get the same plan every time.
struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// Shares out tasks, breaks and customer time for a week.
///
/// It builds a valid plan, then makes many small random changes (simulated annealing).
/// Changes that make the week fairer are kept. `history` holds earlier weeks, so
/// someone who had the worse breaks last week is favoured this week.
struct Planner {
    let settings: Settings
    let people: [Person]
    let rota: WeekRota
    let history: [DayPlan]

    static func plan(settings: Settings, people: [Person], rota: WeekRota,
                     history: [DayPlan] = [], seed: UInt64 = .random(in: 0 ... .max),
                     rounds: Int = 250_000) -> WeekPlan {
        let planner = Planner(settings: settings, people: people, rota: rota, history: history)
        var random = SeededRandom(seed: seed)
        return planner.run(rounds: rounds, random: &random)
    }

    // MARK: Working state

    private static let away: UInt8 = 0, free: UInt8 = 1, customers: UInt8 = 2, pause: UInt8 = 3, task: UInt8 = 4

    private struct Worker {
        var person: Person
        var kind: ShiftKind
        var hours: TimeSpan
        var slots: Range<Int>
        var slotState: [UInt8]
        var breakStart: Int?
        var breakLength: Int

        /// Twice the distance from the shift's middle, in slots, to stay in whole numbers.
        func doubledOffset(_ start: Int) -> Int {
            (2 * start + breakLength) - (slots.lowerBound + slots.upperBound)
        }
    }

    private struct Day {
        var index: Int
        var workers: [Worker]
        var need: [Int]
        var officeNeed: [Int]
        /// The worker for each of `settings.tasks`.
        var taskWorker: [Int?]
    }

    /// Per-person sums that fairness is judged on.
    private struct Tally {
        var worked = 0.0, customers = 0.0, breaks = 0.0, middle = 0.0, offset = 0.0
        var tasks: [Double]
        /// Tasks this person would have done if every eligible colleague took an equal share.
        var fairTasks: [Double]
    }

    private func slotRange(_ span: TimeSpan) -> Range<Int> {
        let low = min(max(0, span.start / slotMinutes), slotsPerDay)
        let high = min(max(low, (span.end + slotMinutes - 1) / slotMinutes), slotsPerDay)
        return low..<high
    }

    private func needs(_ times: [StaffedTime]) -> [Int] {
        var result = [Int](repeating: 0, count: slotsPerDay)
        for time in times { for slot in slotRange(time.span) { result[slot] += time.people } }
        return result
    }

    // MARK: Run

    private func run<R: RandomNumberGenerator>(rounds: Int, random: inout R) -> WeekPlan {
        var days = rota.days.keys.sorted()
            .filter { settings.openDays.contains($0) }
            .map { startingDay($0, &random) }
            .filter { !$0.workers.isEmpty }
        let ids = people.map(\.id)
        let base = historyTally(ids)

        var dayCosts = days.map(dayCost)
        var tallies = days.map { tally($0, ids) }
        var daySum = dayCosts.reduce(0, +)
        var cost = daySum + fairness(base, tallies)
        var best = days, bestCost = cost

        if !days.isEmpty {
            for round in 0..<rounds {
                let heat = 40 * pow(0.005, Double(round) / Double(rounds))
                let d = Int.random(in: 0..<days.count, using: &random)
                var changed = days[d]
                guard change(&changed, &random) else { continue }
                let oldTally = tallies[d]
                let newDayCost = dayCost(changed)
                tallies[d] = tally(changed, ids)
                let newDaySum = daySum - dayCosts[d] + newDayCost
                let total = newDaySum + fairness(base, tallies)
                if total <= cost || Double.random(in: 0..<1, using: &random) < exp((cost - total) / heat) {
                    days[d] = changed
                    dayCosts[d] = newDayCost
                    daySum = newDaySum
                    cost = total
                    if cost < bestCost - 1e-9 { best = days; bestCost = cost }
                } else {
                    tallies[d] = oldTally
                }
            }
        }
        return WeekPlan(days: best.map(finished), rota: rota, settings: settings)
    }

    private func startingDay<R: RandomNumberGenerator>(_ index: Int, _ random: inout R) -> Day {
        var workers: [Worker] = []
        for person in people {
            guard let shift = rota.shift(person.id, index) else { continue }
            let hours = settings.hours(shift)
            let slots = slotRange(hours)
            guard !slots.isEmpty else { continue }
            var state = [UInt8](repeating: Self.away, count: slotsPerDay)
            for slot in slots { state[slot] = Self.free }
            let wantsBreak = settings.breakMinutes > 0 && hours.minutes >= settings.breakFromShiftMinutes
            let length = wantsBreak ? (settings.breakMinutes + slotMinutes - 1) / slotMinutes : 0
            workers.append(Worker(person: person, kind: shift.kind, hours: hours, slots: slots,
                                  slotState: state, breakStart: nil, breakLength: length))
        }
        var day = Day(index: index, workers: workers, need: needs(settings.customerTimes),
                      officeNeed: needs(settings.backOfficeTimes),
                      taskWorker: Array(repeating: nil, count: settings.tasks.count))

        // Tasks first: they have fixed times. Give each to whoever has the fewest so far today.
        var given = [Int](repeating: 0, count: workers.count)
        for (t, item) in settings.tasks.enumerated() {
            let slots = slotRange(item.span)
            guard !slots.isEmpty else { continue }
            let able = workers.indices.filter { w in
                workers[w].kind == item.kind && slots.allSatisfy { day.workers[w].slotState[$0] == Self.free }
            }.shuffled(using: &random)
            guard let w = able.min(by: { given[$0] < given[$1] }) else { continue }
            for slot in slots { day.workers[w].slotState[slot] = Self.task }
            day.taskWorker[t] = w
            given[w] += 1
        }
        // Then breaks, as near the middle as the day allows.
        for w in workers.indices.shuffled(using: &random) where workers[w].breakLength > 0 {
            let options = breakOptions(day.workers[w])
            let start = options.min { a, b in
                breakScore(day, w, a) < breakScore(day, w, b)
            }
            guard let start else { continue }
            for slot in start..<(start + workers[w].breakLength) { day.workers[w].slotState[slot] = Self.pause }
            day.workers[w].breakStart = start
        }
        for slot in 0..<slotsPerDay { fill(&day, slot, &random) }
        return day
    }

    private func breakScore(_ day: Day, _ w: Int, _ start: Int) -> Int {
        let clash = (start..<(start + day.workers[w].breakLength)).reduce(0) { sum, slot in
            let others = day.workers.filter { $0.slotState[slot] == Self.pause }.count
            return sum + max(0, others + 1 - settings.peopleOnBreakAtOnce)
        }
        return clash * 1000 + abs(day.workers[w].doubledOffset(start))
    }

    /// Break starts that avoid tasks and leave some work on either side.
    private func breakOptions(_ worker: Worker) -> [Int] {
        let length = worker.breakLength
        let margin = max(1, worker.slots.count / 5)
        let low = worker.slots.lowerBound + margin, high = worker.slots.upperBound - margin - length
        guard length > 0, low <= high else { return [] }
        return (low...high).filter { start in
            (start..<(start + length)).allSatisfy { worker.slotState[$0] != Self.task }
        }
    }

    /// Adds free people to customers until the slot has enough.
    private func fill<R: RandomNumberGenerator>(_ day: inout Day, _ slot: Int, _ random: inout R) {
        var missing = day.need[slot] - day.workers.filter { $0.slotState[slot] == Self.customers }.count
        while missing > 0 {
            let able = day.workers.indices.filter { day.workers[$0].slotState[slot] == Self.free }
            guard !able.isEmpty else { return }
            // Prefer someone already with customers just before or after.
            let near = able.filter { w in
                (slot > 0 && day.workers[w].slotState[slot - 1] == Self.customers)
                    || (slot + 1 < slotsPerDay && day.workers[w].slotState[slot + 1] == Self.customers)
            }
            let w = (near.isEmpty ? able : near).randomElement(using: &random)!
            day.workers[w].slotState[slot] = Self.customers
            missing -= 1
        }
    }

    // MARK: Small changes

    private func change<R: RandomNumberGenerator>(_ day: inout Day, _ random: inout R) -> Bool {
        switch Int.random(in: 0..<20, using: &random) {
        case 0..<14: return handOver(&day, &random)
        case 14..<17: return moveBreak(&day, &random)
        case 17: return swapBreaks(&day, &random)
        default: return moveTask(&day, &random)
        }
    }

    /// Passes a stretch of customer time from one person to another.
    private func handOver<R: RandomNumberGenerator>(_ day: inout Day, _ random: inout R) -> Bool {
        guard day.workers.count > 1 else { return false }
        let from = Int.random(in: 0..<day.workers.count, using: &random)
        var to = Int.random(in: 0..<(day.workers.count - 1), using: &random)
        if to >= from { to += 1 }
        var start = Int.random(in: day.workers[from].slots, using: &random)
        var length = Int.random(in: 1...12, using: &random)
        // Mostly move whole half hours.
        if Int.random(in: 0..<5, using: &random) > 0 {
            start -= start % 2
            length += length % 2
        }
        var moved = false
        for slot in start..<min(slotsPerDay, start + length)
        where day.workers[from].slotState[slot] == Self.customers && day.workers[to].slotState[slot] == Self.free {
            day.workers[from].slotState[slot] = Self.free
            day.workers[to].slotState[slot] = Self.customers
            moved = true
        }
        return moved
    }

    private func place<R: RandomNumberGenerator>(_ day: inout Day, breakOf w: Int, at start: Int, _ random: inout R) {
        let length = day.workers[w].breakLength
        if let old = day.workers[w].breakStart {
            for slot in old..<(old + length) { day.workers[w].slotState[slot] = Self.free }
        }
        for slot in start..<(start + length) { day.workers[w].slotState[slot] = Self.pause }
        if let old = day.workers[w].breakStart {
            for slot in old..<(old + length) { fill(&day, slot, &random) }
        }
        day.workers[w].breakStart = start
        for slot in start..<(start + length) { fill(&day, slot, &random) }
    }

    private func moveBreak<R: RandomNumberGenerator>(_ day: inout Day, _ random: inout R) -> Bool {
        let w = Int.random(in: 0..<day.workers.count, using: &random)
        guard let start = breakOptions(day.workers[w]).randomElement(using: &random),
              start != day.workers[w].breakStart else { return false }
        place(&day, breakOf: w, at: start, &random)
        return true
    }

    /// Two people trade how early or late their breaks are.
    private func swapBreaks<R: RandomNumberGenerator>(_ day: inout Day, _ random: inout R) -> Bool {
        let pair = Array(day.workers.indices.shuffled(using: &random).prefix(2))
        guard pair.count == 2,
              let a = day.workers[pair[0]].breakStart, let b = day.workers[pair[1]].breakStart else { return false }
        let first = day.workers[pair[0]], second = day.workers[pair[1]]
        let shift = (second.doubledOffset(b) - first.doubledOffset(a)) / 2
        guard shift != 0, breakOptions(first).contains(a + shift),
              breakOptions(second).contains(b - shift) else { return false }
        place(&day, breakOf: pair[0], at: a + shift, &random)
        place(&day, breakOf: pair[1], at: b - shift, &random)
        return true
    }

    /// Gives a task to someone else, or swaps two people's tasks.
    private func moveTask<R: RandomNumberGenerator>(_ day: inout Day, _ random: inout R) -> Bool {
        guard let t = settings.tasks.indices.randomElement(using: &random) else { return false }
        let able = day.workers.indices.filter { day.workers[$0].kind == settings.tasks[t].kind }
        guard let to = able.randomElement(using: &random), to != day.taskWorker[t] else { return false }
        let from = day.taskWorker[t]
        var touched = Set(slotRange(settings.tasks[t].span))
        clear(&day, t)
        // Half of the time, hand one of the other person's tasks back in exchange.
        let theirs = settings.tasks.indices.filter { day.taskWorker[$0] == to }
        if let from, let back = theirs.randomElement(using: &random), Bool.random(using: &random) {
            touched.formUnion(slotRange(settings.tasks[back].span))
            clear(&day, back)
            guard give(&day, back, to: from) else { return false }
        }
        guard give(&day, t, to: to) else { return false }
        for slot in touched.sorted() { fill(&day, slot, &random) }
        return true
    }

    private func clear(_ day: inout Day, _ t: Int) {
        guard let w = day.taskWorker[t] else { return }
        for slot in slotRange(settings.tasks[t].span) { day.workers[w].slotState[slot] = Self.free }
        day.taskWorker[t] = nil
    }

    private func give(_ day: inout Day, _ t: Int, to w: Int) -> Bool {
        let slots = slotRange(settings.tasks[t].span)
        let open = slots.allSatisfy {
            day.workers[w].slotState[$0] == Self.free || day.workers[w].slotState[$0] == Self.customers
        }
        guard open, !slots.isEmpty else { return false }
        for slot in slots { day.workers[w].slotState[slot] = Self.task }
        day.taskWorker[t] = w
        return true
    }

    // MARK: Judging a plan (lower is better)

    /// Problems inside one day: gaps in cover first, then choppy or lopsided days.
    private func dayCost(_ day: Day) -> Double {
        var cost = 0.0
        for slot in 0..<slotsPerDay {
            var serving = 0, resting = 0, office = 0
            for worker in day.workers {
                switch worker.slotState[slot] {
                case Self.customers: serving += 1
                case Self.pause: resting += 1
                case Self.free: office += 1
                default: break
                }
            }
            cost += Double(max(0, day.need[slot] - serving)) * 400
            cost += Double(max(0, resting - settings.peopleOnBreakAtOnce)) * 300
            cost += Double(max(0, day.officeNeed[slot] - office)) * 100
        }
        let totalWorked = day.workers.reduce(0) { $0 + $1.slots.count }
        let totalServing = day.workers.reduce(0) { sum, w in sum + w.slotState.filter { $0 == Self.customers }.count }
        let share = Double(totalServing) / Double(max(1, totalWorked))
        // One task each before anyone gets a second.
        for w in day.workers.indices {
            let count = Double(day.taskWorker.filter { $0 == w }.count)
            cost += count * count * 30
        }
        for worker in day.workers {
            var serving = 0, slot = worker.slots.lowerBound
            while slot < worker.slots.upperBound {
                let state = worker.slotState[slot]
                var end = slot
                while end < worker.slots.upperBound, worker.slotState[end] == state { end += 1 }
                let length = end - slot
                if state == Self.customers {
                    serving += length
                    cost += 9
                    if length < 4 { cost += Double(4 - length) * 6 }
                    if length > 10 { cost += Double(length - 10) * 6 }
                    // Prefer changeovers on the hour or half hour.
                    if slot % 2 != 0 { cost += 10 }
                    if end % 2 != 0 { cost += 10 }
                } else if state == Self.free, length < 2 {
                    cost += 5
                }
                slot = end
            }
            let gap = Double(serving) - share * Double(worker.slots.count)
            cost += gap * gap * 0.8
            if worker.breakLength > 0 {
                if let start = worker.breakStart {
                    let offset = Double(worker.doubledOffset(start)) / 2
                    cost += offset * offset * 1.5
                    // Without this, giving nobody a middle break would count as perfectly fair.
                    if abs(offset) > 0.5 { cost += 40 }
                } else {
                    cost += 1000
                }
            }
        }
        for (t, item) in settings.tasks.enumerated() where day.taskWorker[t] == nil && !slotRange(item.span).isEmpty {
            cost += 1500
        }
        return cost
    }

    private func emptyTally() -> Tally {
        let zeros = [Double](repeating: 0, count: settings.tasks.count)
        return Tally(tasks: zeros, fairTasks: zeros)
    }

    private func tally(_ day: Day, _ ids: [UUID]) -> [Tally] {
        var result = [Tally](repeating: emptyTally(), count: ids.count)
        var staff: [ShiftKind: Double] = [:]
        for worker in day.workers { staff[worker.kind, default: 0] += 1 }
        for (w, worker) in day.workers.enumerated() {
            guard let p = ids.firstIndex(of: worker.person.id) else { continue }
            result[p].worked = Double(worker.slots.count)
            result[p].customers = Double(worker.slotState.filter { $0 == Self.customers }.count)
            if let start = worker.breakStart {
                let offset = abs(worker.doubledOffset(start))
                result[p].breaks = 1
                result[p].middle = offset <= 1 ? 1 : 0
                result[p].offset = Double(offset) / 2
            }
            for (t, item) in settings.tasks.enumerated() {
                if day.taskWorker[t] == w { result[p].tasks[t] = 1 }
                if item.kind == worker.kind, day.taskWorker[t] != nil {
                    result[p].fairTasks[t] = 1 / staff[worker.kind]!
                }
            }
        }
        return result
    }

    private func historyTally(_ ids: [UUID]) -> [Tally] {
        var result = [Tally](repeating: emptyTally(), count: ids.count)
        for day in history {
            for entry in day.people {
                guard let p = ids.firstIndex(of: entry.personID) else { continue }
                result[p].worked += Double(entry.hours.minutes) / Double(slotMinutes)
                result[p].customers += Double(entry.minutes(.customers)) / Double(slotMinutes)
                if let position = entry.breakPosition, let offset = entry.breakOffset {
                    result[p].breaks += 1
                    result[p].middle += position == .middle ? 1 : 0
                    result[p].offset += Double(abs(offset)) / Double(slotMinutes)
                }
                let sameShift = Double(day.people.filter { $0.kind == entry.kind }.count)
                for (t, item) in settings.tasks.enumerated() {
                    if entry.tasks.contains(where: { $0.taskID == item.id }) { result[p].tasks[t] += 1 }
                    if item.kind == entry.kind,
                       day.people.contains(where: { $0.tasks.contains { $0.taskID == item.id } }) {
                        result[p].fairTasks[t] += 1 / sameShift
                    }
                }
            }
        }
        return result
    }

    /// How unevenly things are shared between people over this week and the history.
    private func fairness(_ base: [Tally], _ days: [[Tally]]) -> Double {
        var cost = 0.0
        var worked = 0.0, serving = 0.0, breaks = 0.0, middle = 0.0, offset = 0.0
        var sums = base
        for day in days {
            for p in sums.indices {
                sums[p].worked += day[p].worked
                sums[p].customers += day[p].customers
                sums[p].breaks += day[p].breaks
                sums[p].middle += day[p].middle
                sums[p].offset += day[p].offset
                for t in sums[p].tasks.indices {
                    sums[p].tasks[t] += day[p].tasks[t]
                    sums[p].fairTasks[t] += day[p].fairTasks[t]
                }
            }
        }
        for sum in sums {
            worked += sum.worked; serving += sum.customers
            breaks += sum.breaks; middle += sum.middle; offset += sum.offset
        }
        for (p, sum) in sums.enumerated() {
            if worked > 0 {
                let gap = sum.customers - serving / worked * sum.worked
                cost += gap * gap * 6
            }
            if breaks > 0 {
                let middleGap = sum.middle - middle / breaks * sum.breaks
                let offsetGap = sum.offset - offset / breaks * sum.breaks
                cost += middleGap * middleGap * 40 + offsetGap * offsetGap * 2
            }
            var taskGap = 0.0
            for t in sum.tasks.indices {
                let gap = sum.tasks[t] - sum.fairTasks[t]
                cost += gap * gap * 25
                taskGap += gap
                let thisWeek = days.reduce(0) { $0 + $1[p].tasks[t] }
                if thisWeek > 1 { cost += (thisWeek - 1) * 20 }
            }
            cost += taskGap * taskGap * 15
        }
        return cost
    }

    // MARK: Result

    private func finished(_ day: Day) -> DayPlan {
        let entries = day.workers.enumerated().map { w, worker -> PersonDay in
            var blocks: [Block] = []
            for (t, item) in settings.tasks.enumerated() where day.taskWorker[t] == w {
                let slots = slotRange(item.span)
                blocks.append(Block(activity: .task, span: span(slots), label: item.name, taskID: item.id))
            }
            var slot = worker.slots.lowerBound
            while slot < worker.slots.upperBound {
                let state = worker.slotState[slot]
                var end = slot
                while end < worker.slots.upperBound, worker.slotState[end] == state { end += 1 }
                switch state {
                case Self.customers: blocks.append(Block(activity: .customers, span: span(slot..<end)))
                case Self.pause: blocks.append(Block(activity: .breakTime, span: span(slot..<end)))
                case Self.free: blocks.append(Block(activity: .backOffice, span: span(slot..<end)))
                default: break
                }
                slot = end
            }
            blocks.sort { $0.span.start < $1.span.start }
            return PersonDay(personID: worker.person.id, name: worker.person.name, kind: worker.kind,
                             hours: worker.hours, blocks: blocks)
        }
        let order = entries.enumerated().sorted {
            ($0.element.hours.start, $0.element.hours.end, $0.offset) < ($1.element.hours.start, $1.element.hours.end, $1.offset)
        }.map(\.element)
        return DayPlan(day: day.index, people: order, problems: problems(day))
    }

    private func span(_ slots: Range<Int>) -> TimeSpan {
        TimeSpan(start: slots.lowerBound * slotMinutes, end: slots.upperBound * slotMinutes)
    }

    private func problems(_ day: Day) -> [String] {
        func count(_ state: UInt8, _ slot: Int) -> Int { day.workers.filter { $0.slotState[slot] == state }.count }
        func stretches(_ bad: (Int) -> Bool) -> String? {
            var found: [String] = [], slot = 0
            while slot < slotsPerDay {
                guard bad(slot) else { slot += 1; continue }
                var end = slot
                while end < slotsPerDay, bad(end) { end += 1 }
                found.append(span(slot..<end).text)
                slot = end
            }
            return found.isEmpty ? nil : found.joined(separator: ", ")
        }
        var result: [String] = []
        if let text = stretches({ count(Self.customers, $0) < day.need[$0] }) {
            result.append("Too few people for customers: \(text)")
        }
        if let text = stretches({ count(Self.free, $0) < day.officeNeed[$0] }) {
            result.append("Too few people in the back office: \(text)")
        }
        if let text = stretches({ count(Self.pause, $0) > settings.peopleOnBreakAtOnce }) {
            result.append("Too many people on break: \(text)")
        }
        for worker in day.workers where worker.breakLength > 0 && worker.breakStart == nil {
            result.append("No room for a break: \(worker.person.name)")
        }
        for (t, item) in settings.tasks.enumerated() where day.taskWorker[t] == nil {
            result.append("Nobody free for \(item.name) at \(clock(item.start))")
        }
        return result
    }
}
