import FoundationModels
import GRDB
import LedgerDomain
import LedgerPersistence
import SwiftUI

@MainActor @Observable
final class CategoryGuesser {
    private(set) var pick: CategoryGuess.Pick?
    @ObservationIgnored private var modelTask: Task<Void, Never>?
    @ObservationIgnored private var answers: [String: String] = [:]

    func prewarm() {
        if CategoryModel.isReady { CategoryModel.prewarm() }
    }

    func update(merchant: String, plan: Plan?) {
        modelTask?.cancel()
        let name = merchant.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { pick = nil; return }
        let history = (try? AppServices.store.writer.read { try LedgerStore.fetchLastCategory($0, merchant: name) }) ?? nil
        let keyword = CategoryPresets.preset(for: name)?.id
        if let found = CategoryGuess.pick(history: history, plan: plan.flatMap(Self.category(of:)), keyword: keyword, model: answers[name]) {
            pick = found
            return
        }
        // A model guess for the previous spelling stays until the new answer arrives, so the icon doesn't blink while typing.
        let ready = CategoryModel.isReady
        if pick?.source != .model || !ready { pick = nil }
        guard ready else { return }
        modelTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled, let answer = try? await CategoryModel.classify(name, model: .default).category, !Task.isCancelled, let self else { return }
            answers[name] = answer
            pick = CategoryGuess.pick(history: nil, plan: nil, keyword: nil, model: answer)
        }
    }

    private static func category(of plan: Plan) -> String? {
        let placeCategory = plan.placeId.flatMap { id in (try? AppServices.store.writer.read { try Place.fetchOne($0, key: id.rawValue) })??.category }
        if let placeCategory, CategoryPresets.all.contains(where: { $0.id == placeCategory }) { return placeCategory }
        return CategoryGuess.category(for: plan.kind)
    }
}

private struct CategoryGuessing: ViewModifier {
    let merchant: String
    let plan: Plan?
    let apply: (String?) -> Void
    @State private var guesser = CategoryGuesser()

    func body(content: Content) -> some View {
        content
            .onChange(of: merchant) { _, name in guesser.update(merchant: name, plan: plan) }
            .onChange(of: plan?.id) { _, _ in guesser.update(merchant: merchant, plan: plan) }
            .onChange(of: guesser.pick) { _, pick in apply(pick?.category) }
            .task { guesser.prewarm() }
    }
}

extension View {
    func guessesCategory(merchant: String, plan: Plan?, apply: @escaping (String?) -> Void) -> some View {
        modifier(CategoryGuessing(merchant: merchant, plan: plan, apply: apply))
    }
}
