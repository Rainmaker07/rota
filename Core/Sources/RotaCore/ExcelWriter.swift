import Foundation

/// Writes a real .xlsx workbook (a zip of XML files) with one sheet per table.
enum ExcelWriter {
    static func workbook(_ tables: [ExportTable]) -> Data {
        package(names: tables.map(\.sheetName), styles: styles(main), sheets: tables.map { sheet($0, main) })
    }

    /// The team's own sheet, one per day.
    static func workbook(_ pages: [(name: String, page: SheetPage)]) -> Data {
        var styles: [SheetPage.Style] = []
        let sheets = pages.map { sheet($0.page, &styles) }
        return package(names: pages.map(\.name), styles: self.styles(styles), sheets: sheets)
    }

    private static let main = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"

    private static func package(names: [String], styles: String, sheets: [String]) -> Data {
        var zip = ZipWriter()
        let head = #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?>"# + "\n"
        let rel = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
        let package = "http://schemas.openxmlformats.org/package/2006"
        let numbers = names.indices.map { $0 + 1 }

        zip.add("[Content_Types].xml", head + "<Types xmlns=\"\(package)/content-types\">"
            + #"<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>"#
            + #"<Default Extension="xml" ContentType="application/xml"/>"#
            + #"<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>"#
            + #"<Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>"#
            + numbers.map { "<Override PartName=\"/xl/worksheets/sheet\($0).xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/>" }.joined()
            + "</Types>")
        zip.add("_rels/.rels", head + "<Relationships xmlns=\"\(package)/relationships\">"
            + "<Relationship Id=\"rId1\" Type=\"\(rel)/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>")
        zip.add("xl/workbook.xml", head + "<workbook xmlns=\"\(main)\" xmlns:r=\"\(rel)\"><sheets>"
            + zip2(numbers, names).map { "<sheet name=\"\(escape($1))\" sheetId=\"\($0)\" r:id=\"rId\($0)\"/>" }.joined()
            + "</sheets></workbook>")
        zip.add("xl/_rels/workbook.xml.rels", head + "<Relationships xmlns=\"\(package)/relationships\">"
            + numbers.map { "<Relationship Id=\"rId\($0)\" Type=\"\(rel)/worksheet\" Target=\"worksheets/sheet\($0).xml\"/>" }.joined()
            + "<Relationship Id=\"rId\(names.count + 1)\" Type=\"\(rel)/styles\" Target=\"styles.xml\"/></Relationships>")
        zip.add("xl/styles.xml", head + styles)
        for (number, sheet) in zip2(numbers, sheets) {
            zip.add("xl/worksheets/sheet\(number).xml", head + sheet)
        }
        return zip.finish()
    }

    private static func zip2<A, B>(_ a: [A], _ b: [B]) -> [(A, B)] { Array(Swift.zip(a, b)) }

    // Styles 0 and 1 are the default and the title. Then two per fill: normal and bold.
    private static func style(_ cell: ExportTable.Cell) -> Int {
        2 + ExportTable.Fill.allCases.firstIndex(of: cell.fill)! * 2 + (cell.bold ? 1 : 0)
    }

    private static func styles(_ namespace: String) -> String {
        let fills = ExportTable.Fill.allCases
        func font(_ size: Int, bold: Bool, color: String) -> String {
            "<font>\(bold ? "<b/>" : "")<sz val=\"\(size)\"/><color rgb=\"FF\(color)\"/><name val=\"Calibri\"/><family val=\"2\"/></font>"
        }
        let edge = ["left", "right", "top", "bottom"]
            .map { "<\($0) style=\"thin\"><color rgb=\"FFB9BDC7\"/></\($0)>" }.joined()
        var formats = "<xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\" xfId=\"0\"/>"
            + "<xf numFmtId=\"0\" fontId=\"3\" fillId=\"0\" borderId=\"0\" xfId=\"0\" applyFont=\"1\"/>"
        for (index, fill) in fills.enumerated() {
            let dark = fill.needsWhiteText
            for bold in [false, true] {
                formats += "<xf numFmtId=\"49\" fontId=\"\(dark ? 2 : bold ? 1 : 0)\" fillId=\"\(index + 2)\" borderId=\"1\" xfId=\"0\" applyNumberFormat=\"1\" applyFont=\"1\" applyFill=\"1\" applyBorder=\"1\" applyAlignment=\"1\"><alignment vertical=\"center\" wrapText=\"1\"/></xf>"
            }
        }
        return "<styleSheet xmlns=\"\(namespace)\">"
            + "<fonts count=\"4\">" + font(11, bold: false, color: "111111") + font(11, bold: true, color: "111111")
            + font(11, bold: true, color: "FFFFFF") + font(18, bold: true, color: "111111") + "</fonts>"
            + "<fills count=\"\(fills.count + 2)\"><fill><patternFill patternType=\"none\"/></fill><fill><patternFill patternType=\"gray125\"/></fill>"
            + fills.map { "<fill><patternFill patternType=\"solid\"><fgColor rgb=\"FF\($0.rawValue)\"/><bgColor indexed=\"64\"/></patternFill></fill>" }.joined()
            + "</fills><borders count=\"2\"><border><left/><right/><top/><bottom/><diagonal/></border><border>\(edge)<diagonal/></border></borders>"
            + "<cellStyleXfs count=\"1\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\"/></cellStyleXfs>"
            + "<cellXfs count=\"\(2 + fills.count * 2)\">\(formats)</cellXfs>"
            + "<cellStyles count=\"1\"><cellStyle name=\"Normal\" xfId=\"0\" builtinId=\"0\"/></cellStyles></styleSheet>"
    }

    private static func sheet(_ table: ExportTable, _ namespace: String) -> String {
        func text(_ value: String, _ column: Int, _ row: Int, _ style: Int) -> String {
            "<c r=\"\(columnName(column))\(row)\" s=\"\(style)\" t=\"inlineStr\"><is><t xml:space=\"preserve\">\(escape(value))</t></is></c>"
        }
        let scale = table.layout == .daySheet ? 1.3 : 1.15
        func row(_ number: Int, _ cells: [ExportTable.Cell], least: Int) -> String {
            // Long names wrap, so count the lines they will need.
            let lines = Swift.zip(cells, table.widths).map { cell, width in
                cell.text.split(separator: "\n", omittingEmptySubsequences: false)
                    .reduce(0) { $0 + max(1, Int((Double($1.count) / (width * scale - 1)).rounded(.up))) }
            }.max() ?? 1
            return "<row r=\"\(number)\" ht=\"\(max(least, lines * 15 + 6))\" customHeight=\"1\">"
                + cells.enumerated().map { text($1.text, $0, number, style($1)) }.joined() + "</row>"
        }
        var body = "<row r=\"1\" ht=\"28\" customHeight=\"1\">\(text(table.title, 0, 1, 1))</row>"
        body += row(2, table.header, least: 22)
        for (index, cells) in table.rows.enumerated() { body += row(index + 3, cells, least: 19) }
        for (index, note) in table.notes.enumerated() {
            let number = table.rows.count + 4 + index
            body += "<row r=\"\(number)\">\(text(note, 0, number, 0))</row>"
        }
        return "<worksheet xmlns=\"\(namespace)\"><sheetPr><pageSetUpPr fitToPage=\"1\"/></sheetPr>"
            + "<sheetViews><sheetView workbookViewId=\"0\" showGridLines=\"0\"><pane xSplit=\"1\" ySplit=\"2\" topLeftCell=\"B3\" activePane=\"bottomRight\" state=\"frozen\"/></sheetView></sheetViews>"
            + "<cols>" + table.widths.enumerated().map { "<col min=\"\($0 + 1)\" max=\"\($0 + 1)\" width=\"\($1 * scale)\" customWidth=\"1\"/>" }.joined() + "</cols>"
            + "<sheetData>\(body)</sheetData>"
            + "<pageMargins left=\"0.4\" right=\"0.4\" top=\"0.4\" bottom=\"0.4\" header=\"0.2\" footer=\"0.2\"/>"
            + "<pageSetup paperSize=\"9\" orientation=\"landscape\" fitToWidth=\"1\" fitToHeight=\"1\"/></worksheet>"
    }

    private static func styles(_ used: [SheetPage.Style]) -> String {
        struct Font: Hashable { var size: Double, bold: Bool, underline: Bool }
        var fonts = [Font(size: 11, bold: false, underline: false)], borders: [SheetPage.Edges] = [[]]
        func index<T: Equatable>(_ item: T, in list: inout [T]) -> Int {
            if let index = list.firstIndex(of: item) { return index }
            list.append(item)
            return list.count - 1
        }
        var formats = "<xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\" xfId=\"0\"/>"
        for style in used {
            let font = index(Font(size: style.size, bold: style.bold, underline: style.underline), in: &fonts)
            let border = index(style.edges, in: &borders)
            // Boxed names and times wrap. A long task line gets smaller instead, to stay on its line.
            let alignment = style.centered ? "horizontal=\"center\" vertical=\"center\" wrapText=\"1\""
                : style.edges.isEmpty ? "vertical=\"center\"" : "vertical=\"center\" shrinkToFit=\"1\""
            formats += "<xf numFmtId=\"49\" fontId=\"\(font)\" fillId=\"0\" borderId=\"\(border)\" xfId=\"0\" applyNumberFormat=\"1\" applyFont=\"1\" applyBorder=\"1\" applyAlignment=\"1\"><alignment \(alignment)/></xf>"
        }
        let fontList = fonts.map {
            "<font>\($0.bold ? "<b/>" : "")\($0.underline ? "<u/>" : "")<sz val=\"\($0.size)\"/><color rgb=\"FF000000\"/><name val=\"Calibri\"/><family val=\"2\"/></font>"
        }.joined()
        let borderList = borders.map { edges in
            "<border>" + [("left", SheetPage.Edges.left), ("right", .right), ("top", .top), ("bottom", .bottom)].map { name, edge in
                edges.contains(edge) ? "<\(name) style=\"thin\"><color rgb=\"FF000000\"/></\(name)>" : "<\(name)/>"
            }.joined() + "<diagonal/></border>"
        }.joined()
        return "<styleSheet xmlns=\"\(main)\">"
            + "<fonts count=\"\(fonts.count)\">\(fontList)</fonts>"
            + "<fills count=\"2\"><fill><patternFill patternType=\"none\"/></fill><fill><patternFill patternType=\"gray125\"/></fill></fills>"
            + "<borders count=\"\(borders.count)\">\(borderList)</borders>"
            + "<cellStyleXfs count=\"1\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\"/></cellStyleXfs>"
            + "<cellXfs count=\"\(used.count + 1)\">\(formats)</cellXfs>"
            + "<cellStyles count=\"1\"><cellStyle name=\"Normal\" xfId=\"0\" builtinId=\"0\"/></cellStyles></styleSheet>"
    }

    private static func sheet(_ page: SheetPage, _ styles: inout [SheetPage.Style]) -> String {
        var cells = page.rows.map { _ in [Int: String]() }
        var merges: [String] = []
        for (number, row) in page.rows.enumerated() {
            for cell in row.cells {
                if !styles.contains(cell.style) { styles.append(cell.style) }
                let style = styles.firstIndex(of: cell.style)! + 1
                let column = columnName(cell.column)
                if cell.rows > 1 { merges.append("\(column)\(number + 1):\(column)\(number + cell.rows)") }
                // The cells under a merged one carry its border.
                for below in 0..<cell.rows {
                    let name = "\(column)\(number + below + 1)"
                    cells[number + below][cell.column] = below == 0 && !cell.text.isEmpty
                        ? "<c r=\"\(name)\" s=\"\(style)\" t=\"inlineStr\"><is><t xml:space=\"preserve\">\(escape(cell.text))</t></is></c>"
                        : "<c r=\"\(name)\" s=\"\(style)\"/>"
                }
            }
        }
        let body = page.rows.enumerated().map { number, row in
            "<row r=\"\(number + 1)\" ht=\"\(row.height)\" customHeight=\"1\">"
                + cells[number].sorted { $0.key < $1.key }.map(\.value).joined() + "</row>"
        }.joined()
        let columns = page.widths.enumerated().map { index, width in
            "<col min=\"\(index + 1)\" max=\"\(index + 1)\" width=\"\(width)\" customWidth=\"1\"/>"
        }.joined()
        let merged = merges.map { "<mergeCell ref=\"\($0)\"/>" }.joined()
        var xml = "<worksheet xmlns=\"\(main)\"><sheetPr><pageSetUpPr fitToPage=\"1\"/></sheetPr>"
        xml += "<sheetViews><sheetView workbookViewId=\"0\" showGridLines=\"0\"/></sheetViews>"
        xml += "<cols>\(columns)</cols><sheetData>\(body)</sheetData>"
        if !merges.isEmpty { xml += "<mergeCells count=\"\(merges.count)\">\(merged)</mergeCells>" }
        xml += "<pageMargins left=\"0.25\" right=\"0.25\" top=\"0.5\" bottom=\"0.5\" header=\"0.2\" footer=\"0.2\"/>"
        xml += "<pageSetup paperSize=\"9\" orientation=\"portrait\" fitToWidth=\"1\" fitToHeight=\"1\"/></worksheet>"
        return xml
    }

    static func columnName(_ index: Int) -> String {
        var number = index + 1, name = ""
        while number > 0 {
            name = String(UnicodeScalar(UInt8(65 + (number - 1) % 26))) + name
            number = (number - 1) / 26
        }
        return name
    }

    private static func escape(_ text: String) -> String {
        // XML 1.0 does not allow most control characters, even escaped.
        String(String.UnicodeScalarView(text.unicodeScalars.filter { $0.value >= 32 || $0 == "\n" || $0 == "\t" }))
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}

/// The smallest zip that Excel accepts: files stored without compression.
struct ZipWriter {
    private var data = Data()
    private var directory = Data()
    private var count: UInt16 = 0

    mutating func add(_ name: String, _ text: String) {
        let body = Data(text.utf8), path = Data(name.utf8)
        let offset = UInt32(data.count)
        var common = Data()
        common.little(UInt16(20))          // version needed
        common.little(UInt16(0x0800))      // names are UTF-8
        common.little(UInt16(0))           // stored
        common.little(UInt16(0))           // time
        common.little(UInt16(0x21))        // 1 January 1980
        common.little(Self.crc32(body))
        common.little(UInt32(body.count))
        common.little(UInt32(body.count))
        common.little(UInt16(path.count))
        common.little(UInt16(0))           // no extra field

        data.little(UInt32(0x0403_4b50))
        data.append(common); data.append(path); data.append(body)

        directory.little(UInt32(0x0201_4b50))
        directory.little(UInt16(20))
        directory.append(common)
        directory.little(UInt16(0)); directory.little(UInt16(0)); directory.little(UInt16(0))
        directory.little(UInt32(0)); directory.little(offset)
        directory.append(path)
        count += 1
    }

    mutating func finish() -> Data {
        var result = data
        result.append(directory)
        result.little(UInt32(0x0605_4b50))
        result.little(UInt16(0)); result.little(UInt16(0))
        result.little(count); result.little(count)
        result.little(UInt32(directory.count)); result.little(UInt32(data.count))
        result.little(UInt16(0))
        return result
    }

    private static let table: [UInt32] = (0..<256).map { index in
        (0..<8).reduce(UInt32(index)) { value, _ in value & 1 == 1 ? 0xEDB8_8320 ^ (value >> 1) : value >> 1 }
    }

    static func crc32(_ data: Data) -> UInt32 {
        ~data.reduce(~UInt32(0)) { table[Int(($0 ^ UInt32($1)) & 0xFF)] ^ ($0 >> 8) }
    }
}

private extension Data {
    mutating func little<T: FixedWidthInteger>(_ value: T) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }
}
