import LedgerDomain
import LedgerPersistence
import SwiftUI

struct ReceiptPreview: View {
    let receipt: Receipt
    @State private var image: UIImage?
    @State private var error: String?

    private var remote: Bool {
        !FileManager.default.fileExists(atPath: AppServices.store.receiptDirectory.appending(path: "\(receipt.id.description)/original").path)
    }

    var body: some View {
        ScrollView {
            if let image {
                Image(uiImage: image).resizable().scaledToFit().accessibilityLabel("Receipt")
            } else if remote {
                ContentUnavailableView {
                    Label {
                        Text("The photo is on another member's device")
                    } icon: {
                        Image("state-receipt").resizable().scaledToFit().frame(width: 120, height: 120)
                    }
                } description: {
                    Text("Receipt photos don't sync; the expense and split already have.")
                }
            } else if let error {
                ContentUnavailableView("Can't read the receipt", systemImage: "doc.questionmark", description: Text(error))
            } else { ProgressView() }
        }
        .task {
            do {
                let data = try AppServices.store.receiptImage(id: receipt.id)
                guard let decoded = UIImage(data: data) else { throw AgentStoreError.invalidMessage }
                image = decoded
            } catch { self.error = error.localizedDescription }
        }
    }
}

struct ExpenseReceiptSection: View {
    let expenseId: EntityID
    @State private var receipts: [Receipt]
    @State private var selected: Receipt?
    @State private var error: String?

    init(expenseId: EntityID) {
        self.expenseId = expenseId
        do {
            _receipts = State(initialValue: try AppServices.store.expenseReceipts(expenseId: expenseId))
            _error = State(initialValue: nil)
        } catch {
            _receipts = State(initialValue: [])
            _error = State(initialValue: error.localizedDescription)
        }
    }

    var body: some View {
        if !receipts.isEmpty || error != nil {
            Section("Receipt") {
                ForEach(receipts) { receipt in
                    Button("View Receipt") { selected = receipt }
                }
                if let error { Text(error).foregroundStyle(.secondary) }
            }
            .sheet(item: $selected) { receipt in
                NavigationStack {
                    ReceiptPreview(receipt: receipt)
                        .toolbar { Button("Done") { selected = nil } }
                }
            }
        }
    }
}
