import Foundation

// What makes a plan good. Everything is a cost, so lower is better.

/// How much each flaw counts. Change these to change the planner's priorities.
private enum Weight {
    // Gaps in the plan
    static let missingTask = 1500.0
    static let missingBreak = 1000.0
    static let backOfficeAmount = 750.0       // per slot over or under the weekly amount
    static let missingWithCustomers = 400.0   // per slot
    static let missingInOffice = 100.0        // per slot
    // Too many away at once, per slot
    static let overLimit = 350.0
    static let overBreakLimit = 300.0
    static let twoAway = 50.0                 // per pair of people
    static let fewLeft = 35.0                 // per person fewer than at the busiest time
    // Breaks
    static let breakPastAnHour = 400.0        // per slot
    static let breakNotInMiddle = 40.0
    static let breakOffset = 1.5              // times the distance squared
    // An even day
    static let secondTask = 30.0
    static let notGoodsPerson = 400.0
    static let customersInDay = 0.8
    static let officeStretch = 9.0, shortOfficeStretch = 14.0
    static let freeQuarterHour = 5.0
    // An even week, all times the gap squared
    static let customers = 6.0
    static let middleBreaks = 40.0, breakOffsets = 2.0
    static let sameTask = 25.0, allTasks = 15.0
    static let taskTwiceInWeek = 20.0
}

extension Planner {
    // MARK: One day

    /// Problems inside one day: gaps in cover first, then choppy or lopsided days.
    func dayCost(_ day: Day) -> Double {
        let facts = day.facts
        var cost = 0.0
        for slot in facts.window {
            var resting = 0, setOffice = 0, office = 0
            for w in facts.workers.indices {
                switch day[w, slot] {
                case .pause: resting += 1
                case .office: setOffice += 1
                case .kept: office += 1
                case .free: if slot >= facts.officeFrom, !facts.workers[w].limitsOffice { office += 1 }
                case .away, .customers, .task: break
                }
            }
            let away = resting + setOffice, need = facts.officeNeed[slot]
            if away > 0 {
                cost += Double(away * (away - 1) / 2) * Weight.twoAway
                // Set back office times may need more people away than the usual limit.
                cost += Double(max(0, away - max(settings.peopleOnBreakAtOnce, need))) * Weight.overLimit
                cost += Double(max(0, resting - settings.peopleOnBreakAtOnce)) * Weight.overBreakLimit
                // Back office belongs where the most people are left. Capped so nobody loses their hours over it.
                cost += Double(setOffice * min(6, facts.fullHouse - (facts.atWork[slot] - away))) * Weight.fewLeft
            }
            cost += Double(max(0, need - office - setOffice)) * Weight.missingInOffice
        }
        // An amount for every day has to come out on each day by itself.
        if facts.officeFrom < slotsPerDay {
            for w in facts.workers.indices {
                guard let target = facts.dailyOffice[w] else { continue }
                var have = 0.0
                for slot in facts.workers[w].slots where day[w, slot] == .office { have += 1 }
                let gap = have - target
                cost += abs(gap) * Weight.backOfficeAmount + gap * gap * 2
            }
        }
        var allServing = 0
        for turn in day.turns {
            cost += Double((turn.people - turn.servers.count) * turn.slots.count) * Weight.missingWithCustomers
            allServing += turn.servers.count * turn.slots.count
        }
        let share = Double(allServing) / Double(max(1, facts.workers.reduce(0) { $0 + $1.slots.count }))
        for w in facts.workers.indices {
            let worker = facts.workers[w]
            // One task each before anyone gets a second.
            var tasks = 0.0
            for owner in day.taskWorker where owner == w { tasks += 1 }
            cost += tasks * tasks * Weight.secondTask

            var serving = 0, slot = worker.slots.lowerBound
            while slot < worker.slots.upperBound {
                let state = day[w, slot]
                var end = slot + 1
                while end < worker.slots.upperBound, day[w, end] == state { end += 1 }
                let length = end - slot
                switch state {
                case .customers: serving += length
                case .free: if length < 2 { cost += Weight.freeQuarterHour }
                // A few longer stretches of back office are more use than many short ones.
                case .office: cost += Weight.officeStretch + Double(max(0, 4 - length)) * Weight.shortOfficeStretch
                case .away, .pause, .task, .kept: break
                }
                slot = end
            }
            let gap = Double(serving) - share * Double(worker.slots.count)
            cost += gap * gap * Weight.customersInDay

            guard worker.breakLength > 0 else { continue }
            if let start = day.breakStart[w] {
                let offset = Double(abs(worker.doubledOffset(start))) / 2
                cost += offset * offset * Weight.breakOffset
                // Without this, giving nobody a middle break would count as perfectly fair.
                if offset > 0.5 { cost += Weight.breakNotInMiddle }
                cost += max(0, offset - 4) * Weight.breakPastAnHour
            } else {
                cost += Weight.missingBreak
            }
        }
        for t in facts.tasks where day.taskWorker[t] == nil { cost += Weight.missingTask }
        // Goods in belongs to its own people as far as they reach.
        for t in facts.goodsTasks {
            if let w = day.taskWorker[t], facts.workers[w].person.goodsIn != true { cost += Weight.notGoodsPerson }
        }
        return cost
    }

    // MARK: Per-person sums

    /// Sums that fairness is judged on, kept in one list so that days can be added up quickly.
    struct Tally {
        static let worked = 0, customers = 1, office = 2, breaks = 3, middle = 4, offset = 5, tasks = 6
        let taskCount: Int
        /// The numbers kept for one person: the six above, then for each task how often they did
        /// it and how often they would have if every eligible colleague took an equal share.
        let width: Int
        private(set) var values: [Double]

        init(people: Int, tasks: Int) {
            taskCount = tasks
            width = Self.tasks + 2 * tasks
            values = Array(repeating: 0, count: people * width)
        }

        subscript(_ person: Int, _ item: Int) -> Double {
            get { values[person * width + item] }
            set { values[person * width + item] = newValue }
        }

        mutating func add(_ other: Tally) {
            for index in values.indices { values[index] += other.values[index] }
        }

        mutating func add(_ new: Tally, minus old: Tally) {
            for index in values.indices { values[index] += new.values[index] - old.values[index] }
        }
    }

    func tally(_ day: Day) -> Tally {
        var result = Tally(people: people.count, tasks: settings.allTasks.count)
        for w in day.workers.indices {
            let worker = day.workers[w], p = worker.index
            var serving = 0.0, office = 0.0
            for slot in worker.slots {
                switch day[w, slot] {
                case .customers: serving += 1
                case .office: office += 1
                default: break
                }
            }
            result[p, Tally.worked] = Double(worker.slots.count)
            result[p, Tally.customers] = serving
            result[p, Tally.office] = office
            if let start = day.breakStart[w] {
                let offset = abs(worker.doubledOffset(start))
                result[p, Tally.breaks] = 1
                result[p, Tally.middle] = offset <= 1 ? 1 : 0
                result[p, Tally.offset] = Double(offset) / 2
            }
        }
        for t in day.facts.tasks {
            guard let owner = day.taskWorker[t], let able = day.facts.able[t] else { continue }
            result[day.workers[owner].index, Tally.tasks + t] = 1
            for w in able { result[day.workers[w].index, Tally.tasks + result.taskCount + t] = 1 / Double(able.count) }
        }
        return result
    }

    /// The same sums for finished days, from earlier weeks or earlier this week.
    func sum(_ days: [DayPlan]) -> Tally {
        var result = Tally(people: people.count, tasks: settings.allTasks.count)
        let places = Dictionary(people.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        for day in days {
            for entry in day.people {
                guard let p = places[entry.personID] else { continue }
                result[p, Tally.worked] += Double(entry.hours.minutes) / Double(slotMinutes)
                result[p, Tally.customers] += Double(entry.minutes(.customers)) / Double(slotMinutes)
                result[p, Tally.office] += Double(entry.minutes(.backOffice)) / Double(slotMinutes)
                if let position = entry.breakPosition, let offset = entry.breakOffset {
                    result[p, Tally.breaks] += 1
                    result[p, Tally.middle] += position == .middle ? 1 : 0
                    result[p, Tally.offset] += Double(abs(offset)) / Double(slotMinutes)
                }
            }
            for (t, item) in settings.allTasks.enumerated() where !item.everyone {
                let owners = day.people.filter { $0.taskIDs.contains(item.id) }
                guard !owners.isEmpty else { continue }
                // The task may have belonged to other shifts back then, so the shift that did it counts too.
                let able = day.people.filter { entry in
                    owners.contains { $0.personID == entry.personID }
                        || !item.excluded.contains(entry.personID)
                        && (item.suits(entry.kind) || owners.contains { $0.kind == entry.kind })
                }
                for owner in owners {
                    if let p = places[owner.personID] { result[p, Tally.tasks + t] += 1 }
                }
                for entry in able {
                    guard let p = places[entry.personID] else { continue }
                    result[p, Tally.tasks + result.taskCount + t] += Double(owners.count) / Double(able.count)
                }
            }
        }
        return result
    }

    // MARK: The week

    /// How unevenly things are shared between people over this week and the weeks before it.
    func fairness(_ history: Tally, _ week: Tally) -> Double {
        func total(_ item: Int) -> Double {
            people.indices.reduce(0) { $0 + history[$1, item] + week[$1, item] }
        }
        let worked = total(Tally.worked), breaks = total(Tally.breaks)
        let customerShare = worked > 0 ? total(Tally.customers) / worked : 0
        let middleShare = breaks > 0 ? total(Tally.middle) / breaks : 0
        let offsetShare = breaks > 0 ? total(Tally.offset) / breaks : 0
        var cost = 0.0
        for p in people.indices {
            func own(_ item: Int) -> Double { history[p, item] + week[p, item] }
            let customerGap = own(Tally.customers) - customerShare * own(Tally.worked)
            let middleGap = own(Tally.middle) - middleShare * own(Tally.breaks)
            let offsetGap = own(Tally.offset) - offsetShare * own(Tally.breaks)
            cost += customerGap * customerGap * Weight.customers
            cost += middleGap * middleGap * Weight.middleBreaks + offsetGap * offsetGap * Weight.breakOffsets
            if let target = officeTargets[p], week[p, Tally.worked] > 0 {
                let gap = week[p, Tally.office] - target
                cost += abs(gap) * Weight.backOfficeAmount + gap * gap * 2
            }
            var taskGap = 0.0
            for t in 0..<week.taskCount {
                let gap = own(Tally.tasks + t) - own(Tally.tasks + week.taskCount + t)
                cost += gap * gap * Weight.sameTask
                taskGap += gap
                cost += max(0, week[p, Tally.tasks + t] - 1) * Weight.taskTwiceInWeek
            }
            cost += taskGap * taskGap * Weight.allTasks
        }
        return cost
    }
}
