import LedgerDomain
import LedgerPersistence
import SwiftUI

struct ReceiptPreview: View {
    let receipt: Receipt
    var onRecognize: (() -> Void)?
    @State private var image: UIImage?
    @State private var error: String?

    private var remote: Bool {
        !FileManager.default.fileExists(atPath: AppServices.store.receiptDirectory.appending(path: "\(receipt.id.description)/original").path)
    }

    var body: some View {
        ScrollView {
            if let image {
                Image(uiImage: image).resizable().scaledToFit().accessibilityLabel("小票凭证")
            } else if remote {
                ContentUnavailableView {
                    Label {
                        Text("图片在其他成员的设备上")
                    } icon: {
                        Image("state-receipt").resizable().scaledToFit().frame(width: 120, height: 120)
                    }
                } description: {
                    Text("小票原图不会同步，账目与分摊已经同步过来了。")
                }
            } else if let error {
                ContentUnavailableView("无法读取凭证", systemImage: "doc.questionmark", description: Text(error))
            } else { ProgressView() }
            if let onRecognize, receipt.expenseId == nil, !remote {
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
    let expenseId: EntityID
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
