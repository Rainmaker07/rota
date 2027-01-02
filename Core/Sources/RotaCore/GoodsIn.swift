import Foundation

// Goods in: deliveries need a number of people for a set time, on every day but those without
// deliveries. The day planner treats each place as a task of its own.

struct GoodsIn: Codable, Hashable {
    var isOn = false
    var people = 2
    var span = TimeSpan(start: 8 * 60, end: 11 * 60)
    /// Weekdays without deliveries, 0 for Monday.
    var offDays: Set<Int> = []

    func isDue(on weekday: Int) -> Bool { isOn && people > 0 && span.minutes > 0 && !offDays.contains(weekday) }
}

extension Settings {
    /// The tasks set up, and one for each place in goods in.
    var allTasks: [DailyTask] {
        let days = openDays.subtracting(goodsIn.offDays)
        guard goodsIn.isOn, !days.isEmpty, goodsIn.span.minutes > 0 else { return tasks }
        return tasks + (0..<max(0, goodsIn.people)).map { place in
            // The same ids every time, so that plans can be compared and added up.
            var task = DailyTask(id: UUID(uuidString: String(format: "600D5000-0000-4000-8000-%012d", place))!,
                                 name: tr("Goods in"), days: days, start: goodsIn.span.start, minutes: goodsIn.span.minutes)
            task.isGoodsIn = true
            return task
        }
    }

    func isOfficeShift(_ id: ShiftID) -> Bool { type(id)?.isOffice == true }
}

extension Role {
    /// Who can work a whole day in the back office.
    static func canHaveOfficeDays(_ role: Role?) -> Bool { role != nil }
}

/// A whole day in the back office, with the break in the middle. Planned around the others.
func officeDay(_ person: Person, _ shift: Shift, _ settings: Settings) -> PersonDay {
    let hours = settings.hours(shift), pause = settings.breakLength(for: hours)
    var blocks: [Block] = []
    func add(_ activity: Activity, _ start: Int, _ end: Int) {
        if end > start { blocks.append(Block(activity: activity, span: TimeSpan(start: start, end: end))) }
    }
    if pause > 0, pause < hours.minutes {
        let start = (hours.start + (hours.minutes - pause) / 2) / slotMinutes * slotMinutes
        add(.backOffice, hours.start, start)
        add(.breakTime, start, start + pause)
        add(.backOffice, start + pause, hours.end)
    } else {
        add(.backOffice, hours.start, hours.end)
    }
    var day = PersonDay(personID: person.id, name: person.name, kind: shift.kind, hours: hours, blocks: blocks)
    day.role = person.role
    day.officeDay = true
    return day
}
