import Foundation
import LedgerDomain
import LedgerPersistence

@MainActor
final class ReceiptReadingQueue {
    static let shared = ReceiptReadingQueue()

    typealias Read = @MainActor (_ pages: [Data], _ note: String, _ ledgerId: EntityID) async throws -> ReceiptReadingResult

    private let store: () -> LedgerStore
    private let read: Read
    private var tasks: [EntityID: Task<Void, Never>] = [:]

    init(store: @escaping () -> LedgerStore = { AppServices.store }, read: @escaping Read = ReceiptReader.read) {
        self.store = store
        self.read = read
    }

    func isReading(_ receiptId: EntityID) -> Bool { tasks[receiptId] != nil }

    func start(receipt: Receipt, note: String) throws {
        guard tasks[receipt.id] == nil else { return }
        let store = store()
        let pages = try store.receiptImages(id: receipt.id, original: false)
        try store.beginReceiptReading(id: receipt.id, note: note)
        tasks[receipt.id] = Task { [read] in
            defer { tasks[receipt.id] = nil }
            do {
                let result = try await read(pages, note, receipt.ledgerId)
                if let payload = result.payload {
                    try store.finishReceiptReading(id: receipt.id, draft: payload)
                } else {
                    try store.failReceiptReading(id: receipt.id, error: nil, reply: result.reply.isEmpty ? nil : result.reply)
                }
            } catch is CancellationError {
                try? store.failReceiptReading(id: receipt.id, error: "aborted")
            } catch let failure as ReceiptReadFailure {
                try? store.failReceiptReading(id: receipt.id, error: failure.code)
            } catch {
                try? store.failReceiptReading(id: receipt.id, error: NetworkFailure.message(error))
            }
        }
    }

    func stop(_ receiptId: EntityID) {
        tasks[receiptId]?.cancel()
    }

    func finish(_ receiptId: EntityID) async {
        await tasks[receiptId]?.value
    }
}
