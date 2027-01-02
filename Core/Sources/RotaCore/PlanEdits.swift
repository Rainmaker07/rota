import Foundation

// Changes made to a finished plan by hand. Whatever is changed is locked, so planning again keeps it.

extension PersonDay {
    /// Whether nothing fixed happens in this stretch, so that something else can go there.
    func isFree(_ span: TimeSpan) -> Bool {
        hours.start <= span.start && span.end <= hours.end && contents(span).allSatisfy {
            ($0.activity == .flexible || $0.activity == .backOffice) && !$0.isLocked
        }
    }

    /// The blocks in this stretch, cut to fit it.
    func contents(_ span: TimeSpan) -> [Block] {
        blocks.compactMap { block in
            var part = block
            part.span = TimeSpan(start: max(block.span.start, span.start), end: min(block.span.end, span.end))
            return part.span.start < part.span.end ? part : nil
        }
    }

    /// Puts new blocks into a stretch, and cuts back whatever was there.
    mutating func replace(_ span: TimeSpan, with new: [Block]) {
        let around = contents(TimeSpan(start: hours.start, end: span.start)) + contents(TimeSpan(start: span.end, end: hours.end))
        let sorted = (around + new).sorted { $0.span.start < $1.span.start }
        blocks = sorted.reduce(into: []) { result, block in
            let joins = block.activity == .flexible || block.activity == .backOffice
            if joins, let last = result.last, last.activity == block.activity, last.isLocked == block.isLocked,
               last.span.end == block.span.start {
                result[result.count - 1].span.end = block.span.end
            } else {
                result.append(block)
            }
        }
    }

    /// Where this person's break could go instead.
    func otherBreakStarts() -> [Int] {
        guard let pause = blocks.first(where: { $0.activity == .breakTime }) else { return [] }
        var without = self
        without.replace(pause.span, with: [Block(activity: .flexible, span: pause.span)])
        return stride(from: hours.start + slotMinutes, through: hours.end - slotMinutes - pause.span.minutes, by: slotMinutes)
            .filter { start in
                let span = TimeSpan(start: start, end: start + pause.span.minutes)
                // A task with a time but no length needs its person there at that moment.
                let coversTask = duties.contains { duty in duty.start.map { span.start <= $0 && $0 < span.end } ?? false }
                return start != pause.span.start && !coversTask && without.isFree(span)
            }
    }

    mutating func moveBreak(to start: Int, settings: Settings, officeFrom: Int) {
        guard var pause = blocks.first(where: { $0.activity == .breakTime }), otherBreakStarts().contains(start) else { return }
        let old = pause.span
        pause.span = TimeSpan(start: start, end: start + old.minutes)
        pause.locked = true
        // The old place takes on whatever gave way at the new one.
        let gaveWay = contents(pause.span).contains { $0.activity == .backOffice }
        let filler: Activity = gaveWay && old.start >= officeFrom ? .backOffice : .flexible
        replace(old, with: [Block(activity: filler, span: old)])
        replace(pause.span, with: [pause])
    }
}

extension DayPlan {
    /// Colleagues who can take over a customer hour or a task, or swap tasks at the same time.
    func colleagues(for block: Block, of person: PersonDay, settings: Settings) -> [PersonDay] {
        let task = settings.allTasks.first { $0.id == block.taskID }
        // Everyone has it already.
        if task?.everyone == true { return [] }
        return people.filter { other in
            guard other.personID != person.personID, other.officeDay != true else { return false }
            switch block.activity {
            case .customers:
                // Never two customer hours in a row.
                let next = other.spans(.customers).contains { $0.start <= block.span.end && $0.end >= block.span.start }
                return !next && other.isFree(block.span)
            case .task:
                guard task?.suits(other.kind, other.personID) ?? true, task?.allows(role: other.role, floor: other.floor?.id) ?? true
                else { return false }
                if other.isFree(block.span) { return true }
                let theirs = other.contents(block.span)
                guard theirs.count == 1, theirs[0].activity == .task, !theirs[0].isLocked,
                      other.blocks.contains(theirs[0]), theirs[0].span == block.span,
                      settings.allTasks.first(where: { $0.id == theirs[0].taskID })?.everyone != true else { return false }
                return settings.allTasks.first { $0.id == theirs[0].taskID }?.suits(person.kind, person.personID) ?? true
            default:
                return false
            }
        }
    }

    /// Two people trade what they do during a block.
    mutating func hand(_ block: Block, from: UUID, to: UUID, settings: Settings) {
        guard let a = people.firstIndex(where: { $0.personID == from }), let b = people.firstIndex(where: { $0.personID == to }),
              colleagues(for: block, of: people[a], settings: settings).contains(where: { $0.personID == to }) else { return }
        var moved = block
        moved.locked = true
        let back = people[b].contents(block.span)
        people[b].replace(block.span, with: [moved])
        people[a].replace(block.span, with: back)
        problems = findProblems(settings)
    }

    func colleagues(for duty: Duty, of person: PersonDay, settings: Settings) -> [PersonDay] {
        let task = settings.allTasks.first { $0.id == duty.taskID }
        if task?.everyone == true { return [] }
        return people.filter { other in
            guard other.personID != person.personID, task?.suits(other.kind, other.personID) ?? true,
                  task?.allows(role: other.role, floor: other.floor?.id) ?? true, other.officeDay != true else { return false }
            guard let start = duty.start else { return true }
            return other.hours.start <= start && start < other.hours.end
                && !other.spans(.breakTime).contains { $0.start <= start && start < $0.end }
        }
    }

    mutating func hand(_ duty: Duty, from: UUID, to: UUID) {
        guard let a = people.firstIndex(where: { $0.personID == from }), let b = people.firstIndex(where: { $0.personID == to }),
              let index = people[a].duties.firstIndex(of: duty) else { return }
        var moved = people[a].duties.remove(at: index)
        moved.locked = true
        people[b].duties.append(moved)
    }

    mutating func moveBreak(of person: UUID, to start: Int, settings: Settings) {
        guard let index = people.firstIndex(where: { $0.personID == person }) else { return }
        people[index].moveBreak(to: start, settings: settings, officeFrom: settings.officeStart(on: day))
        problems = findProblems(settings)
    }

    mutating func setLock(_ isLocked: Bool, on block: Block, of person: UUID) {
        guard let p = people.firstIndex(where: { $0.personID == person }),
              let b = people[p].blocks.firstIndex(of: block) else { return }
        people[p].blocks[b].locked = isLocked ? true : nil
    }

    mutating func setLock(_ isLocked: Bool, on duty: Duty, of person: UUID) {
        guard let p = people.firstIndex(where: { $0.personID == person }),
              let d = people[p].duties.firstIndex(of: duty) else { return }
        people[p].duties[d].locked = isLocked ? true : nil
    }

    var hasLocks: Bool { people.contains { $0.blocks.contains(where: \.isLocked) || $0.duties.contains(where: \.isLocked) } }

    mutating func removeLocks() {
        for p in people.indices {
            for b in people[p].blocks.indices { people[p].blocks[b].locked = nil }
            for d in people[p].duties.indices { people[p].duties[d].locked = nil }
        }
    }
}
