import GRDB
import LedgerDomain
import LedgerPersistence
import SwiftUI
import UIKit

struct GroupChatEntry: Hashable {
    var preview: String?
    var unread: Int64
}

extension LedgerViewController {
    func observeGroupChat() {
        guard !pastOnly else { return }
        let ledgerId = ledger.id
        let me = AppServices.actorId
        observations.append(ValueObservation.tracking { db in try Self.offersGroupChat(db, ledgerId: ledgerId, me: me) }
            .start(in: AppServices.store.writer, scheduling: .immediate, onError: { _ in }) { [weak self] shared in
                guard let self else { return }
                if shared, groupChatWatch == nil { watchGroupChat() }
                if !shared {
                    groupChatWatch?.cancel()
                    groupChatWatch = nil
                }
                updateGroupChat(shared ? (groupChat ?? GroupChatEntry(preview: nil, unread: 0)) : nil)
            })
    }

    nonisolated static func offersGroupChat(_ db: Database, ledgerId: EntityID, me: EntityID) throws -> Bool {
        guard try Ledger.fetchOne(db, key: ledgerId)?.isTrip == true,
              let sync = try SyncLedger.fetchOne(db, key: ledgerId), sync.shared, sync.state == .active else { return false }
        return try Bool.fetchOne(db, sql: """
            SELECT EXISTS (SELECT 1 FROM member WHERE ledgerId = ?1 AND deletedAt IS NULL
                AND participantId NOT IN (SELECT participantId FROM member WHERE ledgerId = ?1 AND actorId = ?2))
            """, arguments: [ledgerId.description, me.description]) ?? false
    }

    private func watchGroupChat() {
        let ledgerId = ledger.id
        groupChatWatch = Task { [weak self] in
            let me = await AppServices.group.me
            do {
                for try await summaries in AppServices.groupStore.summaries(me: me) {
                    guard let self else { return }
                    let summary = summaries[ledgerId]
                    let people = GroupPeople.load(ledgerId: ledgerId)
                    let preview = summary.map { "\(people.name(of: $0.last)): \(GroupRow.preview(of: $0.last))" }
                    updateGroupChat(GroupChatEntry(preview: preview, unread: summary?.unread ?? 0))
                }
            } catch {}
        }
    }

    private func updateGroupChat(_ entry: GroupChatEntry?) {
        guard entry != groupChat else { return }
        let appearing = (entry == nil) != (groupChat == nil)
        groupChat = entry
        guard isViewLoaded else { return }
        if appearing { return applyFilter(animated: false) }
        var snapshot = dataSource.snapshot()
        guard snapshot.indexOfItem(.groupChat) != nil else { return }
        snapshot.reconfigureItems([.groupChat])
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    func configureGroupChat(_ cell: UICollectionViewListCell) {
        let entry = groupChat ?? GroupChatEntry(preview: nil, unread: 0)
        cell.contentConfiguration = UIHostingConfiguration {
            GroupChatEntryRow(entry: entry) { [weak self] in self?.openGroupChat() }
        }
        .margins(.horizontal, 0)
        .margins(.top, Spacing.m)
        .margins(.bottom, 0)
        cell.backgroundConfiguration = .clear()
        cell.accessories = []
    }

    func openGroupChat() {
        navigationController?.pushViewController(GroupChatViewController(ledger: ledger), animated: true)
    }
}

struct GroupChatEntryRow: View {
    let entry: GroupChatEntry
    var open: () -> Void

    var body: some View {
        Button(action: open) {
            TileRow(String(localized: "Group Chat"), subtitle: entry.preview ?? String(localized: "Say hi to everyone on the trip"),
                    symbol: "bubble.left.and.bubble.right", color: .accentColor, chevron: true) {
                if entry.unread > 0 {
                    Text(verbatim: entry.unread > 99 ? "99+" : "\(entry.unread)")
                        .font(.caption.weight(.semibold)).monospacedDigit()
                        .foregroundStyle(Color.onAccent)
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(Color.accentColor, in: Capsule())
                }
            }
            .lineLimit(1)
            .padding(.horizontal, Spacing.l)
            .padding(.vertical, Spacing.m)
            .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("ledger-group-chat")
    }
}
