import Foundation

// Changes to whole weeks. Days before `first` are over and are never touched.

extension WeekRota {
    /// Copies last week's shifts. Holidays and sick days set here stay. Where someone was away last
    /// week, their usual shift fills an empty day, and anything already entered stays.
    mutating func copy(_ last: WeekRota, people: [Person], settings: Settings, from first: Int) {
        for person in people {
            for day in first..<max(first, 7) where absence(person.id, day) == nil {
                if last.absence(person.id, day) != nil {
                    fill(person, day, settings)
                } else {
                    // Shifts that no longer exist are not copied.
                    set(last.shift(person.id, day).flatMap { settings.type($0.kind) == nil ? nil : $0 }, person.id, day)
                }
            }
        }
    }

    /// Fills the empty days with everyone's usual shifts.
    mutating func fillInUsual(_ people: [Person], settings: Settings, from first: Int) {
        for person in people {
            for day in first..<max(first, 7) { fill(person, day, settings) }
        }
    }

    private mutating func fill(_ person: Person, _ day: Int, _ settings: Settings) {
        guard shift(person.id, day) == nil, absence(person.id, day) == nil,
              let usual = person.usual?[day], settings.type(usual.kind) != nil else { return }
        set(usual, person.id, day)
    }

    /// Writes a shift's present hours into the days before `day` that follow it, so that changing
    /// the shift leaves the record of those days alone.
    mutating func pin(_ kind: ShiftID, to span: TimeSpan, before day: Int) {
        for (index, shifts) in days where index < day {
            for (person, shift) in shifts where shift.kind == kind && shift.custom == nil {
                days[index]?[person] = Shift(kind: kind, custom: span)
            }
        }
    }
}

extension Person {
    /// Takes this week as the usual one. Days they are away keep what was usual before.
    mutating func saveUsual(from week: WeekRota, days: [Int]) {
        var result = usual ?? [:]
        for day in days where week.absence(id, day) == nil { result[day] = week.shift(id, day) }
        usual = result
    }
}
