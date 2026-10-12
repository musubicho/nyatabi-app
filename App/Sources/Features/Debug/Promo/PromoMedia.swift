#if DEBUG
import Foundation
import LedgerDomain
import LedgerPersistence
import UIKit

@MainActor
enum PromoMedia {
    static var cameraSample: CaptureCameraViewController.Sample?
    static var receiptRead: ReceiptReadingQueue.Read?

    static func reads(_ payload: String, after seconds: TimeInterval) {
        receiptRead = reading(payload, after: seconds)
    }

    static func startReading(_ receiptId: EntityID) {
        guard receiptRead != nil,
              let receipt = try? AppServices.store.writer.read({ try Receipt.fetchOne($0, key: receiptId.description) }) else { return }
        try? ReceiptReadingQueue.shared.start(receipt: receipt, note: "")
    }

    static let directory = URL.documentsDirectory.appending(path: "promo", directoryHint: .isDirectory)

    static func data(_ name: String) -> Data? {
        try? Data(contentsOf: directory.appending(path: name))
    }

    static func image(_ name: String) -> UIImage? {
        data(name).flatMap(UIImage.init(data:))
    }

    private static func reading(_ payload: String, after seconds: TimeInterval) -> ReceiptReadingQueue.Read {
        { _, _, _ in
            try await Task.sleep(for: .seconds(seconds))
            return ReceiptReadingResult(payload: payload, reply: "")
        }
    }

    static func share(_ name: String, to ledger: Ledger) -> URL? {
        guard let data = data(name) else { return nil }
        let inbox = URL.temporaryDirectory.appending(path: "promo-share", directoryHint: .isDirectory)
        let item = inbox.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        do {
            try? FileManager.default.removeItem(at: inbox)
            try FileManager.default.createDirectory(at: item, withIntermediateDirectories: true)
            try data.write(to: item.appending(path: name))
            let shared = ShareInbox.Item(ledgerId: ledger.id.description, note: "", content: .pages([name]), createdAt: Date())
            try JSONEncoder().encode(shared).write(to: item.appending(path: ShareInbox.itemFile))
            return inbox
        } catch {
            return nil
        }
    }
}
#endif
