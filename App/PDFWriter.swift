import UIKit

/// Draws each day as a table on A4 landscape, shrinking to one page where it stays readable.
enum PDFWriter {
    private static let page = CGRect(x: 0, y: 0, width: 842, height: 595)
    private static let margin: CGFloat = 34

    /// The team's own sheet: one portrait page a day, shrunk as a whole if the day is long.
    static func document(_ pages: [SheetPage]) -> Data {
        let portrait = CGRect(x: 0, y: 0, width: 595, height: 842)
        return UIGraphicsPDFRenderer(bounds: portrait).pdfData { context in
            for sheet in pages {
                context.beginPage()
                draw(sheet, in: portrait.insetBy(dx: 18, dy: 36), context.cgContext)
            }
        }
    }

    private static func draw(_ sheet: SheetPage, in area: CGRect, _ context: CGContext) {
        // Excel's character widths, in points.
        let widths = sheet.widths.map { CGFloat($0 * 5.25 + 3.75) }
        let lefts = widths.indices.map { widths[..<$0].reduce(0, +) }
        let total = widths.reduce(0, +)
        let height = CGFloat(sheet.rows.reduce(0) { $0 + $1.height })
        let scale = min(1, area.width / total, area.height / max(1, height))
        context.saveGState()
        context.translateBy(x: area.minX + (area.width - total * scale) / 2, y: area.minY)
        context.scaleBy(x: scale, y: scale)
        context.setLineWidth(0.8)
        UIColor.black.setStroke()
        var y: CGFloat = 0
        for (number, row) in sheet.rows.enumerated() {
            for cell in row.cells {
                let style = cell.style
                let tall = CGFloat(sheet.rows[number..<number + cell.rows].reduce(0) { $0 + $1.height })
                var box = CGRect(x: lefts[cell.column], y: y, width: widths[cell.column], height: tall)
                for (edge, from, to) in [(SheetPage.Edges.left, CGPoint(x: box.minX, y: box.minY), CGPoint(x: box.minX, y: box.maxY)),
                                         (.right, CGPoint(x: box.maxX, y: box.minY), CGPoint(x: box.maxX, y: box.maxY)),
                                         (.top, CGPoint(x: box.minX, y: box.minY), CGPoint(x: box.maxX, y: box.minY)),
                                         (.bottom, CGPoint(x: box.minX, y: box.maxY), CGPoint(x: box.maxX, y: box.maxY))]
                where style.edges.contains(edge) {
                    context.strokeLineSegments(between: [from, to])
                }
                // As in Excel, free text runs on over empty cells beside it.
                if style.edges.isEmpty {
                    let next = row.cells.map(\.column).filter { $0 > cell.column }.min()
                    box.size.width = (next.map { lefts[$0] } ?? total) - box.minX
                }
                text(cell.text, size: CGFloat(style.size), bold: style.bold, color: .black,
                     in: box.insetBy(dx: 3, dy: 0), centered: true, underline: style.underline,
                     alignment: style.centered ? .center : .left)
            }
            y += CGFloat(row.height)
        }
        context.restoreGState()
    }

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
                text(cell.text, size: size, bold: cell.bold, color: cell.fill.needsWhiteText ? .white : .black,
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
    private static func text(_ value: String, size: CGFloat, bold: Bool, color: UIColor, in box: CGRect, centered: Bool = false,
                             underline: Bool = false, alignment: NSTextAlignment = .natural) {
        guard !value.isEmpty else { return }
        var size = size
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = alignment
        while true {
            let string = NSAttributedString(string: value, attributes: [
                .font: UIFont.systemFont(ofSize: size, weight: bold ? .semibold : .regular), .foregroundColor: color,
                .underlineStyle: underline ? NSUnderlineStyle.single.rawValue : 0, .paragraphStyle: paragraph,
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
