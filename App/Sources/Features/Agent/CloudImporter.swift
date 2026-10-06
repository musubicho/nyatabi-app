import Foundation
import LedgerPersistence
import LedgerSync
import OSLog

@MainActor
final class CloudImporter {
    static let shared = CloudImporter()
    private var task: Task<Void, Never>?
    private var attempted = false
    private let log = Logger(subsystem: "dev.innei.musubicho", category: "import")

    func shutdown() async {
        task?.cancel()
        await task?.value
        attempted = false
    }

    // A cloud send before the import would give the server scope messages, and the import would then skip that scope for good.
    func prepare() async {
        start()
        await task?.value
    }

    func start(force: Bool = false) {
        guard !AppServices.isRestoring, (try? AppServices.store.backupRecoveryPending()) == false else { return }
        guard task == nil, force || !attempted, AISource.isCloud, AIPrivacy.shared.isAuthorized, let token = AISource.sessionToken else { return }
        attempted = true
        task = Task { [log] in
            defer { task = nil }
            do {
                try await AIPrivacy.shared.require()
                guard let account = try await AppServices.relay.account() else { return }
                let key = "cloud.imported.\(account.userId)"
                guard !UserDefaults.standard.bool(forKey: key) else { return }
                if try await AppServices.relay.importLocalHistory(sessionToken: token, store: AppServices.store) {
                    UserDefaults.standard.set(true, forKey: key)
                }
            } catch {
                log.error("Import of local chats failed; retrying after the next account sync")
            }
        }
    }
}
