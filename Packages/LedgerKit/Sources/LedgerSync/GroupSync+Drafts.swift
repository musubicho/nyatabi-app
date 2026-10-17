import Foundation
import LedgerDomain
import LedgerPersistence

extension GroupSync {
    @discardableResult
    public func send(ledgerId: EntityID, body: String, mentions: [String], replyTo: EntityID?, images: [GroupDraftImage], participantId: String,
                     senderName: String) throws -> EntityID {
        try Self.checkLength(body)
        let draft = GroupDraft(id: EntityID(), ledgerId: ledgerId, body: body, mentions: mentions, replyTo: replyTo, images: images,
                               participantId: participantId, senderName: senderName, createdAt: Date())
        try store.enqueue(draft)
        kick()
        return draft.id
    }

    @discardableResult
    public func sendLocation(ledgerId: EntityID, point: GroupPoint, participantId: String, senderName: String) throws -> EntityID {
        let draft = GroupDraft(id: EntityID(), ledgerId: ledgerId, body: "", mentions: [], replyTo: nil, images: [], participantId: participantId,
                               senderName: senderName, createdAt: Date(), kind: .location, location: .point(point))
        try store.enqueue(draft)
        kick()
        return draft.id
    }

    @discardableResult
    public func sendLiveLocation(ledgerId: EntityID, expiresAt: Date, participantId: String, senderName: String) async throws -> EntityID {
        guard isOnline else { throw RelayError.offline }
        let now = Date()
        let draft = GroupDraft(id: EntityID(), ledgerId: ledgerId, body: "", mentions: [], replyTo: nil, images: [], participantId: participantId,
                               senderName: senderName, createdAt: now, kind: .liveLocation, location: .live(GroupLive(startedAt: now, expiresAt: expiresAt)))
        try await request { .groupSend(msgId: $0, draft: draft, context: .current) }
        return draft.id
    }

    public func retry(_ id: EntityID) throws {
        try store.setDraft(id, state: .queued)
        kick()
    }

    public func discard(_ id: EntityID) throws {
        if let draft = try store.drafts().first(where: { $0.id == id }) {
            for image in draft.images { try? FileManager.default.removeItem(at: draftDirectory.appending(path: image.file)) }
        }
        try store.removeDraft(id)
    }

    func kick() {
        guard isOnline else { return }
        Task { await drain() }
    }

    func drain() async {
        guard isOnline else { return }
        if draining {
            drainAgain = true
            return
        }
        draining = true
        defer { draining = false }
        repeat {
            drainAgain = false
            for draft in (try? store.drafts()) ?? [] where draft.state != .failed && !sent.contains(draft.id) {
                guard isOnline else { return }
                guard await deliver(draft) else { return }
            }
        } while drainAgain
    }

    private func deliver(_ draft: GroupDraft) async -> Bool {
        sent.insert(draft.id)
        do {
            if !draft.images.isEmpty {
                try store.setDraft(draft.id, state: .uploading)
                try await uploader(draft.ledgerId, draft.images, draftDirectory)
            }
            guard isOnline, (try? store.drafts().contains { $0.id == draft.id }) == true else {
                sent.remove(draft.id)
                return isOnline
            }
            try store.setDraft(draft.id, state: .sending)
            try await transmit(.groupSend(msgId: Self.sendMsgId(draft.id), draft: draft, context: .current))
            retryBackoff = nil
            return true
        } catch RelayError.upgradeRequired {
            sent.remove(draft.id)
            try? store.setDraft(draft.id, state: .queued)
            return false
        } catch let error as RelayError where error.isTransient {
            sent.remove(draft.id)
            try? store.setDraft(draft.id, state: .queued)
            scheduleRetry()
            return false
        } catch {
            sent.remove(draft.id)
            try? store.setDraft(draft.id, state: .failed, error: Self.code(of: error))
            return true
        }
    }

    private func scheduleRetry() {
        guard retry == nil, isOnline else { return }
        let delay = retryBackoff ?? timing.retryDelay
        retryBackoff = min(delay * 2, .seconds(60))
        retry = Task {
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await self.retried()
        }
    }

    private func retried() async {
        retry = nil
        await drain()
    }

    static func code(of error: Error) -> String {
        switch error {
        case let RelayError.rejected(_, code): code
        case RelayError.tooLarge: "PAYLOAD_TOO_LARGE"
        default: "FAILED"
        }
    }
}

extension RelayError {
    var isTransient: Bool {
        switch self {
        case .offline, .network, .server, .stalled, .barrierRefused, .missingEnvelope, .invalidResponse: true
        default: false
        }
    }
}
