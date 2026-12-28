import Foundation
import FoundationModels
import SwiftUI

// On-device eval probe: runs the suites named by -suites (default all) with Apple's on-device model and writes
// Documents/on-device-results.json. Run through run.sh; see evals/README.md.

@main
struct OnDeviceProbeApp: App {
    var body: some Scene {
        WindowGroup { ProbeView() }
    }
}

struct ProbeView: View {
    @State private var status = "Starting…"

    var body: some View {
        Text(verbatim: status).font(.footnote.monospaced()).padding()
            .task { await Runner.run { status = $0 } }
    }
}

struct Row: Codable {
    var id: String
    var input: String
    var expect: String
    var got: String
    var ok: Bool
    var checks: [String: Bool]?
    var ms: Double
    var error: String?
}

struct SuiteResult: Codable {
    var name: String
    var passed: Int
    var total: Int
    var firstCallMs: Double?
    var instructions: String
    var rows: [Row]
}

struct Report: Codable {
    var runId: String
    var date: String
    var device: String
    var system: String
    var locale: String
    var availability: String
    var suites: [SuiteResult]
}

enum Runner {
    static let all = ["quick-entry", "quick-entry-holdout", "share-intent", "outdoor", "receipt"]

    @MainActor
    static func run(_ show: @escaping (String) -> Void) async {
        let names = (UserDefaults.standard.string(forKey: "suites")?.split(separator: ",").map(String.init)) ?? all
        var suites: [SuiteResult] = []
        if case .available = SystemLanguageModel.default.availability {
            for name in names {
                show("\(name)…")
                switch name {
                case "quick-entry", "quick-entry-holdout": suites.append(await QuickEntrySuite.run(name))
                case "share-intent": suites.append(await ShareSuite.run())
                case "outdoor": suites.append(await ChoiceSuite.outdoor.run())
                case "receipt": suites.append(await ReceiptSuite.run())
                default: break
                }
            }
        }
        var system = utsname()
        uname(&system)
        let machine = withUnsafeBytes(of: system.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        let report = Report(
            runId: UserDefaults.standard.string(forKey: "runId") ?? "", date: ISO8601DateFormatter().string(from: .now), device: machine,
            system: ProcessInfo.processInfo.operatingSystemVersionString, locale: Locale.current.identifier,
            availability: String(describing: SystemLanguageModel.default.availability), suites: suites
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try? encoder.encode(report).write(to: URL.documentsDirectory.appending(path: "on-device-results.json"), options: .atomic)
        show(suites.map { "\($0.name) \($0.passed)/\($0.total)" }.joined(separator: "\n"))
    }

    static func cases<T: Decodable>(_ name: String, as type: T.Type) -> [T] {
        guard let url = Bundle.main.url(forResource: name, withExtension: "json"), let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([T].self, from: data)) ?? []
    }

    static func respond(_ instructions: String, _ prompt: String, _ schema: DynamicGenerationSchema, dependencies: [DynamicGenerationSchema] = []) async throws -> (GeneratedContent, Double) {
        let session = LanguageModelSession(model: .default, instructions: instructions)
        let generation = try GenerationSchema(root: schema, dependencies: dependencies)
        let clock = ContinuousClock()
        let start = clock.now
        let content = try await session.respond(to: prompt, schema: generation, options: GenerationOptions(samplingMode: .greedy)).content
        let elapsed = start.duration(to: clock.now)
        return (content, Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15)
    }

    static func result(_ name: String, _ instructions: String, _ rows: [Row]) -> SuiteResult {
        SuiteResult(name: name, passed: rows.filter(\.ok).count, total: rows.count, firstCallMs: rows.first?.ms, instructions: instructions, rows: rows)
    }
}
