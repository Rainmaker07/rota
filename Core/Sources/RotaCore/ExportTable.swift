import Foundation

/// One exported day as rows and cells. The PDF and the Excel file are both drawn from this.
struct ExportTable {
    /// The app's timeline uses the same colours.
    enum Fill: String, CaseIterable {
        case none = "FFFFFF", header = "1F2430", customers = "2447D8", office = "D5DCF8"
        case pause = "FFB224", task = "0F7B6C", flexible = "EEF0F3", tint = "EDF1FF"

        var needsWhiteText: Bool { self == .header || self == .customers || self == .task }
    }

    struct Cell {
        var text: String
        var fill: Fill = .none
        var bold = false
    }

    var title: String
    var sheetName: String
    /// Relative column widths.
    var widths: [Double]
    var header: [Cell]
    var rows: [[Cell]]
    var notes: [String]
    var layout: ExportLayout
}

enum ExportLayout: String, CaseIterable, Identifiable {
    /// `own` is drawn from a `SheetPage`, the other two from a table.
    case own, daySheet, halfHourGrid

    var id: String { rawValue }
    var title: String {
        switch self {
        case .own: return tr("My sheet")
        case .daySheet: return tr("Day sheet")
        case .halfHourGrid: return tr("Half-hour grid")
        }
    }

    func table(_ plan: DayPlan, title: String, sheetName: String) -> ExportTable {
        let title = plan.event == true ? "\(title) · EVT" : title
        return self != .halfHourGrid
            ? Self.daySheet(plan, title: title, sheetName: sheetName)
            : Self.grid(plan, title: title, sheetName: sheetName)
    }

    private static func daySheet(_ plan: DayPlan, title: String, sheetName: String) -> ExportTable {
        func times(_ spans: [TimeSpan]) -> String { spans.map(\.text).joined(separator: "\n") }
        let hasFlexible = plan.people.contains { !$0.spans(.flexible).isEmpty }
        let titles = [tr("Name"), tr("Task"), tr("Customers"), tr("Break"), tr("Back office")] + (hasFlexible ? [tr("Flexible")] : [])
        return ExportTable(
            title: title, sheetName: sheetName, widths: hasFlexible ? [16, 22, 16, 14, 16, 16] : [17, 22, 18, 16, 27],
            header: titles.map { .init(text: $0, fill: .header, bold: true) },
            rows: plan.people.map { person in
                [
                    .init(text: ([person.name, person.hours.text] + [person.floor?.name, person.area?.name].compactMap { $0 }).joined(separator: "\n"), bold: true),
                    .init(text: (person.taskTexts + person.tidyTexts + person.moveTexts).joined(separator: "\n")),
                    .init(text: times(person.spans(.customers)), fill: .tint, bold: true),
                    .init(text: times(person.spans(.breakTime)), bold: true),
                    .init(text: times(person.spans(.backOffice))),
                ] + (hasFlexible ? [.init(text: times(person.spans(.flexible)))] : [])
            },
            notes: plan.problems.map(\.text), layout: .daySheet)
    }

    private static func grid(_ plan: DayPlan, title: String, sheetName: String) -> ExportTable {
        let first = (plan.people.map(\.hours.start).min() ?? 0) / 30 * 30
        let last = plan.people.map(\.hours.end).max() ?? 0
        var rows = stride(from: first, to: last, by: 30).map { start -> [ExportTable.Cell] in
            [.init(text: clock(start))] + plan.people.map { person in
                let inside = person.blocks.filter { $0.span.start < start + 30 && $0.span.end > start }
                guard let main = inside.first(where: { $0.activity == .breakTime })
                    ?? inside.first(where: { $0.activity == .task }) ?? inside.first else { return .init(text: "") }
                // A half hour can hold two things when something starts at quarter past.
                let text = inside.count == 1 ? main.title : inside.map {
                    $0.span.start > start ? "\($0.title) \(clock($0.span.start))" : $0.title
                }.joined(separator: "\n")
                return .init(text: text, fill: fill(main.activity),
                             bold: main.activity == .breakTime || main.activity == .task)
            }
        }
        // Tasks without a set length have no half hour to sit in, so they get a row of their own.
        if plan.people.contains(where: { !$0.duties.isEmpty || !$0.tidy.isEmpty || !$0.moves.isEmpty }) {
            rows.insert([.init(text: tr("Tasks"), bold: true)] + plan.people.map { person in
                let texts = person.duties.map(\.text) + person.tidyTexts + person.moveTexts
                return .init(text: texts.joined(separator: "\n"), fill: texts.isEmpty ? .none : .task, bold: true)
            }, at: 0)
        }
        return ExportTable(
            title: title, sheetName: sheetName, widths: [9] + plan.people.map { _ in 16 },
            header: [.init(text: tr("Time"), fill: .header, bold: true)]
                + plan.people.map { .init(text: ([$0.name, $0.hours.text] + [$0.floor?.name, $0.area?.name].compactMap { $0 }).joined(separator: "\n"), fill: .header, bold: true) },
            rows: rows, notes: plan.problems.map(\.text), layout: .halfHourGrid)
    }

    private static func fill(_ activity: Activity) -> ExportTable.Fill {
        switch activity {
        case .customers: return .customers
        case .backOffice: return .office
        case .breakTime: return .pause
        case .task: return .task
        case .flexible: return .flexible
        }
    }
}
