import Foundation
import LedgerDomain
import LedgerPersistence
@testable import LedgerSync

struct PullPage: Sendable, Decodable {
    var actions: [SyncAction]
    var lastSeq: Int64
    var hasMore: Bool
}

extension RelayClient {
    @discardableResult
    func ensureLedger(_ ledgerId: EntityID, shared: Bool = false) async throws -> (generation: String, shared: Bool) {
        struct Registered: Decodable { var generation: String; var shared: Bool }
        let registered = try await send("PUT", "ledgers/\(ledgerId.description)", query: shared ? ["shared": "true"] : [:], as: Registered.self).value
        return (registered.generation, registered.shared)
    }

    func push(ledgerId: EntityID, actions: [SyncAction]) async throws -> [(id: String, seq: Int64)] {
        struct Accepted: Decodable { var accepted: [Item] }
        struct Item: Decodable { var id: String; var seq: Int64 }
        let items = try actions.map { action -> String in
            let head = String(decoding: try JSONEncoder().encode(["id": action.id, "entity": action.entity.rawValue, "entityId": action.entityId.description]), as: UTF8.self)
            return head.dropLast() + #","payload":"# + action.payload + "}"
        }
        let body = Data(#"{"actions":["#.utf8) + Data(items.joined(separator: ",").utf8) + Data("]}".utf8)
        let restoring = actions.contains { $0.actorId != actorId }
        return try await send("POST", "ledgers/\(ledgerId.description)/actions\(restoring ? "/restore" : "")", body: body, as: Accepted.self).value.accepted.map { ($0.id, $0.seq) }
    }

    func pull(ledgerId: EntityID, after: Int64, limit: Int) async throws -> PullPage {
        try await send("GET", "ledgers/\(ledgerId.description)/actions", query: ["after": "\(after)", "limit": "\(limit)"], as: PullPage.self).value
    }
}

func syncOverHTTP(_ store: LedgerStore, _ client: RelayClient, _ ledgerId: EntityID) async throws {
    let registered = try await client.ensureLedger(ledgerId, shared: true)
    try store.markShared(ledgerId: ledgerId)
    try store.prepareSync(ledgerId: ledgerId, generation: registered.generation, shared: registered.shared)
    let pending = try store.pendingActions(ledgerId: ledgerId, limit: 500)
    if !pending.isEmpty { try store.markUploaded(try await client.push(ledgerId: ledgerId, actions: pending)) }
    var after = try store.syncLedgers().first { $0.ledgerId == ledgerId }?.cursor ?? 0
    while true {
        let page = try await client.pull(ledgerId: ledgerId, after: after, limit: 500)
        let through = page.hasMore ? page.actions.last?.serverSeq ?? after : page.lastSeq
        try store.receive(ledgerId: ledgerId, actions: page.actions, through: through)
        after = through
        if !page.hasMore { return }
    }
}

final class SyncDevice: Sendable {
    let store: LedgerStore
    let client: RelayClient
    let engine: SyncEngine
    let time = ManualTime()
    private let task: Task<Void, Never>

    init(_ relay: FakeRelay, store: LedgerStore? = nil, client: RelayClient? = nil, chat: ChatSync? = nil, group: Bool = false) async throws {
        let store = try store ?? LedgerStore.inMemory(actorId: EntityID())
        let client = client ?? makeClient(relay, actorId: store.actorId)
        self.store = store
        self.client = client
        let groupSync = group ? GroupSync(store: try GroupStore.inMemory(), client: client, draftDirectory: FileManager.default.temporaryDirectory) : nil
        engine = SyncEngine(store: store, client: client, chat: chat, group: groupSync, transport: { relay.transport(for: client) }, timing: time.timing)
        task = Task { [engine] in await engine.run() }
        _ = await eventually { await engine.running }
    }

    deinit { task.cancel() }

    func stop() async {
        task.cancel()
        await engine.shutdown()
        await task.value
    }

    func halt() { task.cancel() }

    func reconnect() async -> Bool {
        await eventually {
            if await engine.connection == .disconnected { await engine.wake() }
            return await engine.connection == .online
        }
    }

    func signIn(_ user: String) async throws -> (session: String, account: RelayAccount) {
        let session = try await client.signIn(appleIdToken: user, nonce: "nonce")
        return (session, try await client.bindDevice(sessionToken: session))
    }
}
