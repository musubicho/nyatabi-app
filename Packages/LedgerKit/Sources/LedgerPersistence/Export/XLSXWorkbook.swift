import Foundation
import zlib

// Small OOXML writer for this report. Text is always inlineStr, never inferred as a formula.
// ponytail: ZIP STORE avoids a new archive dependency; reject ZIP64-sized reports instead of truncating.
struct XLSXWorkbook {
    struct Cell {
        var text: String?
        var number: Decimal?
        var formula: String?
        var style = 0
        static func text(_ value: String, _ style: Int = 0) -> Self { Self(text: value, style: style) }
        static func number(_ value: Decimal, _ style: Int = 1) -> Self { Self(number: value, style: style) }
        static func formula(_ value: String, cached: Decimal, style: Int = 1) -> Self {
            Self(number: cached, formula: value, style: style)
        }
        static func formula(_ value: String, text: String, style: Int = 0) -> Self {
            Self(text: text, formula: value, style: style)
        }
    }
    final class Sheet {
        var name: String
        var widths: [Double]
        var rows: [Int: [Int: Cell]] = [:]
        var heights: [Int: Double] = [:]
        var children: Set<Int> = []
        var hiddenColumns: Set<Int> = []
        var merges: [String] = []
        var validations: [(range: String, type: String, formula: String)] = []
        var freeze = "C6"
        init(_ name: String, widths: [Double]) { self.name = name; self.widths = widths }
        subscript(_ row: Int, _ col: Int) -> Cell? {
            get { rows[row]?[col] }
            set { rows[row, default: [:]][col] = newValue }
        }
        func title(_ row: Int, _ text: String, through col: Int, style: Int = 2) {
            self[row, 1] = .text(text, style); heights[row] = style == 2 ? 42 : 28
            if col > 1 { merges.append("A\(row):\(XLSXWorkbook.column(col))\(row)") }
        }
        func header(_ row: Int, _ labels: [String], numeric: Set<Int> = []) {
            heights[row] = 34
            for (index, label) in labels.enumerated() { self[row, index + 1] = .text(label, numeric.contains(index + 1) ? 5 : 4) }
        }
    }
    var sheets: [Sheet]
    var names: [String: String] = [:]

    static func column(_ index: Int) -> String {
        var value = index; var result = ""
        while value > 0 { value -= 1; result = String(UnicodeScalar(UInt8(65 + value % 26))) + result; value /= 26 }
        return result
    }
    static func escape(_ value: String) -> String {
        let clean = String(String.UnicodeScalarView(value.unicodeScalars.filter { $0.value == 9 || $0.value == 10 || $0.value == 13 || ($0.value >= 32 && $0.value != 0xFFFE && $0.value != 0xFFFF) }))
        return clean.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;").replacingOccurrences(of: "'", with: "&apos;")
    }
    static func numeric(_ value: Decimal) -> String { NSDecimalNumber(decimal: value).stringValue }

    func data() throws -> Data {
        let main = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
        let rel = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
        let package = "http://schemas.openxmlformats.org/package/2006/relationships"
        var entries: [(String, String)] = []
        entries.append(("[Content_Types].xml", """
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>\(sheets.indices.map { "<Override PartName=\"/xl/worksheets/sheet\($0 + 1).xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/>" }.joined())</Types>
        """))
        entries.append(("_rels/.rels", "<Relationships xmlns=\"\(package)\"><Relationship Id=\"rId1\" Type=\"\(rel)/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>"))
        entries.append(("xl/workbook.xml", """
        <workbook xmlns="\(main)" xmlns:r="\(rel)"><bookViews><workbookView activeTab="1"/></bookViews><sheets>\(sheets.enumerated().map { "<sheet name=\"\(Self.escape($1.name))\" sheetId=\"\($0 + 1)\" r:id=\"rId\($0 + 1)\"/>" }.joined())</sheets><definedNames>\(names.sorted(by: { $0.key < $1.key }).map { "<definedName name=\"\(Self.escape($0.key))\">\(Self.escape($0.value))</definedName>" }.joined())</definedNames><calcPr calcId="191029" fullCalcOnLoad="1"/></workbook>
        """))
        entries.append(("xl/_rels/workbook.xml.rels", "<Relationships xmlns=\"\(package)\">" + sheets.indices.map { "<Relationship Id=\"rId\($0 + 1)\" Type=\"\(rel)/worksheet\" Target=\"worksheets/sheet\($0 + 1).xml\"/>" }.joined() + "<Relationship Id=\"styles\" Type=\"\(rel)/styles\" Target=\"styles.xml\"/></Relationships>"))
        entries.append(("xl/styles.xml", Self.styles))
        for (index, sheet) in sheets.enumerated() {
            try Task.checkCancellation()
            guard sheet.widths.count <= 16_384, (sheet.rows.keys.max() ?? 1) <= 1_048_576 else { throw LedgerExportError.tooLarge(.sheetBounds) }
            var xml = "<worksheet xmlns=\"\(main)\"><sheetPr><outlinePr summaryBelow=\"0\"/></sheetPr><sheetViews><sheetView showGridLines=\"0\" workbookViewId=\"0\" zoomScale=\"90\"><pane xSplit=\"2\" ySplit=\"5\" topLeftCell=\"\(sheet.freeze)\" activePane=\"bottomRight\" state=\"frozen\"/></sheetView></sheetViews><sheetFormatPr defaultRowHeight=\"27\"/><cols>"
            for (col, width) in sheet.widths.enumerated() {
                xml += "<col min=\"\(col + 1)\" max=\"\(col + 1)\" width=\"\(width)\" customWidth=\"1\" hidden=\"\(sheet.hiddenColumns.contains(col + 1) ? 1 : 0)\"/>"
            }
            xml += "</cols><sheetData>"
            for row in sheet.rows.keys.sorted() {
                try Task.checkCancellation()
                xml += "<row r=\"\(row)\" ht=\"\(sheet.heights[row] ?? 27)\" customHeight=\"1\" outlineLevel=\"\(sheet.children.contains(row) ? 1 : 0)\">"
                for (col, cell) in (sheet.rows[row] ?? [:]).sorted(by: { $0.key < $1.key }) {
                    if let text = cell.text, text.utf16.count > 32_767 { throw LedgerExportError.tooLarge(.cellText) }
                    let ref = "\(Self.column(col))\(row)"
                    if let formula = cell.formula {
                        guard formula.utf16.count <= 8192 else { throw LedgerExportError.tooLarge(.formulaLength) }
                        xml += "<c r=\"\(ref)\" s=\"\(cell.style)\"\(cell.text == nil ? "" : " t=\"str\"")><f>\(Self.escape(formula))</f><v>\(cell.text.map(Self.escape) ?? Self.numeric(cell.number ?? 0))</v></c>"
                    } else if let number = cell.number {
                        xml += "<c r=\"\(ref)\" s=\"\(cell.style)\"><v>\(Self.numeric(number))</v></c>"
                    } else {
                        xml += "<c r=\"\(ref)\" s=\"\(cell.style)\" t=\"inlineStr\"><is><t xml:space=\"preserve\">\(Self.escape(cell.text ?? ""))</t></is></c>"
                    }
                }
                xml += "</row>"
            }
            xml += "</sheetData>"
            if !sheet.merges.isEmpty { xml += "<mergeCells count=\"\(sheet.merges.count)\">" + sheet.merges.map { "<mergeCell ref=\"\($0)\"/>" }.joined() + "</mergeCells>" }
            if !sheet.validations.isEmpty {
                xml += "<dataValidations count=\"\(sheet.validations.count)\">" + sheet.validations.map {
                    "<dataValidation type=\"\($0.type)\" operator=\"greaterThanOrEqual\" allowBlank=\"0\" showErrorMessage=\"1\" errorTitle=\"\(Self.escape(String(localized: "Check your input", bundle: .module)))\" error=\"\(Self.escape(String(localized: "Enter a valid number or choose from the list.", bundle: .module)))\" sqref=\"\($0.range)\"><formula1>\(Self.escape($0.formula))</formula1></dataValidation>"
                }.joined() + "</dataValidations>"
            }
            xml += "<pageMargins left=\"0.3\" right=\"0.3\" top=\"0.4\" bottom=\"0.4\" header=\"0.2\" footer=\"0.2\"/><pageSetup paperSize=\"8\" orientation=\"landscape\" fitToWidth=\"1\" fitToHeight=\"0\"/></worksheet>"
            entries.append(("xl/worksheets/sheet\(index + 1).xml", xml))
        }
        return try Self.zip(entries)
    }

    private static func zip(_ entries: [(String, String)]) throws -> Data {
        var data = Data(); var directory = Data()
        func append(_ value: UInt32, bytes: Int, to data: inout Data) {
            for shift in 0..<bytes { data.append(UInt8(truncatingIfNeeded: value >> (shift * 8))) }
        }
        for (path, xml) in entries {
            try Task.checkCancellation()
            let name = Data(path.utf8); let body = Data(("<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>" + xml).utf8)
            guard body.count < Int(UInt32.max), data.count + body.count + 65536 < Int(UInt32.max) else { throw LedgerExportError.tooLarge(.archiveSize) }
            let crc = body.withUnsafeBytes { UInt32(crc32(0, $0.bindMemory(to: Bytef.self).baseAddress, uInt(body.count))) }
            let offset = UInt32(data.count); let size = UInt32(body.count)
            for (v, n) in [(UInt32(0x04034b50),4),(20,2),(0,2),(0,2),(0,2),(33,2),(crc,4),(size,4),(size,4),(UInt32(name.count),2),(0,2)] { append(v, bytes:n, to:&data) }
            data.append(name); data.append(body)
            for (v, n) in [(UInt32(0x02014b50),4),(20,2),(20,2),(0,2),(0,2),(0,2),(33,2),(crc,4),(size,4),(size,4),(UInt32(name.count),2),(0,2),(0,2),(0,2),(0,2),(0,4),(offset,4)] { append(v, bytes:n, to:&directory) }
            directory.append(name)
        }
        let offset = UInt32(data.count);data.append(directory)
        for (v, n) in [(UInt32(0x06054b50),4),(0,2),(0,2),(UInt32(entries.count),2),(UInt32(entries.count),2),(UInt32(directory.count),4),(offset,4),(0,2)] { append(v, bytes:n, to:&data) }
        return data
    }

    private static let styles: String = {
        let format = { (digits: Int) in "#,##0" + (digits > 0 ? "." + String(repeating: "0", count: digits) : "") }
        let formats = [format(2),format(0),format(3),"0.########"]
        let fonts = [(11,false,"302D29"),(26,true,"302D29"),(11,false,"82786E"),(11,true,"302D29")]
        // font, fill, format, alignment
        let styles: [(Int,Int,Int,String)] = [(0,0,0,"left"),(0,0,164,"right"),(1,0,0,"left"),(2,0,0,"left"),(3,2,0,"left"),(3,2,0,"right"),(3,2,0,"left"),(3,2,164,"right"),(0,0,165,"right"),(0,0,167,"right"),(0,0,166,"right"),(1,0,164,"right"),(3,2,165,"right"),(3,2,166,"right"),(2,0,0,"right")]
        return "<styleSheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><numFmts count=\"4\">" + formats.enumerated().map { "<numFmt numFmtId=\"\(164 + $0)\" formatCode=\"\(escape($1 + ";[Red](" + $1 + ");\"—\""))\"/>" }.joined() + "</numFmts><fonts count=\"4\">" + fonts.map { "<font><sz val=\"\($0.0)\"/><color rgb=\"FF\($0.2)\"/><name val=\"PingFang SC\"/>\($0.1 ? "<b/>" : "")</font>" }.joined() + "</fonts><fills count=\"3\"><fill><patternFill patternType=\"none\"/></fill><fill><patternFill patternType=\"gray125\"/></fill><fill><patternFill patternType=\"solid\"><fgColor rgb=\"FFF7F1EA\"/><bgColor indexed=\"64\"/></patternFill></fill></fills><borders count=\"1\"><border/></borders><cellStyleXfs count=\"1\"><xf/></cellStyleXfs><cellXfs count=\"\(styles.count)\">" + styles.map { "<xf numFmtId=\"\($0.2)\" fontId=\"\($0.0)\" fillId=\"\($0.1)\" borderId=\"0\" xfId=\"0\" applyAlignment=\"1\" applyNumberFormat=\"1\"><alignment horizontal=\"\($0.3)\" vertical=\"center\"/></xf>" }.joined() + "</cellXfs><cellStyles count=\"1\"><cellStyle name=\"Normal\" xfId=\"0\" builtinId=\"0\"/></cellStyles></styleSheet>"
    }()
}
