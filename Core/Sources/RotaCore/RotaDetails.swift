import Foundation

// What is needed to make a month's rota: each person's contract and time off, and how many
// people the shop needs.

enum Contract: String, Codable, CaseIterable, Hashable {
    case fullTime, partTime, temp

    var title: String {
        switch self {
        case .fullTime: return tr("Full time")
        case .partTime: return tr("Part time")
        case .temp: return tr("Temp")
        }
    }
}

/// Days someone is away or would like to be.
struct TimeOff: Codable, Hashable, Identifiable {
    enum Kind: String, Codable, CaseIterable, Hashable {
        case holiday, cannot, wish

        var title: String {
            switch self {
            case .holiday: return tr("Holiday")
            case .cannot: return tr("Can’t work")
            case .wish: return tr("Would like off")
            }
        }
    }

    var id = UUID()
    /// Days such as "2027-02-03", both included.
    var from: String
    var to: String
    var kind: Kind

    func covers(_ day: String) -> Bool { from <= day && day <= max(from, to) }
}

struct WorkDetails: Codable, Hashable {
    var contract = Contract.fullTime
    /// Paid working time without breaks: a week's, or for temps a month's.
    var minutes = 40 * 60
    var daysPerWeek = 5
    var hasKeys = false
    /// The shifts they can work. Empty means every shift.
    var shifts: Set<ShiftID> = []
    /// Weekdays they never work, 0 for Monday.
    var cannot: Set<Int> = []
    var timeOff: [TimeOff] = []
    /// Extra minutes already worked when rotas started being made here. Negative if owed.
    var startBalance = 0
    /// Whole days in the back office each week, for managers.
    var officeDays = 0

    init() {}

    /// Anything not saved yet keeps its usual value.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        contract = try values.read(.contract, or: .fullTime)
        minutes = try values.read(.minutes, or: 40 * 60)
        daysPerWeek = try values.read(.daysPerWeek, or: 5)
        hasKeys = try values.read(.hasKeys, or: false)
        shifts = try values.read(.shifts, or: [])
        cannot = try values.read(.cannot, or: [])
        timeOff = try values.read(.timeOff, or: [])
        startBalance = try values.read(.startBalance, or: 0)
        officeDays = try values.read(.officeDays, or: 0)
    }
}

/// How many people a day needs, in all, at opening and at closing.
struct Staffing: Codable, Hashable {
    var people = 3
    var openers = 1
    var closers = 1
}

/// A date that needs more people than usual.
struct ExtraDay: Codable, Hashable, Identifiable {
    var id = UUID()
    var day: String
    var people = 1
}
