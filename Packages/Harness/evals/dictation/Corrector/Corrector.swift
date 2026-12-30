import Foundation
import FoundationModels
import SwiftUI
import UIKit

// Dictation bench, on-device correction: Apple Foundation Models corrects each item of correct-input.json (built by
// correct.ts input) with the bench's instructions, and writes Documents/fm-output.json as it goes. Run through run.sh.

@main
struct CorrectorApp: App {
    var body: some Scene {
        WindowGroup { ProbeView() }
    }
}

struct ProbeView: View {
    @State private var status = "Starting…"

    var body: some View {
        Text(verbatim: status).font(.footnote.monospaced()).padding()
            .task { await Corrector.run { status = $0 } }
    }
}

struct Input: Decodable {
    struct Span: Decodable {
        var span: String
        var options: [String]
    }

    struct Item: Decodable {
        var key: String
        // Free correction: the whole prompt. Multiple choice: the transcript, its context and spans.
        var prompt: String?
        var text: String?
        var context: [String]?
        var spans: [Span]?
    }

    var instructions: String
    var items: [Item]
}

@Generable
struct Picks {
    @Guide(description: "One number per part, in order: 0 keeps the part as written, otherwise the option number")
    var picks: [Int]
}

struct Row: Codable {
    var key: String
    var text: String?
    var picks: [Int]?
    var error: String?
    var ms: Double
}

struct Report: Codable {
    var runId: String
    var device: String
    var system: String
    var availability: String
    var total: Int
    var rows: [Row]
}

enum Corrector {
    @MainActor
    static func run(_ show: @escaping (String) -> Void) async {
        UIApplication.shared.isIdleTimerDisabled = true
        guard let url = Bundle.main.url(forResource: "correct-input", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let input = try? JSONDecoder().decode(Input.self, from: data) else { return show("correct-input.json missing") }
        let model = SystemLanguageModel.default
        var report = Report(
            runId: UserDefaults.standard.string(forKey: "runId") ?? "", device: machine(),
            system: ProcessInfo.processInfo.operatingSystemVersionString, availability: String(describing: model.availability),
            total: input.items.count, rows: []
        )
        guard case .available = model.availability else {
            save(report)
            return show("model unavailable: \(report.availability)")
        }
        for (index, item) in input.items.enumerated() {
            let start = ContinuousClock.now
            var row = Row(key: item.key, ms: 0)
            do {
                if let spans = item.spans {
                    // Nothing to choose: no model call.
                    if !spans.isEmpty {
                        let session = LanguageModelSession(model: model, instructions: input.instructions)
                        let answer = try await session.respond(to: choosePrompt(item, spans), generating: Picks.self, options: GenerationOptions(samplingMode: .greedy))
                        row.picks = answer.content.picks
                    } else {
                        row.picks = []
                    }
                } else {
                    let session = LanguageModelSession(model: model, instructions: input.instructions)
                    row.text = try await session.respond(to: item.prompt ?? "", options: GenerationOptions(samplingMode: .greedy)).content
                }
            } catch {
                row.error = String(describing: error)
            }
            row.ms = (ContinuousClock.now - start) / .milliseconds(1)
            report.rows.append(row)
            if index % 10 == 9 || index == input.items.count - 1 {
                save(report)
                show("\(index + 1)/\(input.items.count)")
            }
        }
    }

    static func choosePrompt(_ item: Input.Item, _ spans: [Input.Span]) -> String {
        let context = (item.context ?? []).map { "- " + $0 }.joined(separator: "\n")
        let parts = spans.enumerated().map { index, span in
            "[\(index + 1)] \"\(span.span)\": 0 = keep, " + span.options.enumerated().map { "\($0.offset + 1) = \($0.element)" }.joined(separator: ", ")
        }.joined(separator: "\n")
        return "Context:\n\(context.isEmpty ? "(none)" : context)\n\nMessage: \(item.text ?? "")\n\nParts:\n\(parts)\n\nAnswer with one number per part, in order."
    }

    static func save(_ report: Report) {
        guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first,
              let data = try? JSONEncoder().encode(report) else { return }
        try? data.write(to: documents.appending(path: "fm-output.json"), options: .atomic)
    }

    static func machine() -> String {
        var system = utsname()
        uname(&system)
        return withUnsafeBytes(of: system.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }
}
