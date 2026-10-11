import LedgerDomain
import LedgerPersistence
import SwiftUI

struct ReceiptPreview: View {
    let receipt: Receipt
    var store: LedgerStore = AppServices.store
    @State private var images: [UIImage]?
    @State private var error: String?

    private var remote: Bool {
        !FileManager.default.fileExists(atPath: store.receiptDirectory.appending(path: "\(receipt.id.description)/original").path)
    }

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color(white: 0.04).ignoresSafeArea()
            if images == nil, remote, let placeholder = ReceiptMedia.placeholder(receipt) {
                Image(uiImage: placeholder).resizable().scaledToFill().opacity(0.35).ignoresSafeArea()
            }
            if let images {
                MediaViewer(images: images, receipt: receipt, store: store, onClose: { dismiss() })
                    .ignoresSafeArea()
            } else {
                Group {
                    if remote {
                        ContentUnavailableView {
                            Label("The photo is on another member's device", musubi: "iphone", size: 56)
                        } description: {
                            Text("Receipt photos don't sync; the expense and split already have.")
                        }
                    } else if let error {
                        ContentUnavailableView { Label("Can't read the receipt", musubi: "doc.questionmark", size: 56) } description: { Text(error) }
                    } else { ProgressView() }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                Button("Close", systemImage: "xmark") { dismiss() }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .controlSize(.large)
                    .padding(16)
            }
        }
        .preferredColorScheme(.dark)
        .task {
            do {
                let pages = try store.receiptImages(id: receipt.id)
                let decoded = pages.compactMap(UIImage.init(data:))
                guard !decoded.isEmpty, decoded.count == pages.count else { throw AgentStoreError.invalidMessage }
                images = decoded
            } catch { self.error = NetworkFailure.message(error) }
        }
    }
}

private struct MediaViewer: UIViewControllerRepresentable {
    let images: [UIImage]
    let receipt: Receipt
    let store: LedgerStore
    let onClose: () -> Void

    func makeUIViewController(context: Context) -> MediaViewerController {
        let controller = ReceiptMedia.viewer(pages: images, receipt: receipt, store: store, onOpenExpense: nil)
        controller.onClose = onClose
        return controller
    }

    func updateUIViewController(_ controller: MediaViewerController, context: Context) {
        controller.onClose = onClose
    }
}

struct ExpenseReceiptSection: View {
    let expenseId: EntityID
    let onSelect: (Receipt) -> Void
    @State private var receipts: [Receipt]
    @State private var error: String?

    init(expenseId: EntityID, store: LedgerStore = AppServices.store, onSelect: @escaping (Receipt) -> Void) {
        self.expenseId = expenseId
        self.onSelect = onSelect
        do {
            _receipts = State(initialValue: try store.expenseReceipts(expenseId: expenseId))
            _error = State(initialValue: nil)
        } catch {
            _receipts = State(initialValue: [])
            _error = State(initialValue: NetworkFailure.message(error))
        }
    }

    var body: some View {
        if !receipts.isEmpty || error != nil {
            Section("Receipt") {
                ForEach(receipts) { receipt in
                    Button("View Receipt") { onSelect(receipt) }
                }
                if let error { Text(error).foregroundStyle(.secondary) }
            }
        }
    }
}
