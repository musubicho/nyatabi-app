import AppDiagnostics
import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence
import UserNotifications

@MainActor final class SpokenExpenses {
    static let shared = SpokenExpenses()
    nonisolated static let notificationKind = "spokenExpense"
    let queue = SpokenExpenseQueue(directory: AppServices.dataRoot.appending(path: "SpokenExpenses"))
    private var running: [EntityID: Task<Void, Never>] = [:]

    func submit(_ text: String, ledgerId: EntityID) throws -> SpokenExpenseJob {
        let job = SpokenExpenseJob(id: EntityID(), ledgerId: ledgerId, text: text, createdAt: Date(), timeZone: TimeZone.current.identifier)
        try queue.add(job)
        start(job, resumed: false)
        return job
    }

    func resume() {
        queue.prune(before: Date(timeIntervalSinceNow: -7 * 86_400))
        for job in queue.pending() where running[job.id] == nil { start(job, resumed: true) }
    }

    func summary(of job: SpokenExpenseJob) -> ExpenseDetail? {
        try? AppServices.store.writer.read { try LedgerStore.fetchExpenseDetail($0, expenseId: job.id) }
    }

    private func start(_ job: SpokenExpenseJob, resumed: Bool) {
        let task = Task {
            let state: SpokenExpenseJob.State
            do {
                state = try await run(job)
            } catch let error where SpokenExpenseJob.interrupted(by: error, failureCode: (error as? ReceiptReadFailure)?.code) {
                await NetworkDiagnostics.shared.record(.init("siri.expense"), phase: "interrupted", error: error)
                running[job.id] = nil
                return
            } catch {
                await NetworkDiagnostics.shared.record(.init("siri.expense"), phase: "failed", error: error)
                state = .failed(reason: NetworkFailure.message(error))
            }
            try? queue.update(job.id, state: state)
            running[job.id] = nil
            SpokenExpenseSnippetIntent.reload()
            if job.notifies(state, resumed: resumed, now: Date()) { await notify(job, state) }
        }
        running[job.id] = task
        let background = BackgroundTask(name: "siri.expense") { task.cancel() }
        Task {
            await task.value
            background.end()
        }
    }

    private func run(_ job: SpokenExpenseJob) async throws -> SpokenExpenseJob.State {
        if isSaved(job) { return .saved(reply: "") }
        let result = try await ReceiptReader.speak(job.text, ledgerId: job.ledgerId)
        guard let payload = result.payload else {
            return .failed(reason: result.reply.isEmpty ? String(localized: "Didn't catch the amount.") : result.reply)
        }
        try AppServices.store.saveSpokenExpense(payload: payload, id: job.id, ledgerId: job.ledgerId, now: job.createdAt,
                                                timeZone: TimeZone(identifier: job.timeZone) ?? .current)
        AppServices.startSyncIfNeeded()
        return .saved(reply: result.reply)
    }

    private func isSaved(_ job: SpokenExpenseJob) -> Bool {
        (try? AppServices.store.writer.read { try Expense.exists($0, key: job.id.description) }) ?? false
    }

    private func notify(_ job: SpokenExpenseJob, _ state: SpokenExpenseJob.State) async {
        let content = UNMutableNotificationContent()
        content.userInfo = ["kind": Self.notificationKind]
        switch state {
        case .pending: return
        case .saved(let reply):
            guard let summary = summary(of: job) else { return }
            content.title = String(localized: "Logged: \(summary.expense.merchant) \(summary.total.formatted)")
            content.body = reply
            content.userInfo["link"] = WidgetLink(.edit, ledgerId: job.ledgerId, expenseId: job.id).url.absoluteString
        case .failed(let reason):
            content.title = String(localized: "Couldn't log it")
            content.body = "\(reason)\n“\(job.text)”"
            content.userInfo["link"] = WidgetLink(.expense, ledgerId: job.ledgerId).url.absoluteString
        }
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "spoken-\(job.id)", content: content, trigger: nil))
    }
}
