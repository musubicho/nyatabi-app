import Foundation
import LedgerPersistence
import LedgerSync
import OSLog

@MainActor
final class CloudImporter {
    static let shared = CloudImporter()
    private var task: Task<Void, Never>?
    private let log = Logger(subsystem: "dev.innei.musubicho", category: "import")

    func start() {
        guard task == nil, AISource.isCloud, let token = AISource.sessionToken else { return }
        task = Task { [log] in
            defer { task = nil }
            do {
                guard let account = try await AppServices.relay.account() else { return }
                let key = "cloud.imported.\(account.userId)"
                guard !UserDefaults.standard.bool(forKey: key) else { return }
                let store = AppServices.store
                for conversation in try store.cloudImportConversations() {
                    _ = try await AppServices.relay.importHistory(sessionToken: token, conversations: [conversation], memories: [])
                }
                _ = try await AppServices.relay.importHistory(sessionToken: token, conversations: [], memories: try store.cloudImportMemories())
                UserDefaults.standard.set(true, forKey: key)
            } catch {
                log.error("Import of local chats failed; retrying next launch")
            }
        }
    }

    func wait() async {
        await task?.value
    }
}
