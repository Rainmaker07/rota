import Foundation

// The small random changes that improve a plan step by step. Each returns whether anything changed.

extension Planner {
    func change<R: RandomNumberGenerator>(_ day: inout Day, _ random: inout R) -> Bool {
        if settings.limitsBackOffice, Bool.random(using: &random) { return changeOffice(&day, &random) }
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

    // MARK: Customers

    /// Whether two turns overlap or follow each other directly.
    private func touch(_ a: Range<Int>, _ b: Range<Int>) -> Bool {
        a.lowerBound <= b.upperBound && a.upperBound >= b.lowerBound
    }

    /// Whether someone is there and free for a turn, without another turn just before or after it.
    private func canServe(_ day: Day, _ w: Int, _ t: Int) -> Bool {
        let slots = day.turns[t].slots
        return day.count(.free, w, slots) == slots.count
            && !day.turns.contains { touch($0.slots, slots) && $0.servers.contains(w) }
    }

    private func serve(_ day: inout Day, _ w: Int, _ t: Int) {
        for slot in day.turns[t].slots { day[w, slot] = .customers }
        day.turns[t].servers.append(w)
    }

    private func stopServing(_ day: inout Day, _ w: Int, _ t: Int) {
        for slot in day.turns[t].slots { day[w, slot] = .free }
        day.turns[t].servers.removeAll { $0 == w }
    }

    /// Takes someone off any turn that touches these slots.
    private func release(_ day: inout Day, _ w: Int, _ slots: Range<Int>) {
        for slot in slots where day[w, slot] == .customers {
            for t in day.turns.indices where day.turns[t].slots.contains(slot) && day.turns[t].servers.contains(w) {
                stopServing(&day, w, t)
            }
        }
    }

    /// Finds people for turns that are short of them, as far as anyone can take one.
    func fillTurns<R: RandomNumberGenerator>(_ day: inout Day, _ random: inout R) {
        for t in day.turns.indices {
            while day.turns[t].servers.count < day.turns[t].people {
                let able = day.workers.indices.filter { canServe(day, $0, t) }
                guard let w = able.randomElement(using: &random) else { break }
                serve(&day, w, t)
            }
        }
    }

    /// Gives someone's turn with customers to a colleague, or swaps two turns.
    private func handOver<R: RandomNumberGenerator>(_ day: inout Day, _ random: inout R) -> Bool {
        guard let t = day.turns.indices.randomElement(using: &random) else { return false }
        let to = Int.random(in: 0..<day.workers.count, using: &random)
        let slots = day.turns[t].slots
        // Most colleagues can't: they are not there, or have a break or a task.
        guard !day.turns[t].servers.contains(to),
              slots.allSatisfy({ [.free, .office, .customers].contains(day[to, $0]) }) else { return false }
        let from = day.turns[t].servers.randomElement(using: &random)
        if let from { stopServing(&day, from, t) }
        // Clear the way: move the colleague's back office time, and drop turns next to this one.
        let office = day.count(.office, to, slots)
        for slot in slots where day[to, slot] == .office { day[to, slot] = .free }
        var given = day.turns.indices.filter { touch(day.turns[$0].slots, slots) && day.turns[$0].servers.contains(to) }
        for other in given { stopServing(&day, to, other) }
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
        addOffice(&day, to, office, &random)
        return true
    }

    // MARK: Back office

    /// Adds, removes or moves a stretch of someone's set back office time.
    private func changeOffice<R: RandomNumberGenerator>(_ day: inout Day, _ random: inout R) -> Bool {
        let w = Int.random(in: 0..<day.workers.count, using: &random)
        guard day.workers[w].limitsOffice else { return false }
        let length = Bool.random(using: &random) ? 2 : Int.random(in: 1...8, using: &random)
        switch Int.random(in: 0..<4, using: &random) {
        case 0: return repaint(&day, w, .free, .office, length, &random) > 0
        case 1: return repaint(&day, w, .office, .free, length, &random) > 0
        case 2:
            let moved = liftOffice(&day, w, &random)
            return moved > 0 && repaint(&day, w, .free, .office, moved, &random) == moved
        default:
            let removed = repaint(&day, w, .office, .free, length, &random)
            return removed > 0 && repaint(&day, w, .free, .office, removed, &random) > 0
        }
    }

    /// Moves a stretch of someone's back office time to another day they work.
    func moveOfficeBetweenDays<R: RandomNumberGenerator>(_ days: [Day], _ random: inout R) -> [(d: Int, day: Day)] {
        let from = Int.random(in: 0..<days.count, using: &random)
        let to = Int.random(in: 0..<days.count, using: &random)
        guard from != to, let w = days[from].workers.indices.randomElement(using: &random),
              let there = days[to].workers.firstIndex(where: { $0.index == days[from].workers[w].index })
        else { return [] }
        var old = days[from], new = days[to]
        let moved = liftOffice(&old, w, &random)
        guard moved > 0, repaint(&new, there, .free, .office, moved, &random) == moved else { return [] }
        return [(from, old), (to, new)]
    }

    /// Takes away one whole stretch of back office time and returns its length.
    private func liftOffice<R: RandomNumberGenerator>(_ day: inout Day, _ w: Int, _ random: inout R) -> Int {
        guard let found = randomSlot(day, w, .office, from: 0, &random) else { return 0 }
        let slots = day.workers[w].slots
        var start = found, end = found
        while start > slots.lowerBound, day[w, start - 1] == .office { start -= 1 }
        while end < slots.upperBound, day[w, end] == .office { end += 1 }
        for slot in start..<end { day[w, slot] = .free }
        return end - start
    }

    /// Puts back office time that had to give way somewhere else in the day, as far as it fits.
    private func addOffice<R: RandomNumberGenerator>(_ day: inout Day, _ w: Int, _ amount: Int, _ random: inout R) {
        var left = amount
        while left > 0 {
            let added = repaint(&day, w, .free, .office, left, &random)
            guard added > 0 else { return }
            left -= added
        }
    }

    /// Turns up to `limit` slots in a row from one state into another, from a random place.
    private func repaint<R: RandomNumberGenerator>(_ day: inout Day, _ w: Int, _ from: Slot, _ to: Slot,
                                                   _ limit: Int, _ random: inout R) -> Int {
        guard let start = randomSlot(day, w, from, from: to == .office ? day.facts.officeFrom : 0, &random) else { return 0 }
        let last = min(day.workers[w].slots.upperBound, start + limit)
        var slot = start
        while slot < last, day[w, slot] == from {
            day[w, slot] = to
            slot += 1
        }
        return slot - start
    }

    private func randomSlot<R: RandomNumberGenerator>(_ day: Day, _ w: Int, _ state: Slot, from first: Int,
                                                      _ random: inout R) -> Int? {
        let slots = day.workers[w].slots.clamped(to: first..<max(first, slotsPerDay))
        let count = day.count(state, w, slots)
        guard count > 0 else { return nil }
        var skip = Int.random(in: 0..<count, using: &random)
        for slot in slots where day[w, slot] == state {
            if skip == 0 { return slot }
            skip -= 1
        }
        return nil
    }

    // MARK: Breaks

    /// How bad a break would be while a day is being set up.
    func breakScore(_ day: Day, _ w: Int, _ start: Int) -> Int {
        let length = day.workers[w].breakLength
        let clash = (start..<(start + length)).reduce(0) { sum, slot in
            let others = day.workers.indices.filter { day[$0, slot] == .pause }.count
            return sum + max(0, others + 1 - settings.peopleOnBreakAtOnce)
        }
        return clash * 1000 + abs(day.workers[w].doubledOffset(start))
    }

    /// Break starts that avoid tasks and leave some work on either side: those within an hour
    /// of the shift's middle, or any that fit if there are none.
    func breakOptions(_ day: Day, _ w: Int) -> [Int] {
        let worker = day.workers[w], length = worker.breakLength
        let margin = max(1, worker.slots.count / 5)
        let low = worker.slots.lowerBound + margin, high = worker.slots.upperBound - margin - length
        guard length > 0, low <= high else { return [] }
        let moments = (day.facts.tasks.filter { day.taskWorker[$0] == w } + day.shared.filter { $0.worker == w }.map(\.task))
            .compactMap(moment)
        let all = (low...high).filter { start in
            let slots = start..<(start + length)
            return day.count(.task, w, slots) == 0 && day.count(.kept, w, slots) == 0 && !moments.contains(where: slots.contains)
        }
        let near = all.filter { abs(worker.doubledOffset($0)) <= 2 * 60 / slotMinutes }
        return near.isEmpty ? all : near
    }

    func place<R: RandomNumberGenerator>(_ day: inout Day, breakOf w: Int, at start: Int, _ random: inout R) {
        let length = day.workers[w].breakLength, slots = start..<(start + length)
        let office = day.count(.office, w, slots)
        release(&day, w, slots)
        if let old = day.breakStart[w] { for slot in old..<(old + length) { day[w, slot] = .free } }
        for slot in slots { day[w, slot] = .pause }
        day.breakStart[w] = start
        addOffice(&day, w, office, &random)
    }

    private func moveBreak<R: RandomNumberGenerator>(_ day: inout Day, _ random: inout R) -> Bool {
        let w = Int.random(in: 0..<day.workers.count, using: &random)
        guard let start = breakOptions(day, w).randomElement(using: &random), start != day.breakStart[w] else { return false }
        place(&day, breakOf: w, at: start, &random)
        return true
    }

    /// The last step: every break that can go to the middle of its shift, or nearer to it, does.
    /// It only moves where that costs nobody anything else.
    func centreBreaks<R: RandomNumberGenerator>(_ day: inout Day, _ random: inout R) {
        func distance(_ day: Day, _ w: Int) -> Int {
            day.breakStart[w].map { abs(day.workers[w].doubledOffset($0)) } ?? 0
        }
        var moved = true
        while moved {
            moved = false
            // Whoever is furthest from the middle first.
            let order = day.workers.indices.sorted { distance(day, $0) > distance(day, $1) }
            for w in order where distance(day, w) > 1 {
                let closer = breakOptions(day, w).filter { abs(day.workers[w].doubledOffset($0)) < distance(day, w) }
                    .sorted { abs(day.workers[w].doubledOffset($0)) < abs(day.workers[w].doubledOffset($1)) }
                search: for start in closer {
                    // Back office time that has to make way lands at random, so try a few times.
                    for _ in 0..<24 {
                        var trial = day
                        place(&trial, breakOf: w, at: start, &random)
                        fillTurns(&trial, &random)
                        guard trial.respectsLocks, costsNothingElse(trial, than: day) else { continue }
                        day = trial
                        moved = true
                        break search
                    }
                }
            }
        }
    }

    private func costsNothingElse(_ new: Day, than old: Day) -> Bool {
        let facts = new.facts
        func unfilled(_ day: Day) -> Int { day.turns.reduce(0) { $0 + $1.people - $1.servers.count } }
        guard unfilled(new) <= unfilled(old) else { return false }
        for w in facts.workers.indices {
            let slots = facts.workers[w].slots
            // Everyone keeps as much time with customers and in the back office as before.
            for state in [Slot.customers, .office] where new.count(state, w, slots) != old.count(state, w, slots) {
                return false
            }
        }
        // Back office stays where the most people are left, and no more are away together than
        // the limit, or than before once back office is among them.
        var scarceNew = 0, scarceOld = 0
        for slot in facts.window {
            func away(_ day: Day) -> (resting: Int, office: Int) {
                facts.workers.indices.reduce(into: (0, 0)) { sum, w in
                    if day[w, slot] == .pause { sum.0 += 1 } else if day[w, slot] == .office { sum.1 += 1 }
                }
            }
            let now = away(new), before = away(old)
            if now.resting > max(before.resting, settings.peopleOnBreakAtOnce) { return false }
            if now.office > 0, now.resting + now.office > max(1, before.resting + before.office) { return false }
            if now.office < facts.officeNeed[slot], now.office < before.office { return false }
            scarceNew += now.office * (facts.fullHouse - facts.atWork[slot])
            scarceOld += before.office * (facts.fullHouse - facts.atWork[slot])
        }
        return scarceNew <= scarceOld
    }

    /// Two people trade how early or late their breaks are.
    private func swapBreaks<R: RandomNumberGenerator>(_ day: inout Day, _ random: inout R) -> Bool {
        let one = Int.random(in: 0..<day.workers.count, using: &random)
        let two = Int.random(in: 0..<day.workers.count, using: &random)
        guard one != two, let a = day.breakStart[one], let b = day.breakStart[two] else { return false }
        let shift = (day.workers[two].doubledOffset(b) - day.workers[one].doubledOffset(a)) / 2
        guard shift != 0, breakOptions(day, one).contains(a + shift), breakOptions(day, two).contains(b - shift)
        else { return false }
        place(&day, breakOf: one, at: a + shift, &random)
        place(&day, breakOf: two, at: b - shift, &random)
        return true
    }

    // MARK: Tasks

    /// The slot of a task that has a start but takes no time. Its person must be there and not on a break.
    private func moment(_ t: Int) -> Int? {
        settings.allTasks[t].minutes == nil ? settings.allTasks[t].start.map { $0 / slotMinutes } : nil
    }

    /// Gives a task to someone else, or swaps two people's tasks.
    private func moveTask<R: RandomNumberGenerator>(_ day: inout Day, _ random: inout R) -> Bool {
        guard let t = day.facts.tasks.randomElement(using: &random),
              let to = day.facts.able[t]?.randomElement(using: &random),
              to != day.taskWorker[t] || settings.allTasks[t].start == nil else { return false }
        let from = day.taskWorker[t]
        clear(&day, t)
        // Half of the time, hand one of the other person's tasks back in exchange.
        let theirs = day.facts.tasks.filter { day.taskWorker[$0] == to }
        if let from, from != to, Bool.random(using: &random), let back = theirs.randomElement(using: &random) {
            clear(&day, back)
            guard give(&day, back, to: from, &random) else { return false }
        }
        return give(&day, t, to: to, &random)
    }

    private func clear(_ day: inout Day, _ t: Int) {
        guard let w = day.taskWorker[t] else { return }
        for slot in day.taskSlots[t] { day[w, slot] = .free }
        day.taskWorker[t] = nil
        day.taskSlots[t] = 0..<0
    }

    /// Gives a task to someone if it fits their day, picking a time when the task has none.
    func give<R: RandomNumberGenerator>(_ day: inout Day, _ t: Int, to w: Int, _ random: inout R) -> Bool {
        let item = settings.allTasks[t], worker = day.workers[w]
        guard item.suits(worker.kind, worker.person.id),
              item.allows(role: worker.person.role, floor: day.facts.floors[worker.person.id]?.id) else { return false }
        func isOpen(_ slot: Int) -> Bool { ![.away, .pause, .task, .kept].contains(day[w, slot]) }
        guard let minutes = item.minutes else {
            if let slot = moment(t), !worker.slots.contains(slot) || day[w, slot] == .pause { return false }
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
        let office = day.count(.office, w, slots)
        release(&day, w, slots)
        for slot in slots { day[w, slot] = .task }
        addOffice(&day, w, office, &random)
        day.taskWorker[t] = w
        day.taskSlots[t] = slots
        return true
    }
}
