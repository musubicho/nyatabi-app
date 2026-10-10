import LedgerPersistence
import PDFKit
import UIKit
import Vision

enum SharePDF {
    enum Content {
        case text(String)
        case pages([UIImage])
    }

    static let minCharactersPerPage = 50
    static let maxGarbageRatio = 0.02
    static let maxShortLineRatio = 0.4
    // Real bank PDFs with clean text layers matched 73–79% (OCR confuses O/0 and I/1 and reorders table columns); scans match 0%.
    // Measured in Packages/Harness/evals/results/2026-10-10-share-pdf-gate.
    static let minKeyMatchRatio = 0.5

    static func read(_ url: URL) async throws -> Content {
        guard let document = PDFDocument(url: url), document.pageCount > 0 else { throw ShareImport.ImportError.unreadableDocument }
        let pages = (0..<min(document.pageCount, ShareInbox.pageLimit)).compactMap { document.page(at: $0) }
        let texts = pages.map { $0.string ?? "" }
        if textLayerLooksUsable(texts), let first = pages.first, let rendered = render(first),
           keysMatch(textLayer: texts.joined(separator: "\n"), ocr: await recognize(rendered)) {
            return .text(String(texts.joined(separator: "\n\n").prefix(SharedSource.excerptLimit)))
        }
        let images = pages.compactMap(render)
        guard !images.isEmpty else { throw ShareImport.ImportError.unreadableDocument }
        return .pages(images)
    }

    static func textLayerLooksUsable(_ pages: [String]) -> Bool {
        guard !pages.isEmpty else { return false }
        let text = pages.joined(separator: "\n")
        let visible = text.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) }
        guard visible.count >= minCharactersPerPage * pages.count else { return false }
        let garbage = visible.filter { scalar in
            scalar == "\u{FFFD}" || (0xE000...0xF8FF).contains(scalar.value) || CharacterSet.controlCharacters.contains(scalar)
        }
        guard Double(garbage.count) / Double(visible.count) <= maxGarbageRatio else { return false }
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let short = lines.filter { $0.count <= 2 }
        return Double(short.count) / Double(max(lines.count, 1)) <= maxShortLineRatio
    }

    static func keyTokens(_ text: String) -> Set<String> {
        let pattern = /[A-Za-z0-9]*[0-9][A-Za-z0-9]*/
        return Set(text.matches(of: pattern).map { String($0.output).uppercased() }.filter { $0.count >= 3 })
    }

    static func keysMatch(textLayer: String, ocr: String) -> Bool {
        let keys = keyTokens(ocr)
        guard !keys.isEmpty else { return true }
        let layer = textLayer.uppercased().filter { !$0.isWhitespace }
        let found = keys.filter { layer.contains($0) }
        return Double(found.count) / Double(keys.count) >= minKeyMatchRatio
    }

    static func render(_ page: PDFPage) -> UIImage? {
        let bounds = page.bounds(for: .mediaBox)
        guard bounds.width > 0, bounds.height > 0 else { return nil }
        let scale = min(2, 1600 / max(bounds.width, bounds.height))
        return page.thumbnail(of: CGSize(width: bounds.width * scale, height: bounds.height * scale), for: .mediaBox)
    }

    static func recognize(_ image: UIImage) async -> String {
        guard let cgImage = image.cgImage else { return "" }
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = [Locale.Language(identifier: "en-US"), Locale.Language(identifier: "ja-JP"), Locale.Language(identifier: "zh-Hans")]
        let observations = (try? await request.perform(on: cgImage)) ?? []
        return observations.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }
}
