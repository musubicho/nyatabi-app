import AppDiagnostics
import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence
import LedgerSync
import UIKit

extension ChatViewController {
    func feedbackConfigure() -> CardConfigure {
        { [unowned self] cell, _, message in
            cell.contentConfiguration = FeedbackCardConfiguration(
                draft: Result { try FeedbackReportBuilder.Draft.decode(message.payload) }, state: message.proposalState ?? .dismissed,
                signedIn: AccountModel.shared.isSignedIn, sending: acceptingProposal == message.id,
                onSend: { [weak self] in self?.sendFeedback(message) },
                onDismiss: { [weak self] in self?.session.dismiss(message) }
            )
        }
    }

    // Reports need an account: signing in from the card sends it right after. The card's message id makes a resend after a failure land once.
    private func sendFeedback(_ message: Message) {
        guard acceptingProposal == nil else { return }
        guard AccountModel.shared.isSignedIn, let token = Keychain.read(account: AccountModel.sessionKey) else {
            return presentSignIn { [weak self] in
                self?.reconfigure(kind: .feedback)
                if AccountModel.shared.isSignedIn { self?.sendFeedback(message) }
            }
        }
        let store = session.store
        let env = FeedbackReportBuilder.environment(scope: session.scope)
        acceptingProposal = message.id
        reconfigure(kind: .feedback)
        Task {
            defer {
                acceptingProposal = nil
                reconfigure(kind: .feedback)
            }
            do {
                let ids = try FeedbackReportBuilder.Draft.decode(message.payload).cards ?? []
                let found = try await store.writer.read {
                    try Message.filter(keys: ids).filter(Column("conversationId") == message.conversationId.description).fetchAll($0)
                }
                let diagnostics = await Self.recentDiagnostics()
                let report = try FeedbackReportBuilder.report(id: message.id, payload: message.payload, found: found.map(FeedbackReportBuilder.card),
                                                              env: env, diagnostics: diagnostics)
                _ = try await AppServices.relay.sendFeedback(report, sessionToken: token)
                try store.markFeedbackSent(messageId: message.id)
            } catch {
                showFailure(String(localized: "Couldn't send the report"), error)
            }
        }
    }

    // A report without diagnostics still goes out; the failure to read them is recorded with the others.
    private static func recentDiagnostics() async -> String? {
        do {
            let url = try await NetworkDiagnostics.shared.export(since: FeedbackReportBuilder.diagnosticsWindow)
            defer { try? FileManager.default.removeItem(at: url) }
            return try String(contentsOf: url, encoding: .utf8)
        } catch {
            await NetworkDiagnostics.shared.record(.init("feedback.diagnostics"), phase: "failed", error: error)
            return nil
        }
    }
}
