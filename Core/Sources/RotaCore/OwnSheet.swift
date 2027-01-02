import Foundation

// The team's own day sheet: one block per person with their tasks line by line, and the morning
// and evening lists underneath. The Excel file and the PDF are both drawn from this.

struct SheetPage {
    struct Edges: OptionSet, Hashable {
        let rawValue: Int
        static let left = Edges(rawValue: 1), right = Edges(rawValue: 2), top = Edges(rawValue: 4), bottom = Edges(rawValue: 8)
        static let all: Edges = [.left, .right, .top, .bottom]
    }

    struct Style: Hashable {
        var size = 12.0
        var bold = false
        var underline = false
        var centered = false
        var edges: Edges = []
    }

    struct Cell {
        var column: Int
        var text = ""
        var style = Style()
        /// How many rows it reaches down over.
        var rows = 1
    }

    struct Row {
        var height: Double
        var cells: [Cell] = []
    }

    /// Column widths in characters, as Excel counts them.
    var widths = [27.3, 13.4, 15.9, 15.9, 14.1, 70]
    var rows: [Row] = []
}

extension SheetPage {
    /// Each person has at least this many task lines, so there is room to write.
    private static let leastLines = 5

    init(_ plan: DayPlan, date: String, settings: Settings, floor: Floor? = nil) {
        let showingTime = Set(settings.tasks.filter(\.showsTime).map(\.id))
        func short(_ minutes: Int) -> String {
            minutes % 60 == 0 ? "\(minutes / 60)" : String(format: "%d:%02d", minutes / 60, minutes % 60)
        }
        func span(_ span: TimeSpan) -> String { "\(short(span.start))-\(short(span.end))" }
        func times(_ spans: [TimeSpan]) -> String { spans.map(span).joined(separator: " & ") }

        let title = Style(size: 14, bold: true, underline: true)
        rows.append(Row(height: 28.5, cells: [
            Cell(column: 0, text: ([tr("Daily staff plan")] + [floor?.name].compactMap { $0 }).joined(separator: " · "),
                 style: title),
            Cell(column: 1, text: plan.event == true ? "\(date) · EVT" : date, style: title),
        ]))
        rows.append(Row(height: 7.5))
        let heads = [tr("Name"), tr("Duty"), tr("Break"), tr("Customers"), tr("Office"), tr("Tasks")]
        rows.append(Row(height: 20.25, cells: heads.enumerated().map { column, text in
            Cell(column: column, text: text,
                 style: Style(size: 11, bold: true, underline: true, centered: column < 5, edges: .all))
        }))

        // Earliest first, as on the paper sheet.
        // A floor's page has its own people. Anyone without a floor goes on the first page.
        let first = settings.activeFloors.first?.id
        let onPage = plan.people.filter { floor == nil || ($0.floor?.id ?? first) == floor?.id }
        let people = onPage.enumerated().sorted { ($0.element.hours.start, $0.offset) < ($1.element.hours.start, $1.offset) }
        for person in people.map(\.element) {
            // Only the chosen tasks get their time, in front as on the paper sheet.
            var tasks = person.orderedTasks.map { task in
                guard let start = task.start, let id = task.taskID, showingTime.contains(id) else { return taskName(task.title) }
                return String(format: "%d:%02d ", start / 60, start % 60) + taskName(task.title)
            }
            if !person.tidy.isEmpty { tasks.append(tr("Tidy-up {}", person.tidy.map(\.name).joined(separator: " & "))) }
            tasks += person.moves.map { "\(span($0.span)) → \($0.floor.name)" }
            // The area heads the list, and stays a line of its own when there is none.
            let lines = [person.area?.name ?? ""] + tasks
            let count = max(Self.leastLines, lines.count)
            let boxed = [person.name, span(person.hours), times(person.spans(.breakTime)),
                         times(person.spans(.customers)), times(person.spans(.backOffice))]
            for line in 0..<count {
                var row = Row(height: 22.5)
                if line == 0 {
                    row.cells = boxed.enumerated().map { column, text in
                        Cell(column: column, text: text, style: Style(centered: true, edges: .all), rows: count)
                    }
                }
                var edges: Edges = [.left, .right]
                if line == 0 { edges.insert(.top) }
                if line == count - 1 { edges.insert(.bottom) }
                row.cells.append(Cell(column: 5, text: line < lines.count ? lines[line] : "",
                                      style: Style(bold: line == 0, edges: edges)))
                rows.append(row)
            }
        }

        // Who comes over from elsewhere.
        let visits = plan.people.flatMap { person in
            person.moves.filter { $0.floor.id == floor?.id && person.floor?.id != floor?.id }.map {
                (start: $0.span.start, text: "\(span($0.span)) \(person.name) (\(person.floor?.name ?? ""))")
            }
        }.sorted { $0.start < $1.start }
        if !visits.isEmpty {
            rows.append(Row(height: 24))
            rows.append(Row(height: 18, cells: [Cell(column: 0, text: tr("Cover from other floors"), style: Style(bold: true))]))
            rows += visits.map { Row(height: 15, cells: [Cell(column: 0, text: $0.text, style: Style(size: 11))]) }
        }

        func list(_ items: [String]) -> [String] {
            items.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
        let mornings = list(settings.morningList + (floor?.morningList ?? []))
        let evenings = list(settings.eveningList + (floor?.eveningList ?? []))
        guard !mornings.isEmpty || !evenings.isEmpty else { return }
        let plain = Style(size: 11), heading = Style(size: 11, bold: true)
        rows.append(Row(height: 24))
        rows.append(Row(height: 18, cells: [
            Cell(column: 0, text: tr("Tasks (cross off when done)"), style: Style(bold: true)),
            Cell(column: 2, text: tr("Evenings"), style: heading),
        ]))
        rows.append(Row(height: 8))
        let left = [(tr("Mornings"), heading)] + mornings.map { ($0, plain) }
        for line in 0..<max(left.count, evenings.count) {
            var row = Row(height: 15)
            if line < left.count { row.cells.append(Cell(column: 0, text: left[line].0, style: left[line].1)) }
            if line < evenings.count { row.cells.append(Cell(column: 2, text: evenings[line], style: plain)) }
            rows.append(row)
        }
    }
}
