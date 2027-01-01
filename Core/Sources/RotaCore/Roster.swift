import Foundation

// Reads a rota made by another system, from the text found in a picture of it. The layout:
// names down the left, a column for each day headed like "Mo. 4", and in each cell a card
// with "08:00 - 17:00" and then the place, such as "R-1. OG". Break times are ignored.

/// A line of text found in a picture. All four numbers are shares of the picture, from the top left.
struct TextBox {
    var text: String
    var x, y, width, height: Double
    var isUnclear = false

    var midX: Double { x + width / 2 }
    var midY: Double { y + height / 2 }
}

struct Roster {
    struct Cell: Equatable {
        /// Nil when the card is not a shift at the wanted place: free, away or elsewhere.
        var span: TimeSpan?
        var isUnclear = false
    }

    struct Row {
        var name: String
        /// By weekday, 0 for Monday. A day is missing when no card was read for it.
        var days: [Int: Cell]
    }

    /// The day of the month heading each column, by weekday.
    var dates: [Int: Int] = [:]
    var rows: [Row] = []

    /// Adds what another picture or page showed.
    mutating func add(_ other: Roster) {
        dates.merge(other.dates) { first, _ in first }
        for row in other.rows {
            if let index = rows.firstIndex(where: { Roster.plain($0.name) == Roster.plain(row.name) }) {
                rows[index].days.merge(row.days) { first, _ in first }
            } else {
                rows.append(row)
            }
        }
    }

    static func plain(_ name: String) -> String {
        name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
    }

    /// Letters and digits that are easily read for one another count as the same.
    private static func mark(_ text: String) -> String {
        String(text.lowercased().filter { $0.isLetter || $0.isNumber }.map { "il|".contains($0) ? "1" : $0 == "o" ? "0" : $0 })
    }

    private static func matches(_ pattern: String, _ text: String) -> [[String]] {
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return [] }
        let whole = NSRange(text.startIndex..., in: text)
        return expression.matches(in: text, range: whole).map { match in
            (0..<match.numberOfRanges).map { Range(match.range(at: $0), in: text).map { String(text[$0]) } ?? "" }
        }
    }

    private static func times(_ text: String) -> [Int] {
        matches(#"(?<!\d)([01]?\d|2[0-4])[:.]([0-5]\d)(?!\d)"#, text).map { (Int($0[1]) ?? 0) * 60 + (Int($0[2]) ?? 0) }
    }

    /// Break times are at most this long, and shifts are longer.
    private static let longestBreak = 90

    private struct Header {
        var weekday, date: Int
        var box: TextBox
    }

    private static func headers(_ boxes: [TextBox]) -> [Header] {
        let names = ["mo", "di", "mi", "do", "fr", "sa", "so"]
        var found: [Header] = []
        for box in boxes {
            var text = box.text.trimmingCharacters(in: .whitespaces)
            // The weekday and the number are sometimes read apart.
            if matches(#"^(Mo|Di|Mi|Do|Fr|Sa|So)[.,]?$"#, text).count == 1,
               let number = boxes.first(where: {
                   abs($0.midY - box.midY) < box.height && $0.x > box.midX && $0.x - (box.x + box.width) < box.width
                       && Int($0.text.trimmingCharacters(in: CharacterSet(charactersIn: ". "))) != nil
               }) {
                text += " " + number.text
            }
            guard let match = matches(#"^(Mo|Di|Mi|Do|Fr|Sa|So)[.,]?\s*(\d{1,2})\.?$"#, text).first,
                  let weekday = names.firstIndex(of: match[1].lowercased()), let date = Int(match[2]), (1...31).contains(date),
                  !found.contains(where: { $0.weekday == weekday }) else { continue }
            found.append(Header(weekday: weekday, date: date, box: box))
        }
        return found.sorted { $0.box.midX < $1.box.midX }
    }

    private struct Card {
        var weekday: Int
        var top, bottom: Double
        var start, end: Int
        var isUnclear: Bool
        var isWanted = false
    }

    /// `place` is the text that marks a shift as one to import, such as "R-1. OG".
    static func read(_ boxes: [TextBox], place: String) -> Roster {
        let headers = headers(boxes)
        guard let first = headers.first else { return Roster() }
        // Columns are about as wide as the headers are apart.
        let spacing = headers.count > 1
            ? (headers[headers.count - 1].box.midX - first.box.midX) / Double(headers.count - 1)
            : first.box.width * 3.6
        let leftEdge = first.box.midX - spacing / 2
        let below = boxes.filter { $0.midY > first.box.y + first.box.height }

        // The usual height of a line with a time, which sets what counts as close together.
        let heights = below.filter { $0.midX >= leftEdge && !times($0.text).isEmpty }.map(\.height).sorted()
        guard !heights.isEmpty else { return Roster() }
        let unit = heights[heights.count / 2]

        var cards: [Card] = []
        for header in headers {
            let column = below.filter { abs($0.midX - header.box.midX) <= spacing / 2 }.sorted { $0.y < $1.y }
            var found: [Card] = []
            var waiting: (start: Int, box: TextBox)?
            for box in column {
                let times = times(box.text)
                if times.count >= 2 {
                    // A short stretch on one line is a break time, not a shift.
                    if (1...longestBreak).contains(times[1] - times[0]) { continue }
                    found.append(Card(weekday: header.weekday, top: box.y, bottom: box.y, start: times[0], end: times[1],
                                      isUnclear: box.isUnclear))
                    waiting = nil
                } else if let time = times.first {
                    // A long shift is printed on two lines, the end close under the start.
                    if let begun = waiting, box.y - begun.box.y < unit * 3 {
                        found.append(Card(weekday: header.weekday, top: begun.box.y, bottom: box.y, start: begun.start, end: time,
                                          isUnclear: begun.box.isUnclear || box.isUnclear))
                        waiting = nil
                    } else {
                        waiting = (time, box)
                    }
                }
            }
            let wanted = mark(place)
            for index in found.indices {
                let next = index + 1 < found.count ? found[index + 1].top : .infinity
                found[index].isWanted = column.contains {
                    $0.y > found[index].bottom && $0.y < next && (wanted.isEmpty || mark($0.text).contains(wanted))
                }
            }
            cards += found
        }

        // Cards level with each other belong to one person.
        var tops: [Double] = []
        for card in cards.sorted(by: { $0.top < $1.top }) where tops.last.map({ card.top - $0 > unit * 1.5 }) ?? true {
            tops.append(card.top)
        }
        let names = below.filter { $0.midX < leftEdge }.sorted { ($0.y, $0.x) < ($1.y, $1.x) }
        var roster = Roster(dates: Dictionary(uniqueKeysWithValues: headers.map { ($0.weekday, $0.date) }))
        for (index, top) in tops.enumerated() {
            let from = top - unit * 1.5
            let to = index + 1 < tops.count ? tops[index + 1] - unit * 1.5 : .infinity
            let lines = names.filter { $0.midY >= from && $0.midY < to }.map(\.text)
            guard let name = name(lines) else { continue }
            var days: [Int: Cell] = [:]
            for card in cards where card.top >= top && card.top - top <= unit * 1.5 {
                let span = TimeSpan(start: card.start, end: card.end)
                days[card.weekday] = Cell(span: card.isWanted && span.minutes > 0 ? span : nil, isUnclear: card.isUnclear)
            }
            roster.rows.append(Row(name: name, days: days))
        }
        return roster
    }

    /// The name without the initials of the picture beside it, or the initials if that is all there is.
    private static func name(_ lines: [String]) -> String? {
        var initials: String?
        let parts = lines.compactMap { line -> String? in
            var words = line.split(separator: " ").map(String.init)
            if let word = words.first, word.count <= 3, word.allSatisfy(\.isUppercase) {
                initials = word
                words.removeFirst()
            }
            let rest = words.joined(separator: " ")
            return rest.contains(where: \.isLetter) ? rest : nil
        }
        return parts.isEmpty ? initials : parts.joined(separator: " ")
    }

    /// The Monday of the week nearest `near` in which every heading falls on its weekday.
    func monday(near: Date, calendar: Calendar) -> Date? {
        guard !dates.isEmpty else { return nil }
        let offsets = (0...53).flatMap { $0 == 0 ? [0] : [$0, -$0] }
        return offsets.lazy.compactMap { calendar.date(byAdding: .day, value: 7 * $0, to: near) }.first { monday in
            dates.allSatisfy { weekday, date in
                calendar.date(byAdding: .day, value: weekday, to: monday).map { calendar.component(.day, from: $0) } == date
            }
        }
    }

    /// Who in the team a name in the file means. Nil when nobody, or more than one person, fits.
    static func match(_ name: String, in people: [Person]) -> UUID? {
        let wanted = plain(name), words = Set(wanted.split(separator: " "))
        let tests: [(Person) -> Bool] = [
            { $0.rosterName.map(plain) == wanted },
            { plain($0.name) == wanted },
            { person in
                let own = Set(plain(person.name).split(separator: " "))
                return !own.isEmpty && own.isSubset(of: words)
            },
        ]
        for test in tests {
            let found = people.filter(test)
            if !found.isEmpty { return found.count == 1 ? found[0].id : nil }
        }
        return nil
    }
}

extension Settings {
    /// The shift with these hours, or else the nearest one with these hours set for the day.
    func shift(for span: TimeSpan) -> Shift? {
        func gap(_ type: ShiftType) -> Int { abs(type.span.start - span.start) + abs(type.span.end - span.end) }
        guard let type = shifts.min(by: { gap($0) < gap($1) }) else { return nil }
        return Shift(kind: type.id, custom: type.span == span ? nil : span)
    }
}

/// One row of the file, as checked by hand before it goes into the week.
struct ImportRow: Identifiable, Equatable {
    enum Target: Hashable { case person(UUID), new, skip }

    let id = UUID()
    var name: String
    var target: Target
    /// By weekday. Nil makes the day free.
    var days: [Int: Shift?]
}

extension SavedData {
    /// Puts checked rows into a week. Days before `first` and closed days stay as they are,
    /// and so does a holiday or sick day for which the file has no shift.
    mutating func importRows(_ rows: [ImportRow], week key: String, from first: Int) {
        var week = rotas[key] ?? WeekRota()
        for row in rows {
            let days = row.days.filter { $0.key >= first && settings.openDays.contains($0.key) }
            let id: UUID
            switch row.target {
            case .skip:
                continue
            case .new:
                guard days.values.contains(where: { $0 != nil }) else { continue }
                let person = Person(name: row.name, rosterName: row.name)
                people.append(person)
                id = person.id
            case .person(let chosen):
                guard let index = people.firstIndex(where: { $0.id == chosen }) else { continue }
                // Remembered, so that the next import knows who this is.
                people[index].rosterName = row.name
                id = chosen
            }
            for (day, shift) in days {
                if shift != nil || week.absence(id, day) == nil { week.set(shift, id, day) }
            }
        }
        if week != rotas[key] ?? WeekRota() { rotas[key] = week }
    }
}
