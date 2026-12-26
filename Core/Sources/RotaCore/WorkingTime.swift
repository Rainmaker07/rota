import Foundation

/// A shift that breaks the usual German working time rules. The app warns, but never forbids.
struct WorkingTimeWarning: Hashable {
    enum Reason: Hashable {
        /// Minutes between the end of the last shift and the start of this one.
        case rest(Int)
        case longDay(Int)
        /// The break they have and the break they need.
        case shortBreak(Int, needs: Int)
    }

    var personID: UUID
    var name: String
    var day: Int
    var reason: Reason

    static let leastRest = 11 * 60
    static let longestDay = 10 * 60

    /// `lastWeek` is needed for the rest between Sunday and Monday.
    static func find(_ rota: WeekRota, lastWeek: WeekRota, settings: Settings, people: [Person]) -> [WorkingTimeWarning] {
        guard settings.checksWorkingTime else { return [] }
        func hours(_ week: WeekRota, _ person: Person, _ day: Int) -> TimeSpan? {
            guard settings.openDays.contains(day), let shift = week.shift(person.id, day) else { return nil }
            let hours = settings.hours(shift)
            return hours.minutes > 0 ? hours : nil
        }
        return people.flatMap { person -> [WorkingTimeWarning] in
            var found: [WorkingTimeWarning] = []
            var last = hours(lastWeek, person, 6)
            for day in 0..<7 {
                let today = hours(rota, person, day)
                defer { last = today }
                guard let today else { continue }
                func warn(_ reason: Reason) {
                    found.append(WorkingTimeWarning(personID: person.id, name: person.name, day: day, reason: reason))
                }
                if let last {
                    let rest = today.start + 24 * 60 - last.end
                    if rest < leastRest { warn(.rest(rest)) }
                }
                let pause = settings.breakLength(for: today)
                let work = today.minutes - pause
                if work > longestDay { warn(.longDay(work)) }
                let needs = work > 9 * 60 ? 45 : work > 6 * 60 ? 30 : 0
                if pause < needs { warn(.shortBreak(pause, needs: needs)) }
            }
            return found
        }
    }
}

extension WorkingTimeWarning {
    private static let dayNames = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]

    /// "7.5 h" or "7,5 Std."
    private static func hours(_ minutes: Int) -> String {
        let text = String(format: "%.2f", Double(minutes) / 60)
            .replacingOccurrences(of: #"\.?0+$"#, with: "", options: .regularExpression)
        return tr("{} h", Language.current == .german ? text.replacingOccurrences(of: ".", with: ",") : text)
    }

    /// Such as "Ben, Tuesday: only 9 h of rest since the last shift".
    var text: String {
        let who = "\(name), \(tr(Self.dayNames[day])): "
        switch reason {
        case .rest(let minutes): return who + tr("only {} of rest since the last shift, 11 are needed.", Self.hours(minutes))
        case .longDay(let minutes): return who + tr("{} of work, more than 10.", Self.hours(minutes))
        case .shortBreak(let has, let needs):
            return who + (has == 0 ? tr("no break, {} min are needed.", "\(needs)")
                          : tr("{} min of break, {} are needed.", "\(has)", "\(needs)"))
        }
    }
}
