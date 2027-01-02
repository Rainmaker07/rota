import Foundation

// Who looks after which areas of the shop during the day, and which ones they tidy at closing.

struct Area: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var floor: UUID?
}

/// People whose shift ends this close to the last one are still there at closing.
private let closingMargin = 30

extension DayPlan {
    /// Those still at work at closing, who share out the tidying.
    var closers: [UUID] {
        let last = people.map(\.hours.end).max() ?? 0
        return people.filter { $0.officeDay != true && $0.hours.end >= last - closingMargin }.map(\.personID)
    }

    private func isHere(_ area: Area, _ p: Int) -> Bool {
        area.floor == nil || people[p].floor == nil || area.floor == people[p].floor?.id
    }

    /// Gives each person their areas: those chosen by hand, else their own, else the one with
    /// the fewest people, and among those the one they have had least. `had` counts earlier days.
    mutating func assignAreas(_ areas: [Area], fixed: [UUID: [UUID]], byHand: [UUID: [Area]], had: [UUID: [UUID: Int]]) {
        for p in people.indices where people[p].officeDay != true {
            let id = people[p].personID
            let chosen = areas.filter { area in byHand[id]?.contains { $0.id == area.id } == true }
            people[p].areaByHand = chosen.isEmpty ? nil : true
            people[p].areas = !chosen.isEmpty ? chosen : areas.filter { fixed[id]?.contains($0.id) == true && isHere($0, p) }
        }
        for p in people.indices where people[p].area == nil && people[p].officeDay != true {
            let id = people[p].personID
            let load = Dictionary(grouping: people.flatMap(\.areas), by: \.id).mapValues(\.count)
            people[p].area = areas.filter { isHere($0, p) }.min { a, b in
                (load[a.id] ?? 0, had[id]?[a.id] ?? 0) < (load[b.id] ?? 0, had[id]?[b.id] ?? 0)
            }
        }
    }

    /// Shares the areas among those there at closing, so that every area is tidied and everyone
    /// has one. People keep their own area where that still leaves none out. What was set by
    /// hand stays.
    mutating func assignTidying(_ areas: [Area], tidied: [UUID: [UUID: Int]] = [:]) {
        let closers = Set(closers)
        let places = people.indices.filter { closers.contains(people[$0].personID) && people[$0].tidyByHand != true }
        for p in people.indices where people[p].tidyByHand != true { people[p].tidy = [] }
        guard !areas.isEmpty, !places.isEmpty else { return }
        func count(_ area: Area) -> Int { people.filter { $0.tidy.contains(area) }.count }
        func before(_ p: Int, _ area: Area) -> Int { tidied[people[p].personID]?[area.id] ?? 0 }

        for p in places {
            people[p].tidy = people[p].areas
        }
        // Areas left out go first to someone with no area, then to one of two on the same area.
        for area in areas where count(area) == 0 {
            // Those on the area's floor, if anyone there stays to the end.
            let onFloor = places.filter { isHere(area, $0) }
            let places = onFloor.isEmpty ? places : onFloor
            let spare = places.filter { people[$0].tidy.isEmpty }
            let doubled = places.filter { p in people[p].tidy.count == 1 && count(people[p].tidy[0]) > 1 }
            if let p = (spare.isEmpty ? doubled : spare).min(by: { before($0, area) < before($1, area) }) {
                people[p].tidy = [area]
            } else if let p = places.min(by: { (people[$0].tidy.count, before($0, area)) < (people[$1].tidy.count, before($1, area)) }) {
                // Fewer people than areas, so someone takes a second one.
                people[p].tidy.append(area)
            }
        }
        for p in places where people[p].tidy.isEmpty {
            let onFloor = areas.filter { isHere($0, p) }
            if let area = (onFloor.isEmpty ? areas : onFloor).min(by: { (count($0), before(p, $0)) < (count($1), before(p, $1)) }) { people[p].tidy = [area] }
        }
    }

    /// Adds or takes away one of someone's areas for the day.
    mutating func toggleArea(_ area: Area, of person: UUID, areas: [Area]) {
        guard let p = people.firstIndex(where: { $0.personID == person }) else { return }
        if people[p].areas.contains(where: { $0.id == area.id }) {
            people[p].areas.removeAll { $0.id == area.id }
        } else {
            people[p].areas.append(area)
        }
        people[p].areaByHand = people[p].area == nil ? nil : true
        assignTidying(areas)
    }

    /// Adds or takes away an area someone tidies. Their tidying then stays as set.
    mutating func toggleTidy(_ area: Area, of person: UUID) {
        guard let p = people.firstIndex(where: { $0.personID == person }) else { return }
        if let index = people[p].tidy.firstIndex(where: { $0.id == area.id }) {
            people[p].tidy.remove(at: index)
        } else {
            people[p].tidy.append(area)
        }
        people[p].tidyByHand = true
    }
}

/// Everyone's own areas, for those who have any.
func fixedAreas(_ people: [Person]) -> [UUID: [UUID]] {
    Dictionary(people.filter { !$0.areas.isEmpty }.map { ($0.id, $0.areas) }, uniquingKeysWith: { first, _ in first })
}

/// Fills in areas and tidying for newly planned days. `earlier` are the days before them.
func assignAreas(_ days: inout [DayPlan], areas: [Area], people: [Person], earlier: [DayPlan], previous: WeekPlan?) {
    var had: [UUID: [UUID: Int]] = [:], tidied: [UUID: [UUID: Int]] = [:]
    func record(_ day: DayPlan) {
        for person in day.people {
            for area in person.areas { had[person.personID, default: [:]][area.id, default: 0] += 1 }
            for area in person.tidy { tidied[person.personID, default: [:]][area.id, default: 0] += 1 }
        }
    }
    earlier.forEach(record)
    let fixed = fixedAreas(people)
    for d in days.indices {
        let old = previous?.days.first { $0.day == days[d].day }?.people ?? []
        for p in days[d].people.indices {
            guard let before = old.first(where: { $0.personID == days[d].people[p].personID }), before.tidyByHand == true else { continue }
            days[d].people[p].tidy = before.tidy.filter { item in areas.contains { $0.id == item.id } }
            days[d].people[p].tidyByHand = true
        }
        let byHand = Dictionary(old.compactMap { person in
            person.areaByHand == true ? (person.personID, person.areas) : nil
        }, uniquingKeysWith: { first, _ in first })
        days[d].assignAreas(areas, fixed: fixed, byHand: byHand, had: had)
        days[d].assignTidying(areas, tidied: tidied)
        record(days[d])
    }
}
