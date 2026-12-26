import CoreFoundation
import Foundation

public enum TableFileError: Error, Equatable, Sendable {
    // Not a file of the kind it claims to be, or damaged.
    case unreadable
    // A kind or a feature of the format this reader does not handle (old binary .xls, ZIP64, another compression).
    case unsupported
    case encrypted
    case tooLarge
}

// The table kinds an import reads. Numbers files have no public format, so the user exports them first.
public enum TableFileKind: String, Codable, CaseIterable, Sendable {
    case csv, tsv, xlsx

    public init?(filename: String) {
        switch (filename as NSString).pathExtension.lowercased() {
        case "csv": self = .csv
        case "tsv", "tab": self = .tsv
        case "xlsx", "xlsm": self = .xlsx
        default: return nil
        }
    }
}

// One sheet as text cells: row i is the sheet's row i + 1, so rows a sheet skips are empty arrays, and a cell the
// sheet skips is "". Dates styled as dates read as yyyy-MM-dd, yyyy-MM-dd HH:mm or HH:mm.
public struct TableSheet: Equatable, Sendable {
    public let name: String
    public let rows: [[String]]

    public init(name: String, rows: [[String]]) {
        self.name = name
        self.rows = rows
    }
}

public struct TableDocument: Equatable, Sendable {
    public let sheets: [TableSheet]
}

public enum TableFile {
    public static func read(_ data: Data, kind: TableFileKind) throws -> TableDocument {
        switch kind {
        case .csv: TableDocument(sheets: [TableSheet(name: "Sheet1", rows: try DelimitedText.rows(decode(data), forced: nil))])
        case .tsv: TableDocument(sheets: [TableSheet(name: "Sheet1", rows: try DelimitedText.rows(decode(data), forced: "\t"))])
        case .xlsx: try XLSXReader.read(data)
        }
    }

    static let gb18030 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))

    // Text exported by spreadsheet and bookkeeping apps: UTF-8 (with or without a BOM), UTF-16 with a BOM, or a
    // legacy code page; Chinese apps write GBK, Japanese banks and apps Shift_JIS, older Western ones Windows-1252.
    static func decode(_ data: Data) throws -> String {
        let bytes = [UInt8](data.prefix(3))
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]), let text = String(data: data.dropFirst(3), encoding: .utf8) { return text }
        if bytes.starts(with: [0xFF, 0xFE]), let text = String(data: data.dropFirst(2), encoding: .utf16LittleEndian) { return text }
        if bytes.starts(with: [0xFE, 0xFF]), let text = String(data: data.dropFirst(2), encoding: .utf16BigEndian) { return text }
        if let text = String(data: data, encoding: .utf8) { return text }
        let gbk = String(data: data, encoding: gb18030), sjis = String(data: data, encoding: .shiftJIS)
        switch (gbk, sjis) {
        case let (gbk?, sjis?): return looksJapanese(sjis) ? sjis : gbk
        case let (gbk?, nil): return gbk
        case let (nil, sjis?): return sjis
        case (nil, nil): break
        }
        if let text = String(data: data, encoding: .windowsCP1252) { return text }
        throw TableFileError.unreadable
    }

    // Both strict decodes can succeed on the same bytes. Japanese text has full-width kana in a good share of its
    // non-ASCII characters; GBK text read as Shift_JIS almost never produces them (they sit in GBK's rarest rows).
    // A Shift_JIS file of only kanji and half-width katakana usually fails the GBK decode instead: a half-width
    // byte before a comma or line break is no valid GBK pair.
    static func looksJapanese(_ text: String) -> Bool {
        var kana = 0, wide = 0
        for scalar in text.unicodeScalars.prefix(20_000) where scalar.value > 0x7F {
            wide += 1
            if (0x3041...0x30FF).contains(scalar.value) { kana += 1 }
        }
        return wide > 0 && kana * 20 >= wide
    }
}

enum DelimitedText {
    static let candidates: [Unicode.Scalar] = [",", "\t", ";", "|"]

    static func rows(_ text: String, forced: Unicode.Scalar?) throws -> [[String]] {
        var text = text
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        var delimiter = forced
        // Excel's "sep=;" first line names the delimiter.
        if let firstLine = text.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).first,
           firstLine.lowercased().hasPrefix("sep="), let scalar = firstLine.dropFirst(4).unicodeScalars.first {
            delimiter = scalar
            text = String(text.dropFirst(firstLine.count + (text.count > firstLine.count ? 1 : 0)))
        }
        let chosen = delimiter ?? detect(text)
        var rows = parse(text, chosen, limit: nil)
        while let last = rows.last, last.allSatisfy(\.isEmpty) { rows.removeLast() }
        return rows
    }

    // The candidate that splits the first records into the same number of columns most often, more than one column.
    static func detect(_ text: String) -> Unicode.Scalar {
        var best: (Unicode.Scalar, Int) = (",", 0)
        for candidate in candidates {
            let counts = parse(text, candidate, limit: 20).map(\.count).filter { $0 > 1 }
            guard let mode = Dictionary(grouping: counts, by: { $0 }).max(by: { $0.value.count < $1.value.count })?.key else { continue }
            let score = counts.filter { $0 == mode }.count
            if score > best.1 { best = (candidate, score) }
        }
        return best.0
    }

    // RFC 4180: quoted fields may hold delimiters, line breaks and "" for a quote; CRLF, LF and CR end records.
    static func parse(_ text: String, _ delimiter: Unicode.Scalar, limit: Int?) -> [[String]] {
        var rows: [[String]] = [], row: [String] = [], field = String.UnicodeScalarView()
        var quoted = false, atStart = true
        var iterator = text.unicodeScalars.makeIterator()
        var pending: Unicode.Scalar?
        func endField() { row.append(String(field)); field = String.UnicodeScalarView(); atStart = true }
        func endRow() { endField(); rows.append(row); row = [] }
        while let scalar = pending ?? iterator.next() {
            pending = nil
            if quoted {
                if scalar == "\"" {
                    let next = iterator.next()
                    if next == "\"" { field.append("\"") } else { quoted = false; pending = next }
                } else {
                    field.append(scalar)
                }
                continue
            }
            switch scalar {
            case "\"" where atStart: quoted = true; atStart = false
            case delimiter: endField()
            case "\r":
                let next = iterator.next()
                if next != "\n" { pending = next }
                endRow()
            case "\n": endRow()
            default: field.append(scalar); atStart = false
            }
            if let limit, rows.count >= limit { return rows }
        }
        if !field.isEmpty || !row.isEmpty { endRow() }
        return rows
    }
}
