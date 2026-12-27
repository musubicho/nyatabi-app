import BackgroundTasks
import Foundation
import LedgerPersistence

final class ReplyBackgroundTask: @unchecked Sendable {
    static let totalUnits: Int64 = 1000

    private let lock = NSLock()
    private var task: BGContinuedProcessingTask?
    private var finished = false
    private var events = 0
    private var subtitle: String
    private let hidesDetails: Bool

    private init(subtitle: String, hidesDetails: Bool) { self.subtitle = subtitle; self.hidesDetails = hidesDetails }

    var isActive: Bool { lock.withLock { task != nil } }

    static func completedUnits(afterEvents events: Int) -> Int64 {
        min(totalUnits - 1, totalUnits * Int64(events) / Int64(events + 20))
    }

    static func succeeded(_ status: AgentRunStatus) -> Bool { status != .failed }

    static func subtitle(for status: AgentStatus, hidesDetails: Bool = false) -> String {
        if hidesDetails { return String(localized: "Replying…") }
        return switch status {
        case .compacting: DeveloperMode.isEnabled ? String(localized: "Tidying up earlier messages…") : String(localized: "Replying…")
        case .reconnecting: String(localized: "Can't reach the server. Retrying…")
        case .working(let text, _): text
        case .thinking, .drafting: String(localized: "Replying…")
        }
    }

    static func begin(title: String, hidesDetails: Bool = false, onExpire: @escaping @MainActor () -> Void) -> ReplyBackgroundTask? {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-debug-no-continued-processing") { return nil }
        #endif
        // A fresh identifier per run: retries reuse the run id, and an identifier can't be registered twice.
        let identifier = "dev.innei.musubicho.reply.\(UUID().uuidString.lowercased())"
        let reply = ReplyBackgroundTask(subtitle: subtitle(for: .thinking), hidesDetails: hidesDetails)
        let registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: nil) { @Sendable [weak reply] task in
            guard let task = task as? BGContinuedProcessingTask, let reply else { return task.setTaskCompleted(success: false) }
            task.expirationHandler = { [weak reply] in
                Task { @MainActor in onExpire() }
                reply?.complete(success: false)
            }
            reply.attach(task)
        }
        guard registered else { return nil }
        let request = BGContinuedProcessingTaskRequest(identifier: identifier, title: title, subtitle: reply.subtitle)
        request.strategy = .fail
        do { try BGTaskScheduler.shared.submit(request) } catch { return nil }
        return reply
    }

    func advance(_ status: AgentStatus) {
        let text = Self.subtitle(for: status, hidesDetails: hidesDetails)
        lock.withLock {
            events += 1
            guard let task else { subtitle = text; return }
            task.progress.completedUnitCount = Self.completedUnits(afterEvents: events)
            if text != subtitle {
                subtitle = text
                task.updateTitle(task.title, subtitle: text)
            }
        }
    }

    func finish(success: Bool) { complete(success: success) }

    private func attach(_ task: BGContinuedProcessingTask) {
        lock.withLock {
            guard !finished else { return task.setTaskCompleted(success: true) }
            task.progress.totalUnitCount = Self.totalUnits
            task.progress.completedUnitCount = Self.completedUnits(afterEvents: events)
            task.updateTitle(task.title, subtitle: subtitle)
            self.task = task
        }
    }

    private func complete(success: Bool) {
        lock.withLock {
            guard !finished else { return }
            finished = true
            task?.progress.completedUnitCount = Self.totalUnits
            task?.setTaskCompleted(success: success)
            task = nil
        }
    }
}
