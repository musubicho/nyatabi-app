import BackgroundTasks
import Foundation

final class FootprintImportBackgroundTask: @unchecked Sendable {
    static let totalUnits: Int64 = 1000

    private let lock = NSLock()
    private var task: BGContinuedProcessingTask?
    private var finished = false
    private var completed: Int64 = 0
    private var subtitle = ""

    static func begin(title: String) -> FootprintImportBackgroundTask? {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-debug-no-continued-processing") { return nil }
        #endif
        // A fresh identifier per import: an identifier can't be registered twice.
        let identifier = "dev.innei.musubicho.import.\(UUID().uuidString.lowercased())"
        let work = FootprintImportBackgroundTask()
        let registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: nil) { @Sendable [weak work] task in
            guard let task = task as? BGContinuedProcessingTask, let work else { return task.setTaskCompleted(success: false) }
            task.expirationHandler = { [weak work] in work?.finish(success: false) }
            work.attach(task)
        }
        guard registered else { return nil }
        let request = BGContinuedProcessingTaskRequest(identifier: identifier, title: title, subtitle: String(localized: "Reading the file…"))
        request.strategy = .fail
        do { try BGTaskScheduler.shared.submit(request) } catch { return nil }
        return work
    }

    func update(fraction: Double, subtitle text: String) {
        lock.withLock {
            completed = min(Self.totalUnits - 1, Int64(fraction * Double(Self.totalUnits)))
            subtitle = text
            guard let task else { return }
            task.progress.completedUnitCount = completed
            task.updateTitle(task.title, subtitle: text)
        }
    }

    func finish(success: Bool) {
        lock.withLock {
            guard !finished else { return }
            finished = true
            task?.progress.completedUnitCount = Self.totalUnits
            task?.setTaskCompleted(success: success)
            task = nil
        }
    }

    private func attach(_ task: BGContinuedProcessingTask) {
        lock.withLock {
            guard !finished else { return task.setTaskCompleted(success: true) }
            task.progress.totalUnitCount = Self.totalUnits
            task.progress.completedUnitCount = completed
            if !subtitle.isEmpty { task.updateTitle(task.title, subtitle: subtitle) }
            self.task = task
        }
    }
}
