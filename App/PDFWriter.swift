import UIKit

/// Draws each day as a table on A4 landscape, shrinking to one page where it stays readable.
enum PDFWriter {
    private static let page = CGRect(x: 0, y: 0, width: 842, height: 595)
    private static let margin: CGFloat = 34

    static func document(_ tables: [ExportTable]) -> Data {
        UIGraphicsPDFRenderer(bounds: page).pdfData { context in
            for table in tables { draw(table, context) }
        }
    }

    private static func draw(_ table: ExportTable, _ context: UIGraphicsPDFRendererContext) {
        let isGrid = table.layout == .halfHourGrid
        let width = page.width - margin * 2
        let total = table.widths.reduce(0, +)
        let columns = table.widths.map { CGFloat($0 / total) * width }
        let size: CGFloat = isGrid ? 10.5 : 12
        let least: CGFloat = isGrid ? 15 : 34
        let ideal: CGFloat = isGrid ? 19 : 62
        let headerHeight: CGFloat = isGrid ? 32 : 28
        let notesHeight = CGFloat(table.notes.count) * 15
        let room = page.height - margin * 2 - 40 - headerHeight - notesHeight

        // A row must fit its longest cell, so people with many blocks get taller rows.
        func needed(_ row: [ExportTable.Cell]) -> CGFloat {
            let lines = row.map { $0.text.split(separator: "\n", omittingEmptySubsequences: false).count }.max() ?? 1
            return max(least, CGFloat(lines) * size * 1.25 + (isGrid ? 2 : 8))
        }
        let minimum = table.rows.map(needed)
        let spare = max(0, room - minimum.reduce(0, +)) / CGFloat(max(1, table.rows.count))
        let heights = minimum.map { min($0 + spare, max($0, ideal)) }

        var y: CGFloat = 0
        func startPage(continued: Bool) {
            context.beginPage()
            text(continued ? tr("{} (continued)", table.title) : table.title, size: 24, bold: true, color: .black,
                 in: CGRect(x: margin, y: margin, width: width, height: 32))
            y = margin + 40
            line(table.header, height: headerHeight)
        }
        func line(_ cells: [ExportTable.Cell], height: CGFloat) {
            var x = margin
            for (cell, column) in zip(cells, columns) {
                let box = CGRect(x: x, y: y, width: column, height: height)
                color(cell.fill).setFill()
                context.cgContext.fill(box)
                color(hex: "B9BDC7").setStroke()
                context.cgContext.setLineWidth(0.6)
                context.cgContext.stroke(box)
                let dark = cell.fill == .header || cell.fill == .dayHeader
                text(cell.text, size: size, bold: cell.bold, color: dark ? .white : .black,
                     in: box.insetBy(dx: 6, dy: 1), centered: true)
                x += column
            }
            y += height
        }

        startPage(continued: false)
        for (row, height) in zip(table.rows, heights) {
            if y + height > page.height - margin { startPage(continued: true) }
            line(row, height: height)
        }
        y += 6
        for note in table.notes {
            if y + 15 > page.height - margin / 2 { startPage(continued: true); y += 6 }
            text(note, size: 10.5, bold: false, color: .black, in: CGRect(x: margin, y: y, width: width, height: 15))
            y += 15
        }
    }

    /// Draws text, made smaller if it would not fit its box.
    private static func text(_ value: String, size: CGFloat, bold: Bool, color: UIColor, in box: CGRect, centered: Bool = false) {
        guard !value.isEmpty else { return }
        var size = size
        while true {
            let string = NSAttributedString(string: value, attributes: [
                .font: UIFont.systemFont(ofSize: size, weight: bold ? .semibold : .regular), .foregroundColor: color,
            ])
            let options: NSStringDrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
            let bounds = string.boundingRect(with: CGSize(width: box.width, height: .greatestFiniteMagnitude),
                                             options: options, context: nil)
            if bounds.height <= box.height || size <= 6 {
                let top = centered ? box.minY + max(0, (box.height - bounds.height) / 2) : box.minY
                string.draw(with: CGRect(x: box.minX, y: top, width: box.width, height: box.maxY - top),
                            options: options, context: nil)
                return
            }
            size -= 0.5
        }
    }

    private static func color(_ fill: ExportTable.Fill) -> UIColor { color(hex: fill.rawValue) }

    private static func color(hex: String) -> UIColor {
        let value = Int(hex, radix: 16) ?? 0
        return UIColor(red: CGFloat(value >> 16 & 0xFF) / 255, green: CGFloat(value >> 8 & 0xFF) / 255,
                       blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }
}
