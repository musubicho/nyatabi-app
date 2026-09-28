import LedgerPersistence
import SwiftUI

struct ReceiptPreview: View {
    let receipt: Receipt
    var onRecognize: (() -> Void)?
    @State private var image: UIImage?
    @State private var error: String?

    var body: some View {
        ScrollView {
            if let image {
                Image(uiImage: image).resizable().scaledToFit().accessibilityLabel("小票凭证")
            } else if let error {
                ContentUnavailableView("无法读取凭证", systemImage: "doc.questionmark", description: Text(error))
            } else { ProgressView() }
            if let onRecognize, receipt.expenseId == nil {
                Button("识别 / 查看结果", action: onRecognize).buttonStyle(.borderedProminent).padding()
            }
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
    let expenseId: UUID
    @State private var receipts: [Receipt] = []
    @State private var selected: Receipt?
    @State private var error: String?
    var body: some View {
        Section("小票凭证") {
            ForEach(receipts) { receipt in
                Button("查看小票") { selected = receipt }
            }
            if let error { Text(error).foregroundStyle(.secondary) }
        }
        .task(id: expenseId) {
            do { receipts = try AppServices.store.expenseReceipts(expenseId: expenseId) }
            catch { self.error = error.localizedDescription }
        }
        .sheet(item: $selected) { receipt in
            NavigationStack {
                ReceiptPreview(receipt: receipt)
                    .toolbar { Button("完成") { selected = nil } }
            }
        }
    }
}
