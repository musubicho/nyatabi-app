import LedgerDomain
import SwiftUI

struct LedgerListView: View {
    var rows: [LedgerHomeRow] = []
    var onCreate: () -> Void = {}
    var onSelect: (Ledger) -> Void = { _ in }
    var onSend: (Ledger?, String) -> Bool = { _, _ in false }
    var onScan: (Ledger, ReceiptSource) -> Void = { _, _ in }
    var onArchive: (LedgerHomeRow) -> Void = { _ in }
    var onUnarchive: (LedgerHomeRow) -> Void = { _ in }
    var onDelete: (LedgerHomeRow) -> Void = { _ in }
    var onSettings: (Ledger) -> Void = { _ in }
    @AppStorage("lastOpenedLedger") private var recentId = ""
    @State private var targetId: UUID?
    @State private var draft = ""
    @State private var composing = false
    @State private var composerHeight: CGFloat = 60

    private var active: [LedgerHomeRow] { rows.filter { $0.ledger.archivedAt == nil } }
    private var archived: [LedgerHomeRow] { rows.filter { $0.ledger.archivedAt != nil } }
    private var recent: LedgerHomeRow? { active.first { $0.id.uuidString == recentId } ?? active.first }
    private var target: LedgerHomeRow? { active.first { $0.id == targetId } ?? recent }

    var body: some View {
        List {
            if rows.isEmpty {
                emptyState
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
            }
            if !active.isEmpty {
                Section("进行中") {
                    ForEach(active) { row in ledgerRow(row) }
                }
            }
            if !archived.isEmpty {
                Section("已完成") {
                    ForEach(archived) { row in ledgerRow(row) }
                }
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(Spacing.xl)
        .contentMargins(.top, Spacing.s, for: .scrollContent)
        .scrollContentBackground(.hidden)
        .background(Color.pageBackground)
        .scrollDismissesKeyboard(.interactively)
        .onChange(of: draft) { _, value in
            if !value.isEmpty, targetId == nil { targetId = target?.id }
        }
        .safeAreaInset(edge: .bottom) {
            VStack(alignment: .leading, spacing: 0) {
                    if !composing, let target {
                        Menu {
                            ForEach(active) { row in
                                Button { targetId = row.id } label: {
                                    if row.id == target.id { Label(row.ledger.name, systemImage: "checkmark") }
                                    else { Text(row.ledger.name) }
                                }
                            }
                        } label: {
                            HStack(spacing: Spacing.xs + 2) {
                                Text("✦").foregroundStyle(Color.kin)
                                Text("记到").foregroundStyle(.secondary)
                                Text(target.ledger.name).foregroundStyle(.primary).lineLimit(1)
                                Image(systemName: "chevron.down").font(.caption2.weight(.bold)).foregroundStyle(.secondary)
                            }
                            .font(.footnote.weight(.medium))
                            .padding(.horizontal, Spacing.m)
                            .frame(height: 32)
                            .glassEffect(.regular.interactive(), in: .capsule)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .tint(.primary)
                        .padding(.horizontal, Spacing.l)
                        .accessibilityLabel("记到 \(target.ledger.name)")
                    }
                    LedgerHomeComposer(text: $draft, focused: $composing, height: $composerHeight,
                                       rows: active, targetId: target?.id, onTarget: { targetId = $0 },
                                       onSend: { if onSend(target?.ledger, draft) { draft = ""; composing = false } },
                                       onScan: { source in
                                           guard let target else { return }
                                           composing = false
                                           onScan(target.ledger, source)
                                       })
                        .frame(height: composerHeight)
            }
        }
    }

    private func ledgerRow(_ row: LedgerHomeRow) -> some View {
        let archived = row.ledger.archivedAt != nil
        return Button { onSelect(row.ledger) } label: {
            LedgerHomeRowView(row: row)
        }
        .buttonStyle(.plain)
        .listRowBackground(Color.cardBackground)
        .listRowInsets(EdgeInsets(top: 0, leading: Spacing.m, bottom: 0, trailing: Spacing.m))
        .swipeActions(edge: .trailing) {
            Button("删除", systemImage: "trash", role: .destructive) { onDelete(row) }
            if archived {
                Button("重新打开", systemImage: "arrow.uturn.backward") { onUnarchive(row) }.tint(.kin)
            } else {
                Button("完成", systemImage: "checkmark.seal") { onArchive(row) }.tint(.accentColor)
            }
        }
        .contextMenu {
            if archived {
                Button("重新打开", systemImage: "arrow.uturn.backward") { onUnarchive(row) }
            } else {
                Button("记一笔到这里", systemImage: "square.and.pencil") {
                    targetId = row.id
                    composing = true
                }
                Button("标记为已完成", systemImage: "checkmark.seal") { onArchive(row) }
                Button("账本设置", systemImage: "gearshape") { onSettings(row.ledger) }
            }
            Divider()
            Button("删除账本", systemImage: "trash", role: .destructive) { onDelete(row) }
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: Spacing.l) {
            Image(.mascot).resizable().scaledToFit().frame(width: 96, height: 96).accessibilityHidden(true)
            Text("从第一笔开始").font(.system(.title2, design: .rounded, weight: .bold))
            Text("旅行、聚餐，或是日常开销。\n建好账本，说一句话或拍张小票，就能交给 AI 整理。")
                .foregroundStyle(.secondary).lineSpacing(5)
            Button("创建第一个账本", action: onCreate).buttonStyle(.borderedProminent).controlSize(.large)
        }
        .padding(Spacing.xl).frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
    }
}

private struct LedgerHomeComposer: UIViewRepresentable {
    @Binding var text: String
    @Binding var focused: Bool
    @Binding var height: CGFloat
    var rows: [LedgerHomeRow]
    var targetId: UUID?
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
        view.attachmentMenu = targetId == nil ? nil : UIMenu(children: [
            UIAction(title: "拍照", image: UIImage(systemName: "camera")) { _ in onScan(.camera) },
            UIAction(title: "照片图库", image: UIImage(systemName: "photo.on.rectangle")) { _ in onScan(.library) },
        ])
        view.onSend = { _ in onSend() }
        view.focusInput(focused)
    }
}
