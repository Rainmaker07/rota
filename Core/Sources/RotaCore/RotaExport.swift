import Foundation

extension RotaMaker {
    /// A made month as one table per week: people down the side, days across.
    func tables(_ month: String) -> [ExportTable] {
        let mondays = rotaMondays(month, calendar)
        return mondays.map { monday in
            let rota = rotas[dayKey(monday, calendar)] ?? WeekRota()
            let open = settings.openDays.sorted()
            let dates = open.map { day -> String in
                let parts = dayKey(calendar.date(byAdding: .day, value: day, to: monday) ?? monday, calendar).split(separator: "-")
                return "\(tr(dayNames[day])) \(parts[2]).\(parts[1])."
            }
            var iso = Calendar(identifier: .iso8601)
            iso.timeZone = calendar.timeZone
            let week = tr("Week {}", "\(iso.component(.weekOfYear, from: monday))")
            func short(_ minutes: Int) -> String {
                minutes % 60 == 0 ? "\(minutes / 60)" : String(format: "%d:%02d", minutes / 60, minutes % 60)
            }
            let rows = people.map { person -> [ExportTable.Cell] in
                var paid = 0
                let cells = open.map { day -> ExportTable.Cell in
                    if let absence = rota.absence(person.id, day) { return .init(text: absence.title, fill: .flexible) }
                    guard let shift = rota.shift(person.id, day) else { return .init(text: "") }
                    let span = settings.hours(shift)
                    paid += span.minutes - settings.breakLength(for: span)
                    return .init(text: "\(short(span.start))-\(short(span.end))")
                }
                return [.init(text: person.name, bold: true)] + cells + [.init(text: hoursNumber(paid))]
            }
            let headers = [tr("Name")] + dates + [tr("Hours")]
            return ExportTable(
                title: "\(tr("Rota")) · \(week)", sheetName: week, widths: [18] + open.map { _ in 14 } + [9],
                header: headers.map { .init(text: $0, fill: .header, bold: true) },
                rows: rows, notes: [], layout: .halfHourGrid)
        }
    }
}

/// Such as "37.5" or "-2", for a number of minutes.
func hoursNumber(_ minutes: Int) -> String {
    let hours = Double(minutes) / 60
    let text = hours == hours.rounded() ? "\(Int(hours))" : String(format: "%.2f", hours).replacingOccurrences(of: "0$", with: "", options: .regularExpression)
    return Language.current == .german ? text.replacingOccurrences(of: ".", with: ",") : text
}
