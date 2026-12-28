#if DEBUG
import FoundationModels
import LedgerDomain
import SwiftUI

// Type an expense name and compare the form's keyword match with Apple's on-device model.
// The same classifier runs in Packages/Harness/evals/category-model.
struct CategoryModelSpikeView: View {
    @State private var text = ""
    @State private var last = "Type an expense name and tap Classify."
    @State private var log: [String] = []
    @State private var running = false
    private let general = SystemLanguageModel.default
    private let tagging = SystemLanguageModel(useCase: .contentTagging)

    var body: some View {
        Form {
            Section {
                Text(verbatim: last).font(.footnote.monospaced()).textSelection(.enabled)
                    .accessibilityIdentifier("category-spike-last")
            } header: { Text(verbatim: "Last result") }
            Section {
                TextField(text: $text, prompt: Text(verbatim: "鳗鱼饭, 摩天轮, Starbucks…")) { Text(verbatim: "Expense name") }
                    .onSubmit(classify)
                    .accessibilityIdentifier("category-spike-input")
                Button(action: classify) {
                    HStack {
                        Text(verbatim: running ? "Classifying…" : "Classify")
                        if running { Spacer(); ProgressView() }
                    }
                }
                .disabled(running || text.trimmingCharacters(in: .whitespaces).isEmpty)
                .accessibilityIdentifier("category-spike-classify")
            }
            Section {
                status("General", general.availability)
                status("Content tagging", tagging.availability)
                LabeledContent {
                    Text(verbatim: general.supportsLocale() ? "yes" : "no")
                } label: { Text(verbatim: "Supports \(Locale.current.identifier)") }
            } header: { Text(verbatim: "Model") } footer: {
                Text(verbatim: "Runs on this device only. Keywords is the form's current match (CategoryPresets.preset(for:)).")
            }
            if !log.isEmpty {
                Section {
                    ForEach(Array(log.enumerated().reversed()), id: \.offset) { Text(verbatim: $0.element).font(.caption.monospaced()) }
                } header: { Text(verbatim: "Log") }
            }
        }
        .navigationTitle(Text(verbatim: "On-device category"))
    }

    private func status(_ title: String, _ availability: SystemLanguageModel.Availability) -> some View {
        LabeledContent {
            Text(verbatim: Self.describe(availability))
        } label: { Text(verbatim: title) }
    }

    private static func describe(_ availability: SystemLanguageModel.Availability) -> String {
        switch availability {
        case .available: "available"
        case .unavailable(.deviceNotEligible): "device not eligible"
        case .unavailable(.appleIntelligenceNotEnabled): "Apple Intelligence off"
        case .unavailable(.modelNotReady): "model not ready"
        case .unavailable(let reason): "unavailable: \(reason)"
        }
    }

    private func classify() {
        let input = text.trimmingCharacters(in: .whitespaces)
        guard !input.isEmpty, !running else { return }
        running = true
        last = "Classifying “\(input)”…"
        Task {
            var lines = ["“\(input)”", "keywords: \(label(CategoryPresets.preset(for: input)?.id))"]
            for (name, model) in [("general", general), ("content tagging", tagging)] {
                guard case .available = model.availability else {
                    lines.append("\(name): unavailable")
                    continue
                }
                do {
                    let result = try await CategoryModel.classify(input, model: model)
                    lines.append("\(name): \(label(result.category)) · \(Int(result.milliseconds)) ms")
                } catch {
                    lines.append("\(name): \(error)")
                }
            }
            last = lines.joined(separator: "\n")
            log.append(last)
            running = false
        }
    }

    private func label(_ id: String?) -> String {
        guard let id else { return "none" }
        return "\(id) (\(CategoryPresets.displayName(for: id) ?? id))"
    }
}
#endif
