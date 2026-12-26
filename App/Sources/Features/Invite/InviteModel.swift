import GRDB
import LedgerDomain
import LedgerPersistence
import LedgerSync
import UIKit

@MainActor @Observable
final class InviteModel {
    struct MemberRow: Identifiable, Hashable {
        var id: EntityID
        var name: String
        var avatar: String?
        var isMe: Bool
        var isOwner = false
    }

    let ledger: Ledger
    let nearby: NearbyChannel
    private let myName: String
    private(set) var inviteURL: URL?
    private(set) var members: [MemberRow] = []
    private(set) var loading = false
    private(set) var amOwner: Bool

    init(ledger: Ledger) {
        self.ledger = ledger
        amOwner = (try? AppServices.store.isOwner(ledgerId: ledger.id)) ?? true
        myName = (try? AppServices.store.profile()?.displayName) ?? UIDevice.current.name
        nearby = NearbyChannel(role: .inviter(ledgerName: ledger.name), displayName: myName)
        nearby.onTouch = { [weak self] peer in Task { await self?.inviteNearby(peer) } }
    }

    func isMember(_ peer: NearbyChannel.Peer) -> Bool {
        guard let deviceId = peer.deviceId else { return false }
        return members.contains { $0.id == deviceId }
    }

    func inviteNearby(_ peer: String) async {
        guard let found = nearby.peers.first(where: { $0.id == peer }), !isMember(found), nearby.claimInvite(for: peer) else { return }
        #if DEBUG
        if PromoScene.launched != nil { return }
        #endif
        await attempt(String(localized: "Couldn't send the invitation")) {
            do {
                let invite = try await AppServices.relay.createInvite(ledgerId: ledger.id, kind: .nearby)
                try nearby.send(invite: invite.token, ledgerName: ledger.name, inviterName: myName, to: peer)
            } catch {
                nearby.releaseInvite(for: peer)
                throw error
            }
        }
    }

    func prepare() async {
        loading = true
        defer { loading = false }
        await attempt(String(localized: "Couldn't prepare the invitation")) {
            #if DEBUG
            if PromoScene.launched != nil {
                inviteURL = PromoInvite.url
                try await reloadMembers()
                return
            }
            #endif
            inviteURL = try await Self.makeLink(ledgerId: ledger.id)
            try await reloadMembers()
        }
    }

    // A join link for the ledger, sharing it to the relay first (sign-in and cloud sync, or the error that says why).
    static func makeLink(ledgerId: EntityID) async throws -> URL {
        AppServices.startSync()
        try await AppServices.sync.share(ledgerId: ledgerId)
        return JoinLink.url(token: try await AppServices.relay.createInvite(ledgerId: ledgerId, kind: .link).token)
    }

    func refreshMembers() async {
        try? await reloadMembers()
    }

    func remove(_ member: MemberRow) async {
        await attempt(String(localized: "Couldn't remove the member")) {
            try await AppServices.relay.removeMember(ledgerId: ledger.id, deviceId: member.id)
            try await reloadMembers()
        }
    }

    func revokeLinks() async {
        await attempt(String(localized: "Couldn't revoke the links")) {
            try await AppServices.relay.revokeInvites(ledgerId: ledger.id)
            inviteURL = JoinLink.url(token: try await AppServices.relay.createInvite(ledgerId: ledger.id, kind: .link).token)
            Toast.show(String(localized: "Old links revoked"), detail: String(localized: "Links you send from now on are new"), style: .success)
        }
    }

    func leave() async -> Bool {
        var left = false
        await attempt(String(localized: "Couldn't leave")) {
            try await AppServices.sync.leave(ledgerId: ledger.id)
            left = true
        }
        return left
    }

    private func reloadMembers() async throws {
        #if DEBUG
        if PromoScene.launched != nil {
            members = try PromoInvite.members(ledger.id)
            return
        }
        #endif
        let devices = try await AppServices.relay.members(ledgerId: ledger.id)
        let ledgerId = ledger.id
        let byActor = try await AppServices.store.writer.read { db in
            let rows = try Row.fetchAll(db, sql: """
                SELECT m.actorId, p.name, p.avatar FROM member m JOIN participant p ON p.id = m.participantId
                WHERE m.ledgerId = ? AND m.deletedAt IS NULL
                """, arguments: [ledgerId.description])
            return Dictionary(rows.compactMap { row in (row["actorId"] as EntityID?).map { ($0, (name: row["name"] as String, avatar: row["avatar"] as String?)) } },
                              uniquingKeysWith: { first, _ in first })
        }
        members = devices.map { device in
            let known = byActor[device.deviceId]
            return MemberRow(id: device.deviceId, name: known?.name ?? String(localized: "No name chosen yet"), avatar: known?.avatar,
                             isMe: device.deviceId == AppServices.actorId, isOwner: device.role == .owner)
        }
        if let me = members.first(where: \.isMe) { amOwner = me.isOwner }
    }

    private func attempt(_ failure: String, _ work: () async throws -> Void) async {
        do {
            try await work()
        } catch {
            Toast.show(failure, detail: AppServices.syncMessage(for: error), style: .failure)
        }
    }
}
