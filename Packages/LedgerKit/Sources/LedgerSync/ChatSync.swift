import Foundation
import LedgerDomain
import LedgerPersistence

public enum ChatSyncError: Error, Equatable, LocalizedError {
    case busy
    public var errorDescription: String? { "chatBusy" }
}

public actor ChatSync {
    public let store: LedgerStore
    public let client: RelayClient
    private var running: Task<Void, Error>?
    private var queued = false
    private var transfers: Set<String> = []
    private var confirm: (@Sendable (ChatTransfer) async -> Bool?)?

    public init(store: LedgerStore, client: RelayClient) {
        self.store = store
        self.client = client
    }

    public func prepareTurn(conversation: String, turnId: EntityID) async throws {
        do {
            try await client.claimChat(conversation: conversation, turnId: turnId)
        } catch RelayError.rejected(409, "CHAT_STALE") {
            try await sync()
            try await claim(conversation, turnId)
        } catch RelayError.rejected(409, "CHAT_BUSY") {
            throw ChatSyncError.busy
        } catch RelayError.forbidden {
            return
        }
        try store.markChatTurn(messageId: turnId)
    }

    private func claim(_ conversation: String, _ turnId: EntityID) async throws {
        do {
            try await client.claimChat(conversation: conversation, turnId: turnId)
        } catch RelayError.rejected(409, "CHAT_BUSY") {
            throw ChatSyncError.busy
        }
    }

    // nil means the question could not be shown; the request is asked again when it is repeated.
    public func onTransferRequest(_ confirm: @escaping @Sendable (ChatTransfer) async -> Bool?) {
        self.confirm = confirm
    }

    public func requestHistory() async throws -> ChatTransfer {
        try await client.requestChatTransfer()
    }

    public func transferRequested(_ transfer: ChatTransfer) async {
        guard transfer.deviceId != store.actorId, let confirm, transfers.insert(transfer.id).inserted else { return }
        switch await confirm(transfer) {
        case true?:
            do { try await sendHistory(transfer) } catch { transfers.remove(transfer.id) }
        case false?: break
        case nil: transfers.remove(transfer.id)
        }
    }

    public func sendHistory(_ transfer: ChatTransfer) async throws {
        do {
            try await client.claimChatTransfer(transfer)
        } catch RelayError.rejected(409, _) {
            return
        }
        var after: EntityID?
        while true {
            let batch = try store.chatHistoryUploads(after: after, limit: 20)
            guard let last = batch.last else { break }
            for upload in batch { try await send(upload, to: transfer.deviceId) }
            after = last.turnId
        }
        try await client.finishChatTransfer(transfer)
    }

    private func send(_ upload: ChatTurnUpload, to device: EntityID? = nil) async throws {
        let missing = try await client.missingChatBlobs(upload.images.map(\.sha256))
        for image in upload.images where missing.contains(image.sha256) {
            if let data = try store.chatImageData(image) { try await client.putChatBlob(image, data: data) }
        }
        _ = try await client.publishChat(upload, to: device)
    }

    public func schedule() {
        guard !queued else { return }
        queued = true
        Task { try? await self.sync() }
    }

    // Each sync queues behind the previous one instead of polling `running`: a waiter that loops on a finished task never yields the actor.
    public func sync() async throws {
        queued = false
        let task = Task { [previous = running] in
            _ = try? await previous?.value
            try await self.drain()
        }
        running = task
        defer { if running == task { running = nil } }
        try await task.value
    }

    public func run() async {
        do {
            for try await _ in store.observeChatUploads().values(in: store.writer) { schedule() }
        } catch {}
    }

    private func drain() async throws {
        var failure: Error?
        do { try await upload() } catch { failure = error }
        try await pull()
        try await apply()
        if let failure { throw failure }
    }

    private func upload() async throws {
        while true {
            let uploads = try store.chatUploads()
            guard !uploads.isEmpty else { return }
            for upload in uploads {
                do {
                    try await send(upload)
                } catch let error as RelayError where error.refusesTurn {
                    // The relay will never take this snapshot; keep it on this device instead of retrying it forever.
                }
                try store.chatUploaded(turnId: upload.turnId, version: upload.version)
            }
        }
    }

    private func pull() async throws {
        while true {
            let page = try await client.pullChat(after: try store.chatCursor())
            try store.receiveChat(page.events)
            if let last = page.events.last?.seq { try await client.ackChat(seq: last) }
            if !page.hasMore || page.events.isEmpty { return }
        }
    }

    private func apply() async throws {
        var unavailable: Set<EntityID> = []
        for image in try store.chatDownloads() {
            guard let data = try await client.chatBlob(image), try store.saveChatImage(image, data: data) else {
                unavailable.insert(image.id)
                continue
            }
        }
        try store.applyChatInbox(unavailable: unavailable)
    }
}

extension RelayError {
    var refusesTurn: Bool {
        switch self {
        case .tooLarge, .rejected(400..<500, _): true
        default: false
        }
    }
}
