import Foundation

// Shops on several floors. Everyone has a floor for the day, and someone moves over for as long
// as another floor would otherwise have too few people.

struct Floor: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    /// How many have to be there, not counting anyone on a break or in the back office.
    var people = 1
    var morningList: [String] = []
    var eveningList: [String] = []
}

enum Role: String, Codable, CaseIterable, Hashable {
    /// In the order the team is listed in.
    case manager, deputy, floorManager, deputyFloorManager, bookseller, apprentice, helper

    /// One of these should be there every day.
    var leadsShop: Bool { self == .manager || self == .deputy }
    /// Who can work a whole day in the back office.
    var canHaveOfficeDays: Bool { leadsShop || leadsFloor }
    /// They look after one floor, so the app leaves them on it where it can.
    var leadsFloor: Bool { self == .floorManager || self == .deputyFloorManager }
    /// Helpers go wherever they are needed that day.
    var hasUsualFloor: Bool { self != .helper }

    var title: String {
        switch self {
        case .manager: return tr("Manager")
        case .deputy: return tr("Deputy manager")
        case .floorManager: return tr("Floor manager")
        case .deputyFloorManager: return tr("Deputy floor manager")
        case .bookseller: return tr("Bookseller")
        case .apprentice: return tr("Apprentice")
        case .helper: return tr("Helper")
        }
    }
}

/// A time spent on another floor than one's own.
struct FloorMove: Codable, Hashable {
    var span: TimeSpan
    var floor: Floor
    var byHand: Bool?
}

extension Settings {
    /// The floors in use. None while floors are switched off.
    var activeFloors: [Floor] { floorsOn ? floors : [] }
}

extension DailyTask {
    /// Whether their role and floor let them have it. A nil floor means floors are off.
    func allows(role: Role?, floor now: UUID?) -> Bool {
        (roles.isEmpty || role.map(roles.contains) == true) && (floor == nil || now == nil || floor == now)
    }
}

struct TeamGroup {
    var floor: Floor?
    var isGoodsIn = false
    var people: [Person]
    var id: String { floor?.id.uuidString ?? (isGoodsIn ? "goods" : "others") }
}

/// The team as it is listed: floor by floor while floors are on, then the goods in team, then the
/// rest. Within each by role, then those with the most hours first.
func teamGroups(_ people: [Person], settings: Settings) -> [TeamGroup] {
    func key(_ person: Person) -> (Int, Int, String) {
        let work = person.workDetails
        // A temp's hours are for a month, the others' for a week.
        let weekly = work.contract == .temp ? work.minutes * 12 / 52 : work.minutes
        return (person.role.flatMap(Role.allCases.firstIndex) ?? Role.allCases.count, -weekly, person.name.lowercased())
    }
    let sorted = people.sorted { key($0) < key($1) }
    let floors = settings.activeFloors
    let isGoods: (Person) -> Bool = { settings.goodsIn.isOn && $0.goodsIn == true }
    var groups = floors.map { floor in
        TeamGroup(floor: floor, people: sorted.filter { !isGoods($0) && $0.usualFloor == floor.id })
    }
    let goods = TeamGroup(isGoodsIn: true, people: sorted.filter(isGoods))
    let others = TeamGroup(people: sorted.filter { person in
        !isGoods(person) && !floors.contains { $0.id == person.usualFloor }
    })
    // Without floors everyone else comes first, as there is nothing to head them with.
    groups += floors.isEmpty ? [others, goods] : [goods, others]
    return groups.filter { !$0.people.isEmpty }
}

extension Person {
    /// The floor they are normally on, if their role has one.
    var usualFloor: UUID? { role?.hasUsualFloor == false || goodsIn == true ? nil : floor }
    var trait: String { "\(role?.rawValue ?? "") \(usualFloor?.uuidString ?? "")\(goodsIn == true ? " G" : "")" }
}

extension PersonDay {
    /// Such as "12:00–12:30 → 1st floor".
    var moveTexts: [String] { moves.map { "\($0.span.text) → \($0.floor.name)" } }
}

/// Each person's floor for one day: set by hand, else their usual one, else where their hours
/// are needed most. Then people move for the whole day where a floor has too few.
func homeFloors(_ day: Int, settings: Settings, people: [Person], rota: WeekRota, previous: DayPlan?) -> [UUID: Floor] {
    let floors = settings.activeFloors
    guard !floors.isEmpty else { return [:] }
    let working = people.compactMap { person -> (person: Person, hours: TimeSpan)? in
        rota.shift(person.id, day).flatMap { settings.isOfficeShift($0.kind) ? nil : (person, settings.hours($0)) }
    }
    var result: [UUID: Floor] = [:], byHand: Set<UUID> = []
    for (person, _) in working {
        if let old = previous?.people.first(where: { $0.personID == person.id }), old.floorByHand == true,
           let floor = floors.first(where: { $0.id == old.floor?.id }) {
            result[person.id] = floor
            byHand.insert(person.id)
        } else {
            result[person.id] = floors.first { $0.id == person.usualFloor }
        }
    }
    func count(_ floor: Floor) -> Int { result.values.filter { $0.id == floor.id }.count }
    for (person, hours) in working where result[person.id] == nil {
        // How much of their day each floor is short of people.
        func short(_ floor: Floor) -> Int {
            stride(from: hours.start, to: hours.end, by: slotMinutes).reduce(0) { sum, time in
                let there = working.filter {
                    result[$0.person.id]?.id == floor.id && $0.hours.start <= time && time < $0.hours.end
                }.count
                return sum + max(0, floor.people - there)
            }
        }
        result[person.id] = floors.min {
            (-short($0), count($0) - $0.people) < (-short($1), count($1) - $1.people)
        }
    }
    // A floor with fewer than it needs takes someone from one with more, people with no usual floor first.
    while let low = floors.first(where: { count($0) < $0.people }) {
        let spare = working.map(\.person).filter { person in
            guard !byHand.contains(person.id), person.role?.leadsFloor != true,
                  let floor = result[person.id], floor.id != low.id else { return false }
            return count(floor) > floor.people
        }
        guard let moved = spare.first(where: { $0.usualFloor == nil }) ?? spare.first else { break }
        result[moved.id] = low
    }
    return result
}

extension DayPlan {
    /// Where each person is in each slot. Nil while they are not on a floor: away, on a break or
    /// in the back office. Back office that only fills free time does not take anyone off it.
    private func places(_ settings: Settings) -> [[UUID?]] {
        let goods = Set(settings.allTasks.filter(\.isGoodsIn).map(\.id))
        return people.map { person in
            var row = [UUID?](repeating: nil, count: slotsPerDay)
            let leaves = person.officeDay == true || settings.backOfficeWeek(person.personID) != nil
            for block in person.blocks where block.activity != .breakTime && !(block.activity == .backOffice && leaves)
                && !(block.taskID.map(goods.contains) ?? false) {
                for slot in (block.span.start / slotMinutes)..<min(slotsPerDay, block.span.end / slotMinutes) {
                    let time = slot * slotMinutes
                    let move = person.moves.first { $0.span.start <= time && time < $0.span.end }
                    row[slot] = move?.floor.id ?? person.floor?.id
                }
            }
            return row
        }
    }

    /// How many a floor needs in each slot: its number while the shop serves customers.
    private func needed(_ floor: Floor, _ settings: Settings) -> [Int] {
        let times = settings.customerTimes.filter { $0.applies(on: day) }.map(\.span)
        let spans = times.isEmpty ? people.map(\.hours) : times
        return (0..<slotsPerDay).map { slot in
            spans.contains { $0.start <= slot * slotMinutes && slot * slotMinutes < $0.end } ? floor.people : 0
        }
    }

    /// Sends people over wherever a floor is short, replacing the earlier moves made this way.
    mutating func coverFloors(_ settings: Settings) {
        let floors = settings.activeFloors
        for p in people.indices { people[p].moves.removeAll { $0.byHand != true } }
        guard !floors.isEmpty else { return }
        var places = places(settings)
        let needs = floors.map { needed($0, settings) }
        var count = floors.map { floor in (0..<slotsPerDay).map { slot in places.filter { $0[slot] == floor.id }.count } }
        var lent = people.map { _ in [UUID?](repeating: nil, count: slotsPerDay) }

        for slot in 0..<slotsPerDay {
            for (f, floor) in floors.enumerated() {
                while count[f][slot] < needs[f][slot] {
                    /// How long they could stay: free of their own floor's needs, and still wanted.
                    func stay(_ p: Int) -> (from: Int, slots: Int)? {
                        let time = slot * slotMinutes
                        guard let home = places[p][slot], home == people[p].floor?.id, home != floor.id,
                              let g = floors.firstIndex(where: { $0.id == home }),
                              !people[p].moves.contains(where: { $0.span.start <= time && time < $0.span.end })
                        else { return nil }
                        var end = slot
                        while end < slotsPerDay, places[p][end] == home, count[g][end] > needs[g][end],
                              count[f][end] < needs[f][end] { end += 1 }
                        return end > slot ? (g, end - slot) : nil
                    }
                    // Someone already there, then someone who isn't a floor manager, then whoever can stay longest.
                    let choices = people.indices.compactMap { p in stay(p).map { (p: p, from: $0.from, slots: $0.slots) } }
                    func rank(_ p: Int, _ slots: Int) -> (Int, Int, Int) {
                        (slot > 0 && lent[p][slot - 1] == floor.id ? 0 : 1, people[p].role?.leadsFloor == true ? 1 : 0, -slots)
                    }
                    guard let best = choices.min(by: { rank($0.p, $0.slots) < rank($1.p, $1.slots) }) else { break }
                    for t in slot..<(slot + best.slots) {
                        places[best.p][t] = floor.id
                        lent[best.p][t] = floor.id
                        count[f][t] += 1
                        count[best.from][t] -= 1
                    }
                }
            }
        }

        for p in people.indices {
            for slot in 0..<slotsPerDay {
                guard let floor = floors.first(where: { $0.id == lent[p][slot] }) else { continue }
                let start = slot * slotMinutes
                if let last = people[p].moves.indices.last(where: {
                    people[p].moves[$0].byHand != true && people[p].moves[$0].span.end == start && people[p].moves[$0].floor == floor
                }) {
                    people[p].moves[last].span.end += slotMinutes
                } else {
                    people[p].moves.append(FloorMove(span: TimeSpan(start: start, end: start + slotMinutes), floor: floor))
                }
            }
            people[p].moves.sort { $0.span.start < $1.span.start }
        }
    }

    /// The times each floor has too few people.
    func floorProblems(_ settings: Settings) -> [Problem] {
        let places = places(settings)
        return settings.activeFloors.compactMap { floor in
            let needs = needed(floor, settings)
            var found: [TimeSpan] = []
            for slot in 0..<slotsPerDay where places.filter({ $0[slot] == floor.id }).count < needs[slot] {
                let start = slot * slotMinutes
                if found.last?.end == start {
                    found[found.count - 1].end += slotMinutes
                } else {
                    found.append(TimeSpan(start: start, end: start + slotMinutes))
                }
            }
            return found.isEmpty ? nil : .floor(floor.name, found)
        }
    }

    /// Changes someone's floor for the whole day.
    mutating func setFloor(_ floor: Floor, of person: UUID, areas: [Area]) {
        guard let p = people.firstIndex(where: { $0.personID == person }) else { return }
        people[p].floor = floor
        people[p].floorByHand = true
        people[p].moves = []
        let kept = people[p].areas.filter { $0.floor == nil || $0.floor == floor.id }
        if kept.count < people[p].areas.count {
            people[p].areas = kept.isEmpty ? [areas.first { $0.floor == floor.id }].compactMap { $0 } : kept
        }
    }

    /// Puts someone on a floor for part of the day. Their own floor takes back an earlier move.
    mutating func move(_ person: UUID, to floor: Floor, during span: TimeSpan) {
        guard let p = people.firstIndex(where: { $0.personID == person }) else { return }
        var moves: [FloorMove] = []
        for move in people[p].moves {
            if move.span.start < span.start {
                var before = move
                before.span.end = min(move.span.end, span.start)
                moves.append(before)
            }
            if move.span.end > span.end {
                var after = move
                after.span.start = max(move.span.start, span.end)
                moves.append(after)
            }
        }
        if floor.id != people[p].floor?.id { moves.append(FloorMove(span: span, floor: floor, byHand: true)) }
        people[p].moves = moves.sorted { $0.span.start < $1.span.start }
    }
}
