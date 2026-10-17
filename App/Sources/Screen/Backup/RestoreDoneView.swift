import LedgerDomain
import LedgerPersistence
import SwiftUI
import UIKit

struct RestoreDoneView: View {
    let restored: Int
    let ledgers: [BackupLedgerPreview]
    var onClose: () -> Void = {}
    @State private var people: [EntityID: [Participant]] = [:]
    @State private var chosen: [EntityID: EntityID] = [:]
    @State private var error: String?

    var body: some View {
        ScrollView {
            VStack(spacing: Spacing.s) {
                IconTile(symbol: "checkmark.seal", color: .matcha)
                    .scaleEffect(1.5)
                    .padding(.vertical, Spacing.m)
                Text("Restore Complete").font(.system(.title2, design: .rounded, weight: .bold))
                Text("\(restored) ledgers restored. Pick yourself in the ones below so balances are shown from your side.")
                    .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                ForEach(ledgers) { ledger in card(ledger) }
                    .padding(.top, Spacing.s)
                if let error { Text(error).font(.footnote).foregroundStyle(.red) }
                HStack(spacing: Spacing.s) {
                    Spacer()
                    Button("Later", action: onClose).buttonStyle(.capsule(.neutral))
                    Button("Done", action: claim).buttonStyle(.capsule(.primary)).disabled(chosen.isEmpty)
                }
                .padding(.top, Spacing.s)
                Text("You can also choose later. The ledger asks again when you open it.")
                    .font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(Spacing.l)
        }
        .background(Color.pageBackground)
        .task {
            for ledger in ledgers { people[ledger.id] = (try? AppServices.store.participants(ledgerId: ledger.id)) ?? [] }
        }
    }

    private func card(_ ledger: BackupLedgerPreview) -> some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            TileRow(ledger.name, subtitle: String(localized: "Which one are you?"), symbol: "book.closed", color: .accentColor)
            ChipFlow(spacing: Spacing.s) {
                ForEach(people[ledger.id] ?? []) { person in
                    let selected = chosen[ledger.id] == person.id
                    Button { chosen[ledger.id] = selected ? nil : person.id } label: {
                        HStack(spacing: 6) {
                            AvatarView(name: person.name, avatar: person.avatar, size: 26, isGuest: person.isGuest)
                            Text(person.name).font(.subheadline.weight(.medium))
                        }
                        .padding(.leading, 4).padding(.trailing, Spacing.m)
                        .frame(height: 34)
                        .foregroundStyle(selected ? Color.white : Color.primary)
                        .background(selected ? Color.accentColor : Color.primary.opacity(0.06), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
        .padding(Spacing.l)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
    }

    private func claim() {
        do {
            for (ledger, participant) in chosen { try AppServices.store.claim(ledgerId: ledger, participantId: participant) }
            onClose()
        } catch {
            self.error = NetworkFailure.message(error)
        }
    }
}

private struct ChipFlow: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        return CGSize(width: proposal.width ?? rows.map(\.width).max() ?? 0, height: rows.last.map { $0.y + $0.height } ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: bounds.minY + row.y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
        }
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> [(indices: [Int], y: CGFloat, width: CGFloat, height: CGFloat)] {
        var rows: [(indices: [Int], y: CGFloat, width: CGFloat, height: CGFloat)] = []
        var current: (indices: [Int], y: CGFloat, width: CGFloat, height: CGFloat) = ([], 0, 0, 0)
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let next = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            if next > width, !current.indices.isEmpty {
                rows.append(current)
                current = ([index], current.y + current.height + spacing, size.width, size.height)
            } else {
                current = (current.indices + [index], current.y, next, max(current.height, size.height))
            }
        }
        if !current.indices.isEmpty { rows.append(current) }
        return rows
    }
}

final class RestoreDoneViewController: UIHostingController<RestoreDoneView> {
    static func present(restored: Int, unclear: [BackupLedgerPreview]) {
        guard !unclear.isEmpty else {
            Toast.show(String(localized: "Restored \(restored) ledgers"), style: .success)
            return
        }
        let root = UIApplication.shared.connectedScenes.lazy.compactMap { ($0 as? UIWindowScene)?.keyWindow?.rootViewController }.first
        guard let root else { return }
        let sheet = RestoreDoneViewController(rootView: RestoreDoneView(restored: restored, ledgers: unclear))
        sheet.rootView.onClose = { [weak sheet] in sheet?.dismiss(animated: true) }
        sheet.view.backgroundColor = .pageBackground
        if let controller = sheet.sheetPresentationController {
            controller.detents = [.medium(), .large()]
            controller.prefersGrabberVisible = true
        }
        root.present(sheet, animated: true)
    }
}
