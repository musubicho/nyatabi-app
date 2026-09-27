import LedgerDomain
import SwiftUI

struct LedgerHomeRow: Identifiable {
    var ledger: Ledger
    var members: Int
    var total: Money
    var status: String
    var incomplete: Bool
    var id: UUID { ledger.id }
}

struct LedgerListView: View {
    var rows: [LedgerHomeRow] = []
    var onCreate: () -> Void = {}
    var onSelect: (Ledger) -> Void = { _ in }
    var onSend: (Ledger, String) -> Bool = { _, _ in false }
    var onScan: (Ledger, ReceiptSource) -> Void = { _, _ in }
    @AppStorage("lastOpenedLedger") private var recentId = ""
    @State private var targetId: UUID?
    @State private var draft = ""
    @State private var composing = false
    @State private var composerHeight: CGFloat = 64

    private var recent: LedgerHomeRow? { rows.first { $0.id.uuidString == recentId } ?? rows.first }
    private var target: LedgerHomeRow? { rows.first { $0.id == targetId } ?? recent }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                if let recent {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("最近使用").font(.subheadline).foregroundStyle(.secondary)
                        Button { onSelect(recent.ledger) } label: {
                            VStack(alignment: .leading, spacing: 24) {
                                HStack(alignment: .top) {
                                    Image(systemName: recent.ledger.type == "trip" ? "suitcase.rolling" : "book.closed")
                                        .font(.title2).frame(width: 48, height: 48)
                                        .background(.tint.opacity(0.1), in: RoundedRectangle(cornerRadius: 16))
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(recent.ledger.name).font(.title3.weight(.semibold))
                                        Text("\(recent.members) 位成员 · \(recent.ledger.defaultCurrency)")
                                            .font(.subheadline).foregroundStyle(.secondary)
                                    }
                                    Spacer(minLength: 0)
                                    Image(systemName: "arrow.up.right").font(.subheadline).foregroundStyle(.secondary)
                                }
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(recent.incomplete ? "已折算支出" : "账本支出").font(.caption).foregroundStyle(.secondary)
                                    Text(recent.total.formatted).font(.largeTitle.weight(.semibold)).monospacedDigit()
                                        .lineLimit(1).minimumScaleFactor(0.6)
                                }
                                HStack {
                                    Text(recent.status).font(.subheadline)
                                    Spacer()
                                    Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                                }
                                .foregroundStyle(recent.incomplete ? Color.orange : Color.accentColor)
                            }
                            .padding(24)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 28))
                            .contentShape(RoundedRectangle(cornerRadius: 28))
                        }
                        .buttonStyle(.plain)
                    }
                    if rows.count == 1 {
                        VStack(alignment: .leading, spacing: 12) {
                            Label("一句话，记清一笔", systemImage: "sparkles")
                                .font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                            Text("谁付的钱、和谁分摊，都可以直接告诉 AI。")
                                .font(.subheadline).foregroundStyle(.secondary)
                            Button {
                                draft = "晚餐我付了 300，所有人平分"
                                targetId = recent.id
                                composing = true
                            } label: {
                                HStack {
                                    Text("晚餐我付了 300，所有人平分").font(.subheadline)
                                    Image(systemName: "arrow.down.left").font(.caption)
                                }.padding(.vertical, 12)
                            }
                        }.padding(.horizontal, 4)
                    }
                    let others = rows.filter { $0.id != recent.id }
                    if !others.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("其他账本").font(.subheadline).foregroundStyle(.secondary)
                            ForEach(others) { row in
                                Button { onSelect(row.ledger) } label: {
                                    HStack(spacing: 14) {
                                        Image(systemName: "book.closed").foregroundStyle(.tint)
                                            .frame(width: 44, height: 44)
                                            .background(.tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
                                        VStack(alignment: .leading, spacing: 5) {
                                            Text(row.ledger.name).font(.headline)
                                            Text(row.status).font(.caption).foregroundStyle(.secondary)
                                        }
                                        Spacer(minLength: 4)
                                        Text(row.total.formatted).font(.subheadline).monospacedDigit()
                                    }
                                    .padding(.vertical, 10)
                                    .contentShape(Rectangle())
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                } else {
                    VStack(alignment: .leading, spacing: 20) {
                        Image(systemName: "text.bubble").font(.system(size: 36)).foregroundStyle(.tint)
                        Text("从第一笔开始").font(.title2.weight(.semibold))
                        Text("旅行、聚餐，或是日常开销。\n建好账本，说一句话或拍张小票，就能交给 AI 整理。")
                            .foregroundStyle(.secondary).lineSpacing(5)
                        Button("创建第一个账本", action: onCreate).buttonStyle(.borderedProminent).controlSize(.large)
                    }
                    .padding(24).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 28))
                }
            }
            .padding(20)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .scrollDismissesKeyboard(.interactively)
        .onChange(of: draft) { _, value in
            if !value.isEmpty, targetId == nil { targetId = target?.id }
        }
        .safeAreaInset(edge: .bottom) {
            if let target {
                VStack(alignment: .leading, spacing: 0) {
                    if !composing {
                        Menu {
                            ForEach(rows) { row in
                                Button { targetId = row.id } label: {
                                    if row.id == target.id { Label(row.ledger.name, systemImage: "checkmark") }
                                    else { Text(row.ledger.name) }
                                }
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Text("记到：\(target.ledger.name)").lineLimit(1)
                                Image(systemName: "chevron.down").font(.caption2)
                            }.font(.caption.weight(.medium)).frame(minHeight: 44)
                                .padding(.horizontal, 24)
                        }
                    }
                    LedgerHomeComposer(text: $draft, focused: $composing, height: $composerHeight,
                                       rows: rows, targetId: target.id, onTarget: { targetId = $0 },
                                       onSend: { if onSend(target.ledger, draft) { draft = ""; composing = false } },
                                       onScan: { composing = false; onScan(target.ledger, $0) })
                        .frame(height: composerHeight)
                }
            }
        }
    }
}

private struct LedgerHomeComposer: UIViewRepresentable {
    @Binding var text: String
    @Binding var focused: Bool
    @Binding var height: CGFloat
    var rows: [LedgerHomeRow]
    var targetId: UUID
    var onTarget: (UUID) -> Void
    var onSend: () -> Void
    var onScan: (ReceiptSource) -> Void

    func makeUIView(context: Context) -> ChatComposerView { ChatComposerView() }

    func updateUIView(_ view: ChatComposerView, context: Context) {
        view.onTextChange = { text = $0 }
        view.onFocusChange = { value in
            DispatchQueue.main.async { if focused != value { focused = value } }
        }
        view.onHeightChange = { [weak view] in
            guard let view else { return }
            let value = view.intrinsicContentSize.height
            DispatchQueue.main.async { if abs(height - value) > 0.5 { height = value } }
        }
        view.placeholder = "说一笔消费…"
        view.text = text
        view.modelTitle = rows.first { $0.id == targetId }?.ledger.name ?? ""
        view.targetMenu = UIMenu(children: rows.map { row in
            UIAction(title: row.ledger.name, state: row.id == targetId ? .on : .off) { _ in onTarget(row.id) }
        })
        view.attachmentMenu = UIMenu(children: [
            UIAction(title: "拍照", image: UIImage(systemName: "camera")) { _ in onScan(.camera) },
            UIAction(title: "照片图库", image: UIImage(systemName: "photo.on.rectangle")) { _ in onScan(.library) },
        ])
        view.onSend = { _ in onSend() }
        view.focusInput(focused)
    }
}

struct CreateLedgerView: View {
    @Environment(\.dismiss) private var dismiss
    var onCreate: (String, String, String) throws -> Void
    @State private var name = ""
    @State private var myName = ""
    @State private var currency = "CNY"
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("账本名称", text: $name)
                    TextField("我的名字", text: $myName)
                    Picker("默认币种", selection: $currency) {
                        ForEach(["CNY", "USD", "JPY", "HKD", "EUR", "SGD", "TWD", "KRW", "GBP", "AUD", "THB"], id: \.self) {
                            Text($0).tag($0)
                        }
                    }
                } footer: {
                    Text("结算币种默认与此相同，可在账本设置中修改。创建后可在账本设置中添加同行成员。")
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle("新建账本")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("创建") {
                        do { try onCreate(name, currency, myName) }
                        catch { self.error = error.localizedDescription }
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || myName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}
