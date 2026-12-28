import Foundation
import FoundationModels
import LedgerDomain
import SwiftUI

// On-device category eval: classifies cases.json with Apple's Foundation Models and with the
// app's current keyword match (CategoryPresets.preset(for:)), then writes Documents/category-results.json.
// Run through run.sh; see evals/README.md.

@main
struct CategoryProbeApp: App {
    var body: some Scene {
        WindowGroup { ProbeView() }
    }
}

struct ProbeView: View {
    @State private var status = "Starting…"

    var body: some View {
        Text(verbatim: status).font(.footnote.monospaced()).padding()
            .task { await Probe.run { status = $0 } }
    }
}

struct Case: Codable { var text: String; var expect: [String] }

struct Row: Codable {
    var text: String
    var expect: [String]
    var got: String?
    var ok: Bool
    var ms: Double?
    var error: String?
}

struct Arm: Codable {
    var name: String
    var passed: Int
    var total: Int
    var firstCallMs: Double?
    var rows: [Row]
}

struct Report: Codable {
    var runId: String
    var date: String
    var device: String
    var system: String
    var locale: String
    var availability: String
    var taggingAvailability: String
    var supportsZhHans: Bool
    var supportsJa: Bool
    var instructions: String
    var arms: [Arm]
}

enum Probe {
        @MainActor
    static func run(_ show: @escaping (String) -> Void) async {
        guard let url = Bundle.main.url(forResource: "cases", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let cases = try? JSONDecoder().decode([Case].self, from: data) else { return show("cases.json missing") }
        let general = SystemLanguageModel.default
        let tagging = SystemLanguageModel(useCase: .contentTagging)
        var arms = [keywords(cases)]
        show("keywords done")
        for (name, model) in [("fm-general", general), ("fm-content-tagging", tagging)] {
            guard case .available = model.availability else { continue }
            arms.append(await classify(cases, name: name, model: model) { show("\(name) \($0)/\(cases.count)") })
        }
        var system = utsname()
        uname(&system)
        let machine = withUnsafeBytes(of: system.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        let report = Report(
            runId: UserDefaults.standard.string(forKey: "runId") ?? "", date: ISO8601DateFormatter().string(from: .now), device: machine,
            system: ProcessInfo.processInfo.operatingSystemVersionString, locale: Locale.current.identifier,
            availability: String(describing: general.availability), taggingAvailability: String(describing: tagging.availability),
            supportsZhHans: general.supportsLocale(Locale(identifier: "zh-Hans")), supportsJa: general.supportsLocale(Locale(identifier: "ja-JP")),
            instructions: CategoryModel.instructions, arms: arms
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let out = URL.documentsDirectory.appending(path: "category-results.json")
        try? encoder.encode(report).write(to: out, options: .atomic)
        show((["availability \(report.availability)"] + arms.map { "\($0.name) \($0.passed)/\($0.total)" }).joined(separator: "\n"))
    }

    static func keywords(_ cases: [Case]) -> Arm {
        let rows = cases.map { item in
            let got = CategoryPresets.preset(for: item.text)?.id
            return Row(text: item.text, expect: item.expect, got: got, ok: got.map(item.expect.contains) ?? false)
        }
        return Arm(name: "keywords", passed: rows.filter(\.ok).count, total: rows.count, rows: rows)
    }

    @MainActor
    static func classify(_ cases: [Case], name: String, model: SystemLanguageModel, progress: (Int) -> Void) async -> Arm {
        var rows: [Row] = []
        var first: Double?
        for (index, item) in cases.enumerated() {
            do {
                let pick = try await CategoryModel.classify(item.text, model: model)
                if first == nil { first = pick.milliseconds }
                rows.append(Row(text: item.text, expect: item.expect, got: pick.category, ok: item.expect.contains(pick.category), ms: pick.milliseconds))
            } catch {
                rows.append(Row(text: item.text, expect: item.expect, ok: false, error: String(describing: error)))
            }
            progress(index + 1)
        }
        return Arm(name: name, passed: rows.filter(\.ok).count, total: rows.count, firstCallMs: first, rows: rows)
    }
}
