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
///
/// The small changes are in `PlannerMoves`, and what makes a plan good is in `PlannerCosts`.
struct Planner {
    let settings: Settings
    let people: [Person]
    let rota: WeekRota
    /// The earlier plan for this week. Its days before `first` stay as they are, and so does
    /// anything locked on the later days.
    let previous: WeekPlan?
    let first: Int
    /// The back office slots each person should get. Nil when all their free time is back office.
    let officeTargets: [Double?]
    /// Each person's floor, by day. Empty while floors are off.
    let homes: [Int: [UUID: Floor]]

    private init(settings: Settings, people: [Person], rota: WeekRota, previous: WeekPlan?, first: Int,
                 withoutOffice: Set<UUID>) {
        self.settings = settings
        self.people = people
        self.rota = rota
        self.previous = previous
        self.first = first
        homes = Dictionary(uniqueKeysWithValues: rota.days.keys.map { day in
            (day, homeFloors(day, settings: settings, people: people, rota: rota,
                             previous: previous?.days.first { $0.day == day }))
        })
        officeTargets = people.map { person in
            settings.backOfficeTarget(person.id, in: rota)
                .map { withoutOffice.contains(person.id) ? 0 : Double($0) / Double(slotMinutes) }
        }
    }

    /// Works out several plans side by side and keeps the best, so that no plan depends on luck.
    static func plan(settings: Settings, people: [Person], rota: WeekRota, history: [DayPlan] = [],
                     previous: WeekPlan? = nil, from first: Int = 0, seed: UInt64 = .random(in: 1...UInt64.max),
                     rounds: Int = 220_000, attempts: Int = 4, withoutOffice: Set<UUID> = []) -> WeekPlan {
        let planner = Planner(settings: settings, people: people, rota: rota, previous: previous, first: first,
                              withoutOffice: withoutOffice)
        let kept = previous?.days.filter { $0.day < first } ?? []
        // Whole days in the back office are not part of sharing out fairly.
        func shared(_ days: [DayPlan]) -> [DayPlan] {
            days.map { day in
                var day = day
                day.people.removeAll { $0.officeDay == true }
                return day
            }
        }
        let past = planner.sum(shared(history)), start = planner.sum(shared(kept))
        let lock = NSLock()
        var results: [(cost: Double, attempt: Int, days: [DayPlan])] = []
        DispatchQueue.concurrentPerform(iterations: attempts) { attempt in
            var random = SeededRandom(seed: seed &+ UInt64(attempt) &* 0xD1B5_4A32_D192_ED03)
            let (days, cost) = planner.run(rounds: rounds, history: past, kept: start, random: &random)
            lock.lock()
            results.append((cost, attempt, days))
            lock.unlock()
        }
        let best = results.min { ($0.cost, $0.attempt) < ($1.cost, $1.attempt) }
        var planned = best?.days ?? []
        for d in planned.indices {
            let old = previous?.days.first { $0.day == planned[d].day }
            for p in planned[d].people.indices {
                let id = planned[d].people[p].personID
                planned[d].people[p].role = people.first { $0.id == id }?.role
                planned[d].people[p].floor = planner.homes[planned[d].day]?[id]
                let before = old?.people.first { $0.personID == id }
                planned[d].people[p].floorByHand = before?.floorByHand
                planned[d].people[p].moves = before?.moves.filter { $0.byHand == true } ?? []
            }
        }
        for d in planned.indices where rota.noGoods.contains(planned[d].day) {
            planned[d].noGoods = true
            planned[d].problems = planned[d].findProblems(settings)
        }
        assignAreas(&planned, areas: settings.areas, people: people, earlier: history + kept, previous: previous)
        // The managers with a day in the back office come in after the sharing out.
        var offices = false
        for index in rota.days.keys.sorted() where index >= first && settings.openDays.contains(index) {
            let extra = people.compactMap { person -> PersonDay? in
                guard let shift = rota.shift(person.id, index), settings.isOfficeShift(shift.kind) else { return nil }
                return officeDay(person, shift, settings)
            }
            guard !extra.isEmpty else { continue }
            offices = true
            if let d = planned.firstIndex(where: { $0.day == index }) {
                planned[d].people += extra
            } else {
                planned.append(DayPlan(day: index, people: extra, problems: [],
                                       event: rota.events.contains(index) ? true : nil,
                                       noGoods: rota.noGoods.contains(index) ? true : nil))
                planned.sort { $0.day < $1.day }
            }
        }
        if offices || !settings.activeFloors.isEmpty {
            for d in planned.indices {
                planned[d].coverFloors(settings)
                planned[d].problems = planned[d].findProblems(settings)
            }
        }
        let traits = Dictionary(people.map { ($0.id, $0.trait) }, uniquingKeysWith: { first, _ in first })
        return WeekPlan(days: kept + planned, rota: rota, settings: settings, withoutOffice: withoutOffice.isEmpty ? nil : withoutOffice,
                        ownAreas: fixedAreas(people), traits: traits)
    }

    // MARK: Working state

    /// What someone does in one slot.
    enum Slot: UInt8 {
        case away, free, customers, pause, task
        /// Back office time of someone with a set amount. For everyone else it is simply `free`.
        case office
        /// Back office time locked by hand, for someone without a set amount.
        case kept
    }

    static let turnSlots = 60 / slotMinutes

    struct Worker {
        var person: Person
        /// The person's place in `people`.
        var index: Int
        var kind: ShiftID
        var hours: TimeSpan
        var slots: Range<Int>
        var breakLength: Int
        /// Back office time is a set amount, not simply whatever is left over.
        var limitsOffice: Bool

        /// Twice the distance from the shift's middle, in slots, to stay in whole numbers.
        func doubledOffset(_ start: Int) -> Int {
            (2 * start + breakLength) - (slots.lowerBound + slots.upperBound)
        }
    }

    /// One hour with customers. Shorter only where customer times don't divide into whole hours.
    struct Turn {
        var slots: Range<Int>
        var people: Int
        var servers: [Int] = []
    }

    /// Something fixed by hand that planning must not touch.
    struct Lock {
        var worker: Int
        var slots: Range<Int>
        var state: Slot
        var task: Int?
    }

    /// What does not change about a day, worked out once.
    final class Facts {
        let index: Int
        let isEvent: Bool
        let noDelivery: Bool
        let workers: [Worker]
        /// The workers who can get each task. Nil when the task isn't done on this day.
        let able: [[Int]?]
        /// The tasks done on this day.
        let tasks: [Int]
        /// The first slot that back office time can use. Past the last one on a blocked day.
        let officeFrom: Int
        let officeNeed: [Int]
        /// How many people are at work in each slot, and the most there are once back office can begin.
        let atWork: [Int]
        let fullHouse: Int
        /// From the first person's start to the last person's end.
        let window: Range<Int>

        let floors: [UUID: Floor]
        /// The tasks that are places in goods in.
        let goodsTasks: [Int]
        /// The back office slots each worker should get today. Nil for those without a daily amount.
        let dailyOffice: [Double?]

        init(index: Int, isEvent: Bool, workers: [Worker], settings: Settings, officeNeed: [Int], officeFrom: Int,
             floors: [UUID: Floor], noDelivery: Bool) {
            self.floors = floors
            goodsTasks = settings.allTasks.indices.filter { settings.allTasks[$0].isGoodsIn }
            dailyOffice = workers.map { worker in
                let id = worker.person.id
                return settings.isDailyOffice(id) ? settings.backOfficeWeek(id).map { Double($0) / Double(slotMinutes) } : nil
            }
            self.noDelivery = noDelivery
            self.index = index
            self.isEvent = isEvent
            self.workers = workers
            self.officeNeed = officeNeed
            self.officeFrom = officeFrom
            able = settings.allTasks.map { task in
                task.isDone(on: index, isEvent: isEvent, noDelivery: noDelivery) && !task.everyone ? workers.indices.filter { w in
                    let person = workers[w].person
                    return task.suits(workers[w].kind, person.id) && task.allows(role: person.role, floor: floors[person.id]?.id)
                } : nil
            }
            tasks = settings.allTasks.indices.filter { settings.allTasks[$0].isDone(on: index, isEvent: isEvent, noDelivery: noDelivery) && !settings.allTasks[$0].everyone }
            atWork = (0..<slotsPerDay).map { slot in workers.filter { $0.slots.contains(slot) }.count }
            fullHouse = atWork[officeFrom...].max() ?? 0
            window = (workers.map(\.slots.lowerBound).min() ?? 0)..<(workers.map(\.slots.upperBound).max() ?? 0)
        }
    }

    struct Day {
        let facts: Facts
        /// One row of slots per worker.
        var state: [Slot]
        var breakStart: [Int?]
        var turns: [Turn]
        /// The worker for each of `settings.allTasks`.
        var taskWorker: [Int?]
        /// The slots set aside for each task. Empty for tasks that take no time.
        var taskSlots: [Range<Int>]
        var locks: [Lock] = []
        /// Tasks that everyone does. Placed once and not moved. Empty slots for no set length.
        var shared: [(worker: Int, task: Int, slots: Range<Int>)] = []

        var workers: [Worker] { facts.workers }

        subscript(_ worker: Int, _ slot: Int) -> Slot {
            get { state[worker * slotsPerDay + slot] }
            set { state[worker * slotsPerDay + slot] = newValue }
        }

        func count<S: Sequence>(_ wanted: Slot, _ worker: Int, _ slots: S) -> Int where S.Element == Int {
            slots.reduce(0) { $0 + (self[worker, $1] == wanted ? 1 : 0) }
        }

        var respectsLocks: Bool {
            locks.allSatisfy { lock in
                lock.slots.allSatisfy { self[lock.worker, $0] == lock.state }
                    && (lock.task.map { taskWorker[$0] == lock.worker && taskSlots[$0] == lock.slots } ?? true)
            }
        }
    }

    func slotRange(_ span: TimeSpan) -> Range<Int> {
        let low = min(max(0, span.start / slotMinutes), slotsPerDay)
        let high = min(max(low, (span.end + slotMinutes - 1) / slotMinutes), slotsPerDay)
        return low..<high
    }

    private func span(_ slots: Range<Int>) -> TimeSpan {
        TimeSpan(start: slots.lowerBound * slotMinutes, end: slots.upperBound * slotMinutes)
    }

    // MARK: Run

    private func run<R: RandomNumberGenerator>(rounds: Int, history: Tally, kept: Tally,
                                               random: inout R) -> ([DayPlan], Double) {
        var days = rota.days.keys.sorted()
            .filter { $0 >= first && settings.openDays.contains($0) }
            .compactMap { startingDay($0, &random) }
        guard !days.isEmpty else { return ([], 0) }

        var dayCosts = days.map(dayCost)
        var tallies = days.map(tally)
        var week = kept
        for tally in tallies { week.add(tally) }
        var daySum = dayCosts.reduce(0, +)
        var cost = daySum + fairness(history, week)
        var best = days, bestCost = cost
        let sharesOffice = settings.limitsBackOffice && days.count > 1
        let cooling = pow(0.005, 1 / Double(max(1, rounds)))
        var heat = 40.0

        for round in 0..<rounds {
            heat *= cooling
            // Most steps change one day. Some move back office time from one day to another.
            var changed: [(d: Int, day: Day)] = []
            if sharesOffice, round % 6 == 0 {
                changed = moveOfficeBetweenDays(days, &random)
            } else {
                let d = Int.random(in: 0..<days.count, using: &random)
                var day = days[d]
                if change(&day, &random) { changed = [(d, day)] }
            }
            guard !changed.isEmpty, changed.allSatisfy({ $0.day.respectsLocks }) else { continue }

            var newDaySum = daySum, newWeek = week
            let news = changed.map { (cost: dayCost($0.day), tally: tally($0.day)) }
            for (item, new) in zip(changed, news) {
                newDaySum += new.cost - dayCosts[item.d]
                newWeek.add(new.tally, minus: tallies[item.d])
            }
            let total = newDaySum + fairness(history, newWeek)
            guard total <= cost || Double.random(in: 0..<1, using: &random) < exp((cost - total) / heat) else { continue }
            for (item, new) in zip(changed, news) {
                days[item.d] = item.day
                dayCosts[item.d] = new.cost
                tallies[item.d] = new.tally
            }
            daySum = newDaySum
            week = newWeek
            cost = total
            if cost < bestCost - 1e-6 { best = days; bestCost = cost }
        }
        for d in best.indices { centreBreaks(&best[d], &random) }
        return (best.map(finished), bestCost)
    }

    /// Nil when nobody works.
    private func startingDay<R: RandomNumberGenerator>(_ index: Int, _ random: inout R) -> Day? {
        let workers = people.indices.compactMap { p -> Worker? in
            guard let shift = rota.shift(people[p].id, index), !settings.isOfficeShift(shift.kind) else { return nil }
            let hours = settings.hours(shift), slots = slotRange(hours)
            guard !slots.isEmpty else { return nil }
            return Worker(person: people[p], index: p, kind: shift.kind, hours: hours, slots: slots,
                          breakLength: (settings.breakLength(for: hours) + slotMinutes - 1) / slotMinutes,
                          limitsOffice: officeTargets[p] != nil)
        }
        guard !workers.isEmpty else { return nil }

        let officeFrom = min(slotsPerDay, (settings.officeStart(on: index) + slotMinutes - 1) / slotMinutes)
        var officeNeed = [Int](repeating: 0, count: slotsPerDay)
        for time in settings.backOfficeTimes where time.applies(on: index) {
            for slot in slotRange(time.span) where slot >= officeFrom { officeNeed[slot] += time.people }
        }
        let turns = settings.customerTimes.filter { $0.applies(on: index) }.flatMap { time -> [Turn] in
            let all = slotRange(time.span)
            return stride(from: all.lowerBound, to: all.upperBound, by: Self.turnSlots).map {
                Turn(slots: $0..<min(all.upperBound, $0 + Self.turnSlots), people: time.people)
            }
        }
        let facts = Facts(index: index, isEvent: rota.events.contains(index), workers: workers, settings: settings, officeNeed: officeNeed, officeFrom: officeFrom,
                          floors: homes[index] ?? [:], noDelivery: rota.noGoods.contains(index))
        var day = Day(facts: facts, state: Array(repeating: .away, count: workers.count * slotsPerDay),
                      breakStart: Array(repeating: nil, count: workers.count), turns: turns,
                      taskWorker: Array(repeating: nil, count: settings.allTasks.count),
                      taskSlots: Array(repeating: 0..<0, count: settings.allTasks.count))
        for w in workers.indices { for slot in workers[w].slots { day[w, slot] = .free } }
        addLocks(&day)

        // Tasks with a fixed time go first, each to whoever has the fewest so far today.
        func giveOut(_ t: Int) {
            guard day.taskWorker[t] == nil, let able = facts.able[t] else { return }
            let isGoods = settings.allTasks[t].isGoodsIn
            func rank(_ w: Int) -> (Int, Int) {
                (isGoods && workers[w].person.goodsIn != true ? 1 : 0, day.taskWorker.filter { $0 == w }.count)
            }
            let order = able.shuffled(using: &random).sorted { rank($0) < rank($1) }
            for w in order {
                var trial = day
                if give(&trial, t, to: w, &random), trial.respectsLocks { day = trial; return }
            }
        }
        let shared = settings.allTasks.indices.filter {
            settings.allTasks[$0].everyone && settings.allTasks[$0].isDone(on: index, isEvent: facts.isEvent, noDelivery: facts.noDelivery)
        }
        for t in shared where settings.allTasks[t].start != nil { giveEveryone(&day, t, &random) }
        // Goods in before the rest, so that its own people are still free for it.
        for t in facts.goodsTasks where facts.tasks.contains(t) { giveOut(t) }
        for t in facts.tasks where settings.allTasks[t].start != nil { giveOut(t) }
        // Then breaks, as near the middle as the day allows.
        for w in workers.indices.shuffled(using: &random) where day.breakStart[w] == nil {
            let length = workers[w].breakLength
            let open = breakOptions(day, w).filter { day.count(.free, w, $0..<($0 + length)) == length }
            guard let start = open.min(by: { breakScore(day, w, $0) < breakScore(day, w, $1) }) else { continue }
            place(&day, breakOf: w, at: start, &random)
        }
        for t in shared where settings.allTasks[t].start == nil { giveEveryone(&day, t, &random) }
        for t in facts.tasks where settings.allTasks[t].start == nil { giveOut(t) }
        fillTurns(&day, &random)
        return day
    }

    /// Puts what was locked by hand into the day first. Locks that no longer fit are dropped.
    private func addLocks(_ day: inout Day) {
        guard let old = previous?.days.first(where: { $0.day == day.facts.index }) else { return }
        for person in old.people {
            guard let w = day.workers.firstIndex(where: { $0.person.id == person.personID }) else { continue }
            func task(_ id: UUID?) -> Int? {
                guard let t = settings.allTasks.firstIndex(where: { $0.id == id }), day.taskWorker[t] == nil,
                      day.facts.able[t]?.contains(w) == true else { return nil }
                return t
            }
            for block in person.blocks where block.isLocked {
                let slots = slotRange(block.span)
                guard day.count(.free, w, slots) == slots.count else { continue }
                var lock = Lock(worker: w, slots: slots, state: .free)
                switch block.activity {
                case .customers:
                    guard let t = day.turns.firstIndex(where: { $0.slots == slots && $0.servers.count < $0.people })
                    else { continue }
                    lock.state = .customers
                    day.turns[t].servers.append(w)
                case .breakTime:
                    guard day.breakStart[w] == nil, day.workers[w].breakLength == slots.count else { continue }
                    lock.state = .pause
                    day.breakStart[w] = slots.lowerBound
                case .task:
                    guard let t = task(block.taskID), settings.allTasks[t].minutes == block.span.minutes else { continue }
                    lock.state = .task
                    lock.task = t
                    day.taskWorker[t] = w
                    day.taskSlots[t] = slots
                case .backOffice:
                    guard slots.lowerBound >= day.facts.officeFrom else { continue }
                    lock.state = day.workers[w].limitsOffice ? .office : .kept
                case .flexible:
                    continue
                }
                for slot in slots { day[w, slot] = lock.state }
                day.locks.append(lock)
            }
            for duty in person.duties where duty.isLocked {
                guard let t = task(duty.taskID), settings.allTasks[t].minutes == nil else { continue }
                day.taskWorker[t] = w
                day.locks.append(Lock(worker: w, slots: 0..<0, state: .free, task: t))
            }
        }
    }

    // MARK: Tasks for everyone

    /// Puts a task into the day of everyone who can get it and is there then.
    private func giveEveryone<R: RandomNumberGenerator>(_ day: inout Day, _ t: Int, _ random: inout R) {
        let item = settings.allTasks[t]
        for w in day.workers.indices {
            let worker = day.workers[w]
            guard item.suits(worker.kind, worker.person.id), item.fits(worker.hours),
                  item.allows(role: worker.person.role, floor: day.facts.floors[worker.person.id]?.id) else { continue }
            var slots = 0..<0
            if let minutes = item.minutes {
                let length = (minutes + slotMinutes - 1) / slotMinutes
                func isFree(_ start: Int) -> Bool {
                    start + length <= worker.slots.upperBound && day.count(.free, w, start..<(start + length)) == length
                }
                if let start = item.start {
                    slots = slotRange(TimeSpan(start: start, end: start + minutes))
                    guard day.count(.free, w, slots) == slots.count else { continue }
                } else {
                    let starts = worker.slots.filter(isFree)
                    let even = starts.filter { $0 % 2 == 0 }
                    guard let start = (even.isEmpty ? starts : even).randomElement(using: &random) else { continue }
                    slots = start..<(start + length)
                }
                for slot in slots { day[w, slot] = .task }
            }
            day.shared.append((w, t, slots))
        }
    }

    // MARK: Result

    private func finished(_ day: Day) -> DayPlan {
        let entries = day.workers.indices.map { w -> PersonDay in
            let worker = day.workers[w]
            func isLocked(_ slots: Range<Int>, _ task: Int? = nil) -> Bool? {
                day.locks.contains { $0.worker == w && $0.task == task && $0.slots == slots } ? true : nil
            }
            var blocks: [Block] = [], duties: [Duty] = []
            let owned = settings.allTasks.indices.filter { day.taskWorker[$0] == w }.map { ($0, day.taskSlots[$0]) }
                + day.shared.filter { $0.worker == w }.map { ($0.task, $0.slots) }
            for (t, slots) in owned.sorted(by: { $0.0 < $1.0 }) {
                let item = settings.allTasks[t]
                if slots.isEmpty {
                    duties.append(Duty(title: item.name, taskID: item.id, start: item.start, locked: isLocked(slots, t)))
                } else {
                    blocks.append(Block(activity: .task, span: span(slots), label: item.name, taskID: item.id,
                                        locked: isLocked(slots, t)))
                }
            }
            func add(_ activity: Activity, _ slots: Range<Int>) {
                guard !slots.isEmpty else { return }
                blocks.append(Block(activity: activity, span: span(slots), locked: isLocked(slots)))
            }
            // Two customer hours locked in a row stay two blocks.
            for turn in day.turns where turn.servers.contains(w) { add(.customers, turn.slots) }
            let edges = Set(day.locks.filter { $0.worker == w && ($0.state == .office || $0.state == .kept) }
                .flatMap { [$0.slots.lowerBound, $0.slots.upperBound] })
            var slot = worker.slots.lowerBound
            while slot < worker.slots.upperBound {
                let state = day[w, slot]
                var end = slot + 1
                while end < worker.slots.upperBound, day[w, end] == state, !edges.contains(end) { end += 1 }
                switch state {
                case .pause: add(.breakTime, slot..<end)
                case .office, .kept: add(.backOffice, slot..<end)
                case .free:
                    // Without a set amount, free time is back office time once that can begin.
                    let change = worker.limitsOffice ? end : min(end, max(slot, day.facts.officeFrom))
                    add(.flexible, slot..<change)
                    add(.backOffice, change..<end)
                case .away, .customers, .task: break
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
        var plan = DayPlan(day: day.facts.index, people: order, problems: [],
                           event: rota.events.contains(day.facts.index) ? true : nil)
        plan.problems = plan.findProblems(settings)
        return plan
    }
}
