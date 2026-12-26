import Foundation
@testable import LedgerPersistence
import Testing

private func fixture(_ name: String) throws -> Data {
    try Data(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/tables/\(name)"))
}

private func csv(_ text: String, _ encoding: String.Encoding = .utf8) throws -> [[String]] {
    let data = try #require(text.data(using: encoding))
    return try TableFile.read(data, kind: .csv).sheets[0].rows
}

@Suite struct TableFileTests {

@Test func quotedFieldsKeepDelimitersQuotesAndLineBreaks() throws {
    let rows = try csv("Date,Description,Cost\r\n2026-09-12,\"Ramen, \"\"Ichiran\"\"\",2980\r\n2026-09-13,\"two\nlines\",15000\r\n\r\n")
    #expect(rows == [["Date", "Description", "Cost"], ["2026-09-12", "Ramen, \"Ichiran\"", "2980"], ["2026-09-13", "two\nlines", "15000"]])
}

@Test func delimiterIsDetectedOrNamedBySepLine() throws {
    #expect(try csv("a;b;c\n1,5;2;3\n") == [["a", "b", "c"], ["1,5", "2", "3"]])
    #expect(try csv("a\tb\n1\t2\n") == [["a", "b"], ["1", "2"]])
    #expect(try csv("sep=|\na|b,c\n1|2\n") == [["a", "b,c"], ["1", "2"]])
    #expect(try TableFile.read(Data("a,b\tc\n".utf8), kind: .tsv).sheets[0].rows == [["a,b", "c"]])
    // Excel for Windows writes the sep line with CRLF, and "\r\n" is one Character.
    #expect(try csv("sep=;\r\nDate;Amount\r\n2026-10-14;2980\r\n") == [["Date", "Amount"], ["2026-10-14", "2980"]])
}

@Test func kanjiOnlyShiftJISAndWesternFilesAreNotReadAsGBK() throws {
    // A bank or card statement: kanji headers and merchants, no kana; both strict decodes succeed.
    #expect(try csv("日付,摘要,金額\n2026/10/14,東京電力,8200\n", .shiftJIS) == [["日付", "摘要", "金額"], ["2026/10/14", "東京電力", "8200"]])
    #expect(try csv("Name,Amount\nMüller,12.50\nÄrger,3.00\n", .windowsCP1252) == [["Name", "Amount"], ["Müller", "12.50"], ["Ärger", "3.00"]])
    #expect(try csv("Händler,Betrag\nMÄRZ,7\n", .windowsCP1252)[1] == ["MÄRZ", "7"])
}

@Test func legacyChineseAndJapaneseEncodingsDecode() throws {
    let chinese = "日期,分类,金额,备注\n2026-09-12,餐饮,58.00,一兰拉面 豚骨\n2026-09-13,交通,12.50,地铁\n"
    #expect(try csv(chinese, TableFile.gb18030) == [["日期", "分类", "金额", "备注"], ["2026-09-12", "餐饮", "58.00", "一兰拉面 豚骨"], ["2026-09-13", "交通", "12.50", "地铁"]])
    let japanese = "日付,内容,金額\n2026/09/12,ラーメン 一蘭,2980\n2026/09/13,コンビニ,648\n"
    #expect(try csv(japanese, .shiftJIS)[1] == ["2026/09/12", "ラーメン 一蘭", "2980"])
    // A bank statement: kanji and half-width katakana only.
    let bank = "取引日,摘要,出金\n2026/09/12,ｶｰﾄﾞ ｺﾝﾋﾞﾆ,648\n"
    #expect(try csv(bank, .shiftJIS)[1] == ["2026/09/12", "ｶｰﾄﾞ ｺﾝﾋﾞﾆ", "648"])
    #expect(try csv("\u{FEFF}名前,金額\n小林,1\n")[0] == ["名前", "金額"])
    #expect(try csv("Café,€\n", .windowsCP1252) == [["Café", "€"]])
    var utf16 = Data([0xFF, 0xFE]); utf16.append("a,b\n".data(using: .utf16LittleEndian)!)
    #expect(try TableFile.read(utf16, kind: .csv).sheets[0].rows == [["a", "b"]])
}

@Test func openpyxlWorkbookReadsDatesTimesAndSheets() throws {
    let document = try TableFile.read(try fixture("openpyxl.xlsx"), kind: .xlsx)
    #expect(document.sheets.map(\.name) == ["旅费", "行程"])
    #expect(document.sheets[0].rows == [
        ["日期", "项目", "金额", "币种", "付款人", "备注"],
        ["2026-09-12", "一兰拉面", "2980", "JPY", "小林", "含税"],
        ["2026-09-12 19:30", "Lawson 便利店", "1620.5", "JPY", "Alice"],
        ["2026-09-13", "酒店 \"押金\"", "15000", "JPY", "小林", "多行\n备注"],
    ])
    #expect(document.sheets[1].rows == [["Day", "Time", "Plan"], ["1", "09:00", "伏見稲荷"], [], ["gap row"]])
}

@Test func excelStyleWorkbookReadsSharedStringsAnd1904Dates() throws {
    let document = try TableFile.read(try fixture("excel-style.xlsx"), kind: .xlsx)
    // Sheets keep the workbook's order, whatever their file names.
    #expect(document.sheets.map(\.name) == ["Expenses", "Notes"])
    #expect(document.sheets[0].rows == [
        ["Date", "Ichiran & co", "Amount", "Paid"],
        ["2024-06-19", "Lunch set", "1234.5", "TRUE"],
        [],
        ["2024-06-19 12:00", "#DIV/0!", "", "FALSE"],
    ])
    #expect(document.sheets[1].rows == [["only note"]])
}

@Test func nyatabiExportReadsBack() throws {
    let sheet = XLSXWorkbook.Sheet("Expenses and Items", widths: [10, 10])
    sheet[1, 1] = .text("Lawson & <Co>")
    sheet[1, 3] = .number(Decimal(string: "1620.50")!)
    sheet[2, 2] = .formula("A1", text: "Lawson & <Co>")
    let data = try XLSXWorkbook(sheets: [sheet]).data()
    let rows = try TableFile.read(data, kind: .xlsx).sheets[0].rows
    #expect(rows == [["Lawson & <Co>", "", "1620.5"], ["", "Lawson & <Co>"]])
}

// The import eval (Packages/Harness/evals/file-import.ts) feeds the model these rows; they must be what the app reads.
@Test func evalSamplesReadAsTheEvalServesThem() throws {
    let samples = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Harness/evals/fixtures/import")
    let document = try TableFile.read(try Data(contentsOf: samples.appendingPathComponent("kyoto-plan.xlsx")), kind: .xlsx)
    let expected = try JSONDecoder().decode([String: [[String]]].self, from: Data(contentsOf: samples.appendingPathComponent("kyoto-plan.rows.json")))
    #expect(document.sheets.map(\.name) == ["费用", "行程"])
    for sheet in document.sheets { #expect(sheet.rows == expected[sheet.name], "\(sheet.name)") }
    let gbk = try TableFile.read(try Data(contentsOf: samples.appendingPathComponent("suishouji-daily-gbk.csv")), kind: .csv).sheets[0].rows
    #expect(gbk.first == ["交易类型", "日期", "一级分类", "二级分类", "账户", "金额", "成员", "商家", "备注"])
    #expect(gbk.count == 7 && gbk[3][5] == "12000.00")
}

@Test func otherFilesAreRejected() {
    #expect(throws: TableFileError.unsupported) { try TableFile.read(Data([0xD0, 0xCF, 0x11, 0xE0, 0, 0, 0, 0]), kind: .xlsx) }
    #expect(throws: TableFileError.unreadable) { try TableFile.read(Data("not a zip".utf8), kind: .xlsx) }
    #expect(TableFileKind(filename: "Splitwise export.CSV") == .csv)
    #expect(TableFileKind(filename: "trip.xlsx") == .xlsx)
    #expect(TableFileKind(filename: "trip.numbers") == nil)
}
}
