import AppIntents
import Foundation
import LedgerDomain
import LedgerPersistence
import UIKit

struct LogExpenseIntent: AppIntent {
    static let title: LocalizedStringResource = "Log Expense"
    static let description = IntentDescription("Say one expense and Nyatabi logs it in your current trip.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    @Parameter(title: "Expense", requestValueDialog: "What did you spend?")
    var text: String?

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetIntent {
        let lookup = try SiriTrip.current()
        switch lookup {
        case .none:
            return .result(dialog: TripSpeech.unavailable(lookup), snippetIntent: SpokenExpenseSnippetIntent(problem: TripSpeech.unavailableText(lookup)))
        case .locked(let ledger):
            return .result(dialog: TripSpeech.unavailable(lookup),
                           snippetIntent: SpokenExpenseSnippetIntent(problem: TripSpeech.unavailableText(lookup), ledgerId: ledger.id))
        case .trip(let trip):
            if let reason = await Self.blocker() {
                return .result(dialog: IntentDialog(stringLiteral: reason), snippetIntent: SpokenExpenseSnippetIntent(problem: reason, ledgerId: trip.ledger.id))
            }
            let said: String
            if let text, !text.isEmpty { said = text } else { said = try await $text.requestValue() }
            let job = try SpokenExpenses.shared.submit(said, ledgerId: trip.ledger.id)
            return .result(dialog: "Logging it.", snippetIntent: SpokenExpenseSnippetIntent(jobId: job.id))
        }
    }
}

extension LogExpenseIntent {
    @MainActor static func blocker() async -> String? {
        if let reason = AISource.unavailableReason { return reason }
        do {
            return try await AIPrivacy.shared.disclosure().granted ? nil : AIPrivacyError.required.localizedDescription
        } catch {
            return NetworkFailure.message(error)
        }
    }
}

struct SpokenExpenseSnippetIntent: SnippetIntent {
    static let title: LocalizedStringResource = "Expense Card"
    static let isDiscoverable = false

    @Parameter var jobId: String?
    @Parameter var problem: String?
    @Parameter var ledgerId: String?

    init() {}
    init(jobId: EntityID) { self.jobId = jobId.description }
    init(problem: String, ledgerId: EntityID? = nil) {
        self.problem = problem
        self.ledgerId = ledgerId?.description
    }

    @MainActor
    func perform() async throws -> some IntentResult & ShowsSnippetView {
        let job = jobId.flatMap(EntityID.init).flatMap { SpokenExpenses.shared.queue.job($0) }
        let summary = job.flatMap { SpokenExpenses.shared.summary(of: $0) }
        return .result(view: SpokenExpenseCard(job: job, summary: summary, problem: problem, ledgerId: ledgerId.flatMap(EntityID.init)))
    }
}

struct UndoSpokenExpenseIntent: AppIntent {
    static let title: LocalizedStringResource = "Undo Expense"
    static let isDiscoverable = false
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    @Parameter var expenseId: String

    init() {}
    init(expenseId: EntityID) { self.expenseId = expenseId.description }

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let id = EntityID(expenseId) else { return .result() }
        try AppServices.store.deleteExpense(id: id)
        AppServices.startSyncIfNeeded()
        return .result()
    }
}

struct EditSpokenExpenseIntent: AppIntent {
    static let title: LocalizedStringResource = "Edit Expense"
    static let isDiscoverable = false
    static let supportedModes: IntentModes = .foreground(.immediate)

    @Parameter var ledgerId: String
    @Parameter var expenseId: String?

    init() {}
    init(ledgerId: EntityID, expenseId: EntityID?) {
        self.ledgerId = ledgerId.description
        self.expenseId = expenseId?.description
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        let ledger = EntityID(ledgerId)
        let link = expenseId.flatMap(EntityID.init).map { WidgetLink(.edit, ledgerId: ledger, expenseId: $0) } ?? WidgetLink(.open, ledgerId: ledger)
        await UIApplication.shared.open(link.url)
        return .result()
    }
}
