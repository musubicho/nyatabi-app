import Foundation

// Reads the cell text of every sheet in an xlsx workbook: values as Excel stores them, with dates formatted.
enum XLSXReader {
    static func read(_ data: Data) throws -> TableDocument {
        // Old binary .xls and password-protected workbooks are OLE compound files, not ZIP.
        if data.starts(with: [0xD0, 0xCF, 0x11, 0xE0]) { throw TableFileError.unsupported }
        let zip = try ZipArchive(data)
        guard let workbookData = try zip.read("xl/workbook.xml") else { throw TableFileError.unreadable }
        let workbook = try parse(workbookData, WorkbookHandler())
        let relations = try zip.read("xl/_rels/workbook.xml.rels").map { try parse($0, RelationsHandler()).targets } ?? [:]
        let sharedPath = relations.first { $0.value.type.hasSuffix("/sharedStrings") || $0.value.type.hasSuffix("sharedStrings") }.map { path($0.value.target) }
        let shared = try zip.read(sharedPath ?? "xl/sharedStrings.xml").map { try parse($0, SharedStringsHandler()).strings } ?? []
        let styles = try zip.read("xl/styles.xml").map { try parse($0, StylesHandler()) } ?? StylesHandler()
        let calendar = DateCells(date1904: workbook.date1904)
        var sheets: [TableSheet] = []
        for sheet in workbook.sheets {
            guard let target = relations[sheet.relation]?.target, let sheetData = try zip.read(path(target)) else { continue }
            let handler = SheetHandler(shared: shared, dateStyles: styles.dateStyles, dates: calendar)
            sheets.append(TableSheet(name: sheet.name, rows: try parse(sheetData, handler).finish()))
        }
        guard !sheets.isEmpty else { throw TableFileError.unreadable }
        return TableDocument(sheets: sheets)
    }

    // Relationship targets are relative to xl/, or absolute from the package root.
    private static func path(_ target: String) -> String {
        target.hasPrefix("/") ? String(target.dropFirst()) : "xl/" + target
    }

    private static func parse<Handler: XMLParserDelegate>(_ data: Data, _ handler: Handler) throws -> Handler {
        let parser = XMLParser(data: data)
        parser.delegate = handler
        parser.shouldProcessNamespaces = false
        guard parser.parse() else { throw TableFileError.unreadable }
        return handler
    }

    // Element names without a namespace prefix: some writers use "x:row".
    fileprivate static func local(_ name: String) -> Substring {
        name.split(separator: ":").last ?? Substring(name)
    }
}

private final class WorkbookHandler: NSObject, XMLParserDelegate {
    var sheets: [(name: String, relation: String)] = []
    var date1904 = false

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        switch XLSXReader.local(name) {
        case "workbookPr": date1904 = ["1", "true"].contains(attributes["date1904"]?.lowercased() ?? "")
        case "sheet":
            if let sheetName = attributes["name"], let relation = attributes["r:id"] ?? attributes.first(where: { $0.key.hasSuffix(":id") })?.value {
                sheets.append((sheetName, relation))
            }
        default: break
        }
    }
}

private final class RelationsHandler: NSObject, XMLParserDelegate {
    var targets: [String: (target: String, type: String)] = [:]

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        if XLSXReader.local(name) == "Relationship", let id = attributes["Id"], let target = attributes["Target"] {
            targets[id] = (target, attributes["Type"] ?? "")
        }
    }
}

// Text of each <si>: plain <t>, or the <t> of every rich-text run; phonetic guides (<rPh>, furigana) are left out.
private final class SharedStringsHandler: NSObject, XMLParserDelegate {
    var strings: [String] = []
    private var current = ""
    private var inText = false, inPhonetic = false

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        switch XLSXReader.local(name) {
        case "si": current = ""
        case "rPh": inPhonetic = true
        case "t": inText = !inPhonetic
        default: break
        }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        switch XLSXReader.local(name) {
        case "si": strings.append(current)
        case "rPh": inPhonetic = false
        case "t": inText = false
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inText { current += string }
    }
}

// Which cell styles (indexes into cellXfs) show a number as a date or a time.
final class StylesHandler: NSObject, XMLParserDelegate {
    private var formats: [Int: String] = [:]
    private var styleFormats: [Int] = []
    private var inCellXfs = false

    var dateStyles: [Int: DateCells.Shape] {
        var styles: [Int: DateCells.Shape] = [:]
        for (index, id) in styleFormats.enumerated() {
            if let shape = formats[id].map(DateCells.shape(ofFormat:)) ?? DateCells.builtin(id) { styles[index] = shape }
        }
        return styles
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        switch XLSXReader.local(name) {
        case "numFmt":
            if let id = attributes["numFmtId"].flatMap(Int.init), let code = attributes["formatCode"] { formats[id] = code }
        case "cellXfs": inCellXfs = true
        case "xf" where inCellXfs: styleFormats.append(attributes["numFmtId"].flatMap(Int.init) ?? 0)
        default: break
        }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        if XLSXReader.local(name) == "cellXfs" { inCellXfs = false }
    }
}

// Excel stores dates as day serials: days since 1899-12-30 (the 1900 system, which counts a 1900-02-29 that never
// was, so the base is one day early for every date after it), or since 1904-01-01; the fraction is the time of day.
struct DateCells {
    enum Shape: Equatable { case date, time, dateTime }

    let base: Date
    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }()

    // 1904-01-01 and 1899-12-30, midnight UTC.
    init(date1904: Bool) {
        base = Date(timeIntervalSince1970: date1904 ? -2_082_844_800 : -2_209_161_600)
    }

    static func builtin(_ id: Int) -> Shape? {
        switch id {
        case 14...17, 27...31, 34...36, 50...58: .date
        case 18...21, 32, 33, 45...47: .time
        case 22: .dateTime
        default: nil
        }
    }

    // Tokens outside quoted text, escapes and [brackets] (colours, locales, currencies); [h] [m] [s] are elapsed time.
    static func shape(ofFormat code: String) -> Shape? {
        var plain = "", quoted = false, bracket = "", inBracket = false, escaped = false
        for character in code.lowercased() {
            if escaped { escaped = false; continue }
            if quoted { if character == "\"" { quoted = false }; continue }
            if inBracket {
                if character == "]" { inBracket = false; if ["h", "hh", "m", "mm", "s", "ss"].contains(bracket) { plain += bracket } } else { bracket.append(character) }
                continue
            }
            switch character {
            case "\"": quoted = true
            case "\\", "_", "*": escaped = true
            case "[": inBracket = true; bracket = ""
            default: plain.append(character)
            }
        }
        let date = plain.contains("y") || plain.contains("d"), time = plain.contains("h") || plain.contains("s")
        switch (date, time) {
        case (true, true): return .dateTime
        case (true, false): return .date
        case (false, true): return .time
        case (false, false): return nil
        }
    }

    func text(_ serial: Double, _ shape: Shape) -> String {
        let seconds = Int((serial * 86_400).rounded())
        let day = seconds.quotient(dividingBy: 86_400), clock = seconds - day * 86_400
        let parts = Self.calendar.dateComponents([.year, .month, .day], from: base.addingTimeInterval(Double(day) * 86_400))
        let dayText = String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
        let hour = clock / 3600, minute = clock / 60 % 60, second = clock % 60
        let timeText = second == 0 ? String(format: "%02d:%02d", hour, minute) : String(format: "%02d:%02d:%02d", hour, minute, second)
        switch shape {
        case .time: return serial < 1 ? timeText : "\(dayText) \(timeText)"
        case .date: return clock == 0 ? dayText : "\(dayText) \(timeText)"
        case .dateTime: return "\(dayText) \(timeText)"
        }
    }
}

private extension Int {
    func quotient(dividingBy divisor: Int) -> Int { Int((Double(self) / Double(divisor)).rounded(.down)) }
}

private final class SheetHandler: NSObject, XMLParserDelegate {
    private let shared: [String]
    private let dateStyles: [Int: DateCells.Shape]
    private let dates: DateCells
    private var rows: [[String]] = []
    private var row: [String] = []
    private var rowIndex = -1
    private var column = 0
    private var cell: (type: String, style: Int)?
    private var value = ""
    private var inValue = false, inInline = false, inPhonetic = false

    init(shared: [String], dateStyles: [Int: DateCells.Shape], dates: DateCells) {
        self.shared = shared
        self.dateStyles = dateStyles
        self.dates = dates
    }

    func finish() -> [[String]] {
        while let last = rows.last, last.isEmpty { rows.removeLast() }
        return rows
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        switch XLSXReader.local(name) {
        case "row":
            rowIndex = attributes["r"].flatMap(Int.init).map { $0 - 1 } ?? rowIndex + 1
            row = []
            column = 0
        case "c":
            if let reference = attributes["r"], let index = Self.column(reference) { column = index }
            cell = (attributes["t"] ?? "n", attributes["s"].flatMap(Int.init) ?? 0)
            value = ""
        case "v": inValue = true
        case "is": inInline = true
        case "rPh": inPhonetic = true
        case "t" where inInline && !inPhonetic: inValue = true
        default: break
        }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        switch XLSXReader.local(name) {
        case "v", "t": inValue = false
        case "is": inInline = false
        case "rPh": inPhonetic = false
        case "c":
            if let cell {
                let text = self.text(value, type: cell.type, style: cell.style)
                if !text.isEmpty {
                    if row.count < column { row += Array(repeating: "", count: column - row.count) }
                    if row.count == column { row.append(text) } else { row[column] = text }
                }
            }
            cell = nil
            column += 1
        case "row":
            guard rowIndex >= 0 else { return }
            if rows.count < rowIndex { rows += Array(repeating: [], count: rowIndex - rows.count) }
            if rows.count == rowIndex { rows.append(row) } else { rows[rowIndex] = row }
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inValue { value += string }
    }

    private func text(_ raw: String, type: String, style: Int) -> String {
        switch type {
        case "s": return Int(raw).flatMap { shared.indices.contains($0) ? shared[$0] : nil } ?? ""
        case "b": return raw == "1" ? "TRUE" : raw == "0" ? "FALSE" : raw
        case "inlineStr", "str", "e": return raw
        default:
            guard let number = Double(raw) else { return raw }
            if let shape = dateStyles[style], number >= 0 { return dates.text(number, shape) }
            return Self.number(number, raw)
        }
    }

    // What Excel shows in General format: 15 significant digits, so 0.1 + 0.2 reads 0.3, not 0.30000000000000004.
    static func number(_ value: Double, _ raw: String) -> String {
        let text = String(format: "%.15g", value)
        guard text.contains("e") else { return text }
        return Decimal(string: text).map { "\($0)" } ?? raw
    }

    // "AB12" → 27.
    static func column(_ reference: String) -> Int? {
        var index = 0, found = false
        for scalar in reference.unicodeScalars {
            guard ("A"..."Z").contains(scalar) else { break }
            index = index * 26 + Int(scalar.value - 64)
            found = true
        }
        return found ? index - 1 : nil
    }
}
