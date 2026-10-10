import PDFKit
import UIKit
import XCTest
@testable import Nyatabi

final class SharePDFGateEval: XCTestCase {
    private struct Row: Encodable {
        var name: String
        var variant: String
        var pages: Int
        var visibleCharacters: Int
        var garbageRatio: Double
        var shortLineRatio: Double
        var rulesPass: Bool
        var ocrCharacters: Int
        var ocrKeys: Int
        var matchedKeys: Int
        var unmatchedShapes: [String]
        var fullwidthDigits: Int
        var decision: String
    }

    private static func shape(_ token: String) -> String {
        String(token.map { $0.isNumber ? "9" : $0.isLetter ? "A" : $0 })
    }

    func testGateOnLocalPDFs() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let input = environment["SHARE_PDF_EVAL_FILES"], let output = environment["SHARE_PDF_EVAL_OUT"] else {
            throw XCTSkip("Set TEST_RUNNER_SHARE_PDF_EVAL_FILES and TEST_RUNNER_SHARE_PDF_EVAL_OUT to run the PDF gate eval")
        }
        var rows: [Row] = []
        for (index, path) in input.split(separator: "|").enumerated() {
            let url = URL(fileURLWithPath: String(path))
            let name = "pdf-\(index + 1)"
            rows.append(try await row(url, name: name, variant: "original"))
            let scanned = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).pdf")
            defer { try? FileManager.default.removeItem(at: scanned) }
            try Self.rasterized(url).write(to: scanned)
            rows.append(try await row(scanned, name: name, variant: "rasterized"))
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(rows).write(to: URL(fileURLWithPath: output))
    }

    private func row(_ url: URL, name: String, variant: String) async throws -> Row {
        let document = try XCTUnwrap(PDFDocument(url: url))
        let texts = (0..<min(document.pageCount, 4)).compactMap { document.page(at: $0)?.string ?? "" }
        let text = texts.joined(separator: "\n")
        let visible = text.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) }
        let garbage = visible.filter { $0 == "\u{FFFD}" || (0xE000...0xF8FF).contains($0.value) || CharacterSet.controlCharacters.contains($0) }
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let decision: String = switch try await SharePDF.read(url) {
        case .text: "text"
        case .pages: "pages"
        }
        var ocr = ""
        if let image = document.page(at: 0).flatMap(SharePDF.render) { ocr = await SharePDF.recognize(image) }
        let layer = text.uppercased().filter { !$0.isWhitespace }
        let keys = SharePDF.keyTokens(ocr)
        let unmatched = keys.filter { !layer.contains($0) }
        return Row(name: name, variant: variant, pages: document.pageCount, visibleCharacters: visible.count,
                   garbageRatio: visible.isEmpty ? 0 : Double(garbage.count) / Double(visible.count),
                   shortLineRatio: lines.isEmpty ? 0 : Double(lines.filter { $0.count <= 2 }.count) / Double(lines.count),
                   rulesPass: SharePDF.textLayerLooksUsable(texts), ocrCharacters: ocr.count, ocrKeys: keys.count, matchedKeys: keys.count - unmatched.count,
                   unmatchedShapes: unmatched.map(Self.shape).sorted(), fullwidthDigits: text.unicodeScalars.filter { (0xFF10...0xFF19).contains($0.value) }.count,
                   decision: decision)
    }

    private static func rasterized(_ url: URL) throws -> Data {
        let document = try XCTUnwrap(PDFDocument(url: url))
        let first = try XCTUnwrap(document.page(at: 0)).bounds(for: .mediaBox)
        return UIGraphicsPDFRenderer(bounds: first).pdfData { context in
            for index in 0..<document.pageCount {
                guard let page = document.page(at: index) else { continue }
                let bounds = page.bounds(for: .mediaBox)
                context.beginPage(withBounds: bounds, pageInfo: [:])
                page.thumbnail(of: CGSize(width: bounds.width * 2, height: bounds.height * 2), for: .mediaBox).draw(in: bounds)
            }
        }
    }
}
