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
///
/// Customer time comes in turns of one hour, and nobody has two turns in a row.
/// People with a set weekly amount of back office time get that amount; what is left of
/// their day is flexible. Breaks and their back office time overlap as little as possible.
/// Back office time never begins before a set time, and goes where most people are left at work.
struct Planner {
    let settings: Settings
    let people: [Person]
    let rota: WeekRota
    let history: [DayPlan]

    /// Works out several plans side by side and keeps the best, so that no plan depends on luck.
    static func plan(settings: Settings, people: [Person], rota: WeekRota,
                     history: [DayPlan] = [], seed: UInt64 = .random(in: 1...UInt64.max),
                     rounds: Int = 220_000, attempts: Int = 4) -> WeekPlan {
        let planner = Planner(settings: settings, people: people, rota: rota, history: history)
        let lock = NSLock()
        var results: [(cost: Double, attempt: Int, plan: WeekPlan)] = []
        DispatchQueue.concurrentPerform(iterations: attempts) { attempt in
            var random = SeededRandom(seed: seed &+ UInt64(attempt) &* 0xD1B5_4A32_D192_ED03)
            let (plan, cost) = planner.run(rounds: rounds, random: &random)
            lock.lock()
            results.append((cost, attempt, plan))
            lock.unlock()
        }
        return results.min { ($0.cost, $0.attempt) < ($1.cost, $1.attempt) }!.plan
    }

    // MARK: Working state

    private static let away: UInt8 = 0, free: UInt8 = 1, customers: UInt8 = 2, pause: UInt8 = 3, task: UInt8 = 4
    /// Back office time of someone with a set amount. For everyone else it is simply `free`.
    private static let office: UInt8 = 5
    private static let turnSlots = 60 / slotMinutes

    private struct Worker {
        var person: Person
        var kind: ShiftID
        var hours: TimeSpan
        var slots: Range<Int>
        var slotState: [UInt8]
        var breakStart: Int?
        var breakLength: Int
        /// Back office time is a set amount, not simply whatever is left over.
        var limitsOffice: Bool

        /// Twice the distance from the shift's middle, in slots, to stay in whole numbers.
        func doubledOffset(_ start: Int) -> Int {
            (2 * start + breakLength) - (slots.lowerBound + slots.upperBound)
        }
    }

    /// One hour with customers. Shorter only where customer times don't divide into whole hours.
    private struct Turn {
        var slots: Range<Int>
        var people: Int
        var servers: [Int] = []
    }

    private struct Day {
        var index: Int
        var workers: [Worker]
        var turns: [Turn]
        var officeNeed: [Int]
        /// The worker for each of `settings.tasks`.
        var taskWorker: [Int?]
        /// The slots set aside for each task. Empty for tasks that take no time.
        var taskSlots: [Range<Int>]
    }

    /// Per-person sums that fairness is judged on.
    private struct Tally {
        var worked = 0.0, customers = 0.0, office = 0.0, breaks = 0.0, middle = 0.0, offset = 0.0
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

    private func turns() -> [Turn] {
        settings.customerTimes.flatMap { time -> [Turn] in
            let all = slotRange(time.span)
            return stride(from: all.lowerBound, to: all.upperBound, by: Self.turnSlots).map {
                Turn(slots: $0..<min(all.upperBound, $0 + Self.turnSlots), people: time.people)
            }
        }
    }

    /// The first slot that back office time can use.
    private var officeFrom: Int { (settings.backOfficeFrom + slotMinutes - 1) / slotMinutes }

    /// Someone without a set amount does back office whenever they have nothing else on.
    private func isOffice(_ worker: Worker, _ slot: Int) -> Bool {
        worker.slotState[slot] == Self.office
            || (!worker.limitsOffice && worker.slotState[slot] == Self.free && slot >= officeFrom)
    }

    // MARK: Run

    private func run<R: RandomNumberGenerator>(rounds: Int, random: inout R) -> (WeekPlan, Double) {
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
                // Most steps change one day. Some move back office time from one day to another.
                var changed: [(d: Int, day: Day, cost: Double)] = []
                if settings.limitsBackOffice, days.count > 1, round % 6 == 0 {
                    for (d, day) in moveOfficeBetweenDays(days, &random) { changed.append((d, day, 0)) }
                    if changed.isEmpty { continue }
                } else {
                    let d = Int.random(in: 0..<days.count, using: &random)
                    var day = days[d]
                    guard change(&day, &random) else { continue }
                    changed.append((d, day, 0))
                }
                var newDaySum = daySum
                let oldTallies = changed.map { tallies[$0.d] }
                for index in changed.indices {
                    let d = changed[index].d
                    changed[index].cost = dayCost(changed[index].day)
                    newDaySum += changed[index].cost - dayCosts[d]
                    tallies[d] = tally(changed[index].day, ids)
                }
                let total = newDaySum + fairness(base, tallies)
                if total <= cost || Double.random(in: 0..<1, using: &random) < exp((cost - total) / heat) {
                    for item in changed {
                        days[item.d] = item.day
                        dayCosts[item.d] = item.cost
                    }
                    daySum = newDaySum
                    cost = total
                    if cost < bestCost - 1e-9 { best = days; bestCost = cost }
                } else {
                    for (item, old) in zip(changed, oldTallies) { tallies[item.d] = old }
                }
            }
        }
        return (WeekPlan(days: best.map(finished), rota: rota, settings: settings), bestCost)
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
                                  slotState: state, breakStart: nil, breakLength: length,
                                  limitsOffice: settings.backOfficeWeek(person.id) != nil))
        }
        var day = Day(index: index, workers: workers, turns: turns(),
                      officeNeed: needs(settings.backOfficeTimes).enumerated().map { $0.offset < officeFrom ? 0 : $0.element },
                      taskWorker: Array(repeating: nil, count: settings.tasks.count),
                      taskSlots: Array(repeating: 0..<0, count: settings.tasks.count))

        // Tasks with a fixed time go first, each to whoever has the fewest so far today.
        var given = [Int](repeating: 0, count: workers.count)
        func place(_ t: Int) {
            let able = workers.indices.filter { settings.tasks[t].suits(workers[$0].kind) }
                .shuffled(using: &random)
                .sorted { given[$0] < given[$1] }
            for w in able where give(&day, t, to: w, &random) {
                given[w] += 1
                return
            }
        }
        for t in settings.tasks.indices where settings.tasks[t].start != nil { place(t) }
        // Then breaks, as near the middle as the day allows.
        for w in workers.indices.shuffled(using: &random) where workers[w].breakLength > 0 {
            let options = breakOptions(day, w)
            let start = options.min { a, b in
                breakScore(day, w, a) < breakScore(day, w, b)
            }
            guard let start else { continue }
            for slot in start..<(start + workers[w].breakLength) { day.workers[w].slotState[slot] = Self.pause }
            day.workers[w].breakStart = start
        }
        for t in settings.tasks.indices where settings.tasks[t].start == nil { place(t) }
        fillTurns(&day, &random)
        return day
    }

    private func breakScore(_ day: Day, _ w: Int, _ start: Int) -> Int {
        let clash = (start..<(start + day.workers[w].breakLength)).reduce(0) { sum, slot in
            let others = day.workers.filter { $0.slotState[slot] == Self.pause }.count
            return sum + max(0, others + 1 - settings.peopleOnBreakAtOnce)
        }
        return clash * 1000 + abs(day.workers[w].doubledOffset(start))
    }

    /// The slot of a task that has a start but takes no time. Its person must be there and not on a break.
    private func moment(_ t: Int) -> Int? {
        guard settings.tasks[t].minutes == nil else { return nil }
        return settings.tasks[t].start.map { $0 / slotMinutes }
    }

    /// Break starts that avoid tasks and leave some work on either side.
    /// Break times within an hour of the shift's middle, or any that fit if there are none.
    private func breakOptions(_ day: Day, _ w: Int) -> [Int] {
        let all = allBreakOptions(day, w)
        let near = all.filter { abs(day.workers[w].doubledOffset($0)) <= 2 * 60 / slotMinutes }
        return near.isEmpty ? all : near
    }

    private func allBreakOptions(_ day: Day, _ w: Int) -> [Int] {
        let worker = day.workers[w]
        let length = worker.breakLength
        let margin = max(1, worker.slots.count / 5)
        let low = worker.slots.lowerBound + margin, high = worker.slots.upperBound - margin - length
        guard length > 0, low <= high else { return [] }
        let moments = settings.tasks.indices.filter { day.taskWorker[$0] == w }.compactMap { moment($0) }
        return (low...high).filter { start in
            (start..<(start + length)).allSatisfy { worker.slotState[$0] != Self.task && !moments.contains($0) }
        }
    }

    /// Whether someone is there and free for a turn, without another turn just before or after it.
    private func canServe(_ day: Day, _ w: Int, _ t: Int) -> Bool {
        let slots = day.turns[t].slots
        return slots.allSatisfy { day.workers[w].slotState[$0] == Self.free }
            && !day.turns.contains {
                $0.servers.contains(w) && $0.slots.lowerBound <= slots.upperBound && $0.slots.upperBound >= slots.lowerBound
            }
    }

    private func serve(_ day: inout Day, _ w: Int, _ t: Int) {
        for slot in day.turns[t].slots { day.workers[w].slotState[slot] = Self.customers }
        day.turns[t].servers.append(w)
    }

    private func stopServing(_ day: inout Day, _ w: Int, _ t: Int) {
        for slot in day.turns[t].slots { day.workers[w].slotState[slot] = Self.free }
        day.turns[t].servers.removeAll { $0 == w }
    }

    /// Takes someone off any turn that touches these slots.
    private func release<S: Sequence>(_ day: inout Day, _ w: Int, _ slots: S) where S.Element == Int {
        for slot in slots where day.workers[w].slotState[slot] == Self.customers {
            for t in day.turns.indices where day.turns[t].slots.contains(slot) && day.turns[t].servers.contains(w) {
                stopServing(&day, w, t)
            }
        }
    }

    /// Finds people for turns that are short of them, as far as anyone can take one.
    private func fillTurns<R: RandomNumberGenerator>(_ day: inout Day, _ random: inout R) {
        for t in day.turns.indices {
            while day.turns[t].servers.count < day.turns[t].people {
                let able = day.workers.indices.filter { canServe(day, $0, t) }
                guard let w = able.randomElement(using: &random) else { break }
                serve(&day, w, t)
            }
        }
    }

    // MARK: Small changes

    private func change<R: RandomNumberGenerator>(_ day: inout Day, _ random: inout R) -> Bool {
        if settings.limitsBackOffice, Int.random(in: 0..<2, using: &random) == 0 { return changeOffice(&day, &random) }
        let done: Bool
        switch Int.random(in: 0..<20, using: &random) {
        case 0..<14: done = handOver(&day, &random)
        case 14..<17: done = moveBreak(&day, &random)
        case 17: done = swapBreaks(&day, &random)
        default: done = moveTask(&day, &random)
        }
        if done { fillTurns(&day, &random) }
        return done
    }

    /// Adds, removes or moves a stretch of someone's set back office time.
    private func changeOffice<R: RandomNumberGenerator>(_ day: inout Day, _ random: inout R) -> Bool {
        guard let w = day.workers.indices.filter({ day.workers[$0].limitsOffice }).randomElement(using: &random)
        else { return false }
        let length = Bool.random(using: &random) ? 2 : Int.random(in: 1...8, using: &random)
        switch Int.random(in: 0..<4, using: &random) {
        case 0: return repaint(&day, w, Self.free, Self.office, length, &random) > 0
        case 1: return repaint(&day, w, Self.office, Self.free, length, &random) > 0
        case 2:
            let moved = liftOffice(&day, w, &random)
            return moved > 0 && repaint(&day, w, Self.free, Self.office, moved, &random) == moved
        default:
            let removed = repaint(&day, w, Self.office, Self.free, length, &random)
            return removed > 0 && repaint(&day, w, Self.free, Self.office, removed, &random) > 0
        }
    }

    /// Takes away one whole stretch of back office time and returns its length.
    private func liftOffice<R: RandomNumberGenerator>(_ day: inout Day, _ w: Int, _ random: inout R) -> Int {
        let states = day.workers[w].slotState
        guard var start = states.indices.filter({ states[$0] == Self.office }).randomElement(using: &random)
        else { return 0 }
        while start > 0, states[start - 1] == Self.office { start -= 1 }
        var end = start
        while end < states.count, states[end] == Self.office {
            day.workers[w].slotState[end] = Self.free
            end += 1
        }
        return end - start
    }

    /// Moves a stretch of someone's back office time to another day they work.
    private func moveOfficeBetweenDays<R: RandomNumberGenerator>(_ days: [Day], _ random: inout R) -> [(Int, Day)] {
        let from = Int.random(in: 0..<days.count, using: &random)
        let to = Int.random(in: 0..<days.count, using: &random)
        guard from != to, let w = days[from].workers.indices.randomElement(using: &random),
              let there = days[to].workers.firstIndex(where: { $0.person.id == days[from].workers[w].person.id })
        else { return [] }
        var old = days[from], new = days[to]
        let moved = liftOffice(&old, w, &random)
        guard moved > 0, repaint(&new, there, Self.free, Self.office, moved, &random) == moved else { return [] }
        return [(from, old), (to, new)]
    }

    /// Turns up to `limit` slots in a row from one state into another, from a random place.
    private func repaint<R: RandomNumberGenerator>(_ day: inout Day, _ w: Int, _ from: UInt8, _ to: UInt8,
                                                   _ limit: Int, _ random: inout R) -> Int {
        let worker = day.workers[w]
        let first = to == Self.office ? officeFrom : 0
        guard let start = worker.slots.filter({ $0 >= first && worker.slotState[$0] == from }).randomElement(using: &random)
        else { return 0 }
        var slot = start
        while slot < min(worker.slots.upperBound, start + limit), worker.slotState[slot] == from {
            day.workers[w].slotState[slot] = to
            slot += 1
        }
        return slot - start
    }

    /// Gives someone's turn with customers to a colleague, or swaps two turns.
    private func handOver<R: RandomNumberGenerator>(_ day: inout Day, _ random: inout R) -> Bool {
        guard let t = day.turns.indices.randomElement(using: &random), !day.workers.isEmpty else { return false }
        let to = Int.random(in: 0..<day.workers.count, using: &random)
        guard !day.turns[t].servers.contains(to) else { return false }
        let from = day.turns[t].servers.randomElement(using: &random)
        if let from { stopServing(&day, from, t) }
        // Clear the way: move the colleague's back office time, and drop turns next to this one.
        let slots = day.turns[t].slots
        var office = 0
        for slot in slots where day.workers[to].slotState[slot] == Self.office {
            day.workers[to].slotState[slot] = Self.free
            office += 1
        }
        var given: [Int] = []
        for other in day.turns.indices where day.turns[other].servers.contains(to)
            && day.turns[other].slots.lowerBound <= slots.upperBound && day.turns[other].slots.upperBound >= slots.lowerBound {
            stopServing(&day, to, other)
            given.append(other)
        }
        guard canServe(day, to, t) else { return false }
        serve(&day, to, t)
        if let from {
            if given.isEmpty, Bool.random(using: &random) {
                // Swap for another of the colleague's turns.
                let theirs = day.turns.indices.filter { $0 != t && day.turns[$0].servers.contains(to) }
                if let back = theirs.randomElement(using: &random) {
                    stopServing(&day, to, back)
                    given = [back]
                }
            }
            for turn in given where canServe(day, from, turn) { serve(&day, from, turn) }
        }
        var left = office
        while left > 0 {
            let moved = repaint(&day, to, Self.free, Self.office, left, &random)
            guard moved > 0 else { break }
            left -= moved
        }
        return true
    }

    private func place<R: RandomNumberGenerator>(_ day: inout Day, breakOf w: Int, at start: Int, _ random: inout R) {
        let length = day.workers[w].breakLength
        let office = (start..<(start + length)).filter { day.workers[w].slotState[$0] == Self.office }.count
        release(&day, w, start..<(start + length))
        if let old = day.workers[w].breakStart {
            for slot in old..<(old + length) { day.workers[w].slotState[slot] = Self.free }
        }
        for slot in start..<(start + length) { day.workers[w].slotState[slot] = Self.pause }
        day.workers[w].breakStart = start
        if office > 0 { _ = repaint(&day, w, Self.free, Self.office, office, &random) }
    }

    private func moveBreak<R: RandomNumberGenerator>(_ day: inout Day, _ random: inout R) -> Bool {
        let w = Int.random(in: 0..<day.workers.count, using: &random)
        guard let start = breakOptions(day, w).randomElement(using: &random),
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
        guard shift != 0, breakOptions(day, pair[0]).contains(a + shift),
              breakOptions(day, pair[1]).contains(b - shift) else { return false }
        place(&day, breakOf: pair[0], at: a + shift, &random)
        place(&day, breakOf: pair[1], at: b - shift, &random)
        return true
    }

    /// Gives a task to someone else, or swaps two people's tasks.
    private func moveTask<R: RandomNumberGenerator>(_ day: inout Day, _ random: inout R) -> Bool {
        guard let t = settings.tasks.indices.randomElement(using: &random) else { return false }
        let able = day.workers.indices.filter { settings.tasks[t].suits(day.workers[$0].kind) }
        guard let to = able.randomElement(using: &random), to != day.taskWorker[t] || settings.tasks[t].start == nil else { return false }
        let from = day.taskWorker[t]
        clear(&day, t)
        // Half of the time, hand one of the other person's tasks back in exchange.
        let theirs = settings.tasks.indices.filter { day.taskWorker[$0] == to }
        if let from, from != to, let back = theirs.randomElement(using: &random), Bool.random(using: &random) {
            clear(&day, back)
            guard give(&day, back, to: from, &random) else { return false }
        }
        guard give(&day, t, to: to, &random) else { return false }
        return true
    }

    private func clear(_ day: inout Day, _ t: Int) {
        guard let w = day.taskWorker[t] else { return }
        for slot in day.taskSlots[t] { day.workers[w].slotState[slot] = Self.free }
        day.taskWorker[t] = nil
        day.taskSlots[t] = 0..<0
    }

    /// Gives a task to someone if it fits their day, picking a time when the task has none.
    private func give<R: RandomNumberGenerator>(_ day: inout Day, _ t: Int, to w: Int, _ random: inout R) -> Bool {
        let item = settings.tasks[t], worker = day.workers[w]
        guard item.suits(worker.kind) else { return false }
        func isOpen(_ slot: Int) -> Bool {
            [Self.free, Self.customers, Self.office].contains(worker.slotState[slot])
        }
        guard let minutes = item.minutes else {
            if let slot = moment(t), !worker.slots.contains(slot) || worker.slotState[slot] == Self.pause { return false }
            day.taskWorker[t] = w
            return true
        }
        let slots: Range<Int>
        if let start = item.start {
            slots = slotRange(TimeSpan(start: start, end: start + minutes))
        } else {
            let length = (minutes + slotMinutes - 1) / slotMinutes
            let starts = worker.slots.filter { start in
                start + length <= worker.slots.upperBound && (start..<(start + length)).allSatisfy(isOpen)
            }
            // Start on the hour or half hour where possible.
            let even = starts.filter { $0 % 2 == 0 }
            guard let start = (even.isEmpty ? starts : even).randomElement(using: &random) else { return false }
            slots = start..<(start + length)
        }
        guard !slots.isEmpty, slots.allSatisfy(isOpen) else { return false }
        let office = slots.filter { worker.slotState[$0] == Self.office }.count
        release(&day, w, slots)
        for slot in slots { day.workers[w].slotState[slot] = Self.task }
        if office > 0 { _ = repaint(&day, w, Self.free, Self.office, office, &random) }
        day.taskWorker[t] = w
        day.taskSlots[t] = slots
        return true
    }

    /// Set back office times may need more people away than the usual limit.
    private func awayLimit(_ day: Day, _ slot: Int) -> Int {
        max(settings.peopleOnBreakAtOnce, day.officeNeed[slot])
    }

    // MARK: Judging a plan (lower is better)

    /// Problems inside one day: gaps in cover first, then choppy or lopsided days.
    private func dayCost(_ day: Day) -> Double {
        var cost = 0.0
        /// The most people at work at any time back office is allowed.
        let fullHouse = (min(officeFrom, slotsPerDay)..<slotsPerDay).map { slot in
            day.workers.reduce(0) { $0 + ($1.slots.contains(slot) ? 1 : 0) }
        }.max() ?? 0
        for slot in 0..<slotsPerDay {
            var resting = 0, setOffice = 0, office = 0, atWork = 0
            for worker in day.workers where worker.slots.contains(slot) {
                atWork += 1
                switch worker.slotState[slot] {
                case Self.pause: resting += 1
                case Self.office: setOffice += 1
                // For people without a set amount, free time is back office time.
                case Self.free where !worker.limitsOffice && slot >= officeFrom: office += 1
                default: break
                }
            }
            let away = resting + setOffice
            cost += Double(away * (away - 1) / 2) * 50
            // Back office belongs where the most people are left. Capped so nobody loses their hours over it.
            cost += Double(setOffice * min(6, fullHouse - (atWork - away))) * 35
            cost += Double(max(0, away - awayLimit(day, slot))) * 350
            cost += Double(max(0, resting - settings.peopleOnBreakAtOnce)) * 300
            cost += Double(max(0, day.officeNeed[slot] - office - setOffice)) * 100
        }
        for turn in day.turns { cost += Double((turn.people - turn.servers.count) * turn.slots.count) * 400 }
        let working = day.workers.map(\.slots.count)
        let totalWorked = working.reduce(0, +)
        let totalServing = day.workers.reduce(0) { sum, w in sum + w.slotState.filter { $0 == Self.customers }.count }
        let share = Double(totalServing) / Double(max(1, totalWorked))
        // One task each before anyone gets a second.
        for w in day.workers.indices {
            let count = Double(day.taskWorker.filter { $0 == w }.count)
            cost += count * count * 30
        }
        for (w, worker) in day.workers.enumerated() {
            var serving = 0, slot = worker.slots.lowerBound
            while slot < worker.slots.upperBound {
                let state = worker.slotState[slot]
                var end = slot
                while end < worker.slots.upperBound, worker.slotState[end] == state { end += 1 }
                let length = end - slot
                if state == Self.customers {
                    serving += length
                } else if state == Self.free {
                    if length < 2 { cost += 5 }
                } else if state == Self.office {
                    // A few longer stretches of back office are more use than many short ones.
                    cost += 9 + Double(max(0, 4 - length)) * 14
                }
                slot = end
            }
            let gap = Double(serving) - share * Double(working[w])
            cost += gap * gap * 0.8
            if worker.breakLength > 0 {
                if let start = worker.breakStart {
                    let offset = Double(worker.doubledOffset(start)) / 2
                    cost += offset * offset * 1.5
                    // Without this, giving nobody a middle break would count as perfectly fair.
                    if abs(offset) > 0.5 { cost += 40 }
                    // More than an hour off is too inconvenient, even to avoid an overlap.
                    cost += max(0, abs(offset) - 4) * 400
                } else {
                    cost += 1000
                }
            }
        }
        cost += Double(day.taskWorker.filter { $0 == nil }.count) * 1500
        return cost
    }

    private func emptyTally() -> Tally {
        let zeros = [Double](repeating: 0, count: settings.tasks.count)
        return Tally(tasks: zeros, fairTasks: zeros)
    }

    private func tally(_ day: Day, _ ids: [UUID]) -> [Tally] {
        var result = [Tally](repeating: emptyTally(), count: ids.count)
        /// How many people could have been given each task.
        let able = settings.tasks.map { item in Double(day.workers.filter { item.suits($0.kind) }.count) }
        for (w, worker) in day.workers.enumerated() {
            guard let p = ids.firstIndex(of: worker.person.id) else { continue }
            result[p].worked = Double(worker.slots.count)
            result[p].office = Double(worker.slotState.filter { $0 == Self.office }.count)
            result[p].customers = Double(worker.slotState.filter { $0 == Self.customers }.count)
            if let start = worker.breakStart {
                let offset = abs(worker.doubledOffset(start))
                result[p].breaks = 1
                result[p].middle = offset <= 1 ? 1 : 0
                result[p].offset = Double(offset) / 2
            }
            for (t, item) in settings.tasks.enumerated() {
                if day.taskWorker[t] == w { result[p].tasks[t] = 1 }
                if item.suits(worker.kind), day.taskWorker[t] != nil {
                    result[p].fairTasks[t] = 1 / able[t]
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
                for (t, item) in settings.tasks.enumerated() {
                    if entry.taskIDs.contains(item.id) { result[p].tasks[t] += 1 }
                    if item.suits(entry.kind),
                       day.people.contains(where: { $0.taskIDs.contains(item.id) }) {
                        result[p].fairTasks[t] += 1 / Double(day.people.filter { item.suits($0.kind) }.count)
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
            if let target = settings.backOfficeWeek(people[p].id), days.contains(where: { $0[p].worked > 0 }) {
                let gap = days.reduce(0) { $0 + $1[p].office } - Double(target) / Double(slotMinutes)
                cost += abs(gap) * 750 + gap * gap * 2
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
            var duties: [Duty] = []
            for (t, item) in settings.tasks.enumerated() where day.taskWorker[t] == w {
                if day.taskSlots[t].isEmpty {
                    duties.append(Duty(title: item.name, taskID: item.id, start: item.start))
                } else {
                    blocks.append(Block(activity: .task, span: span(day.taskSlots[t]), label: item.name, taskID: item.id))
                }
            }
            var slot = worker.slots.lowerBound
            while slot < worker.slots.upperBound {
                let state = worker.slotState[slot]
                var end = slot
                while end < worker.slots.upperBound, worker.slotState[end] == state { end += 1 }
                switch state {
                case Self.customers: blocks.append(Block(activity: .customers, span: span(slot..<end)))
                case Self.pause: blocks.append(Block(activity: .breakTime, span: span(slot..<end)))
                case Self.office: blocks.append(Block(activity: .backOffice, span: span(slot..<end)))
                case Self.free:
                    let change = worker.limitsOffice ? end : min(end, max(slot, officeFrom))
                    if slot < change { blocks.append(Block(activity: .flexible, span: span(slot..<change))) }
                    if change < end { blocks.append(Block(activity: .backOffice, span: span(change..<end))) }
                default: break
                }
                slot = end
            }
            blocks.sort { $0.span.start < $1.span.start }
            return PersonDay(personID: worker.person.id, name: worker.person.name, kind: worker.kind,
                             hours: worker.hours, blocks: blocks, duties: duties)
        }
        let order = entries.enumerated().sorted {
            ($0.element.hours.start, $0.element.hours.end, $0.offset) < ($1.element.hours.start, $1.element.hours.end, $1.offset)
        }.map(\.element)
        return DayPlan(day: day.index, people: order, problems: problems(day))
    }

    private func span(_ slots: Range<Int>) -> TimeSpan {
        TimeSpan(start: slots.lowerBound * slotMinutes, end: slots.upperBound * slotMinutes)
    }

    private func problems(_ day: Day) -> [Problem] {
        func count(_ state: UInt8, _ slot: Int) -> Int { day.workers.filter { $0.slotState[slot] == state }.count }
        func stretches(_ bad: (Int) -> Bool) -> [TimeSpan]? {
            var found: [TimeSpan] = [], slot = 0
            while slot < slotsPerDay {
                guard bad(slot) else { slot += 1; continue }
                var end = slot
                while end < slotsPerDay, bad(end) { end += 1 }
                found.append(span(slot..<end))
                slot = end
            }
            return found.isEmpty ? nil : found
        }
        var result: [Problem] = []
        let short = day.turns.filter { $0.servers.count < $0.people }
        if let spans = stretches({ slot in short.contains { $0.slots.contains(slot) } }) {
            result.append(.customers(spans))
        }
        if let spans = stretches({ slot in
            day.officeNeed[slot] > day.workers.filter { isOffice($0, slot) }.count
        }) {
            result.append(.backOffice(spans))
        }
        if let spans = stretches({ count(Self.pause, $0) > settings.peopleOnBreakAtOnce }) {
            result.append(.breaks(spans))
        } else if let spans = stretches({ slot in
            awayLimit(day, slot) < count(Self.pause, slot) + count(Self.office, slot)
        }) {
            result.append(.away(spans))
        }
        for worker in day.workers where worker.breakLength > 0 && worker.breakStart == nil {
            result.append(.noBreak(worker.person.name))
        }
        for (t, item) in settings.tasks.enumerated() where day.taskWorker[t] == nil {
            result.append(.task(item.name, item.start))
        }
        return result
    }
}
