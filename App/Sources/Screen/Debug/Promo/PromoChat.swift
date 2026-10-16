#if DEBUG
import CoreLocation
import CryptoKit
import GRDB
import LedgerDomain
import LedgerPersistence
import UIKit

@MainActor
final class PromoChat {
    private static var active: PromoChat?

    let director: PromoDirector
    private(set) var session: ChatSession?
    private(set) var chat: ChatViewController?
    private var assistantId: EntityID?
    var photo: Data?

    private init(director: PromoDirector) {
        self.director = director
    }

    static func begin(_ director: PromoDirector, places: [String: Candidate]? = nil) -> PromoChat {
        let chat = PromoChat(director: director)
        active = chat
        PlanRouteLoader.debugPlaces = places
        PlanRouteLoader.debugETA = { mode, meters in
            try? await Task.sleep(for: .milliseconds(70))
            return eta(mode, meters: meters)
        }
        return chat
    }

    static func session(for scope: ChatScope) -> ChatSession? {
        guard let active, let ledger = scope.ledger,
              let conversation = try? AppServices.store.openConversation(ledgerId: ledger.id) else { return nil }
        let session = ChatSession(fakeConversation: conversation, scope: scope, reply: "", store: AppServices.store)
        session.mockReply = { [weak active] in active?.started($0) }
        active.session = session
        return session
    }

    private func started(_ assistantId: EntityID) {
        self.assistantId = assistantId
        guard let photo, let store = session?.store, let conversationId = session?.conversation.id else { return }
        do {
            try store.writer.write { db in
                guard let user = try EntityID.fetchOne(db, sql: "SELECT id FROM message WHERE conversationId = ? AND role = 'user' ORDER BY createdAt DESC LIMIT 1",
                                                       arguments: [conversationId.description]) else { return }
                let id = EntityID()
                try FileManager.default.createDirectory(at: store.attachmentDirectory, withIntermediateDirectories: true)
                try photo.write(to: store.attachmentDirectory.appendingPathComponent(id.description), options: .atomic)
                let digest = SHA256.hash(data: photo).map { String(format: "%02x", $0) }.joined()
                try db.execute(sql: "INSERT INTO messageImage (id, messageId, mimeType, byteCount, sha256, createdAt) VALUES (?, ?, 'image/jpeg', ?, ?, ?)",
                               arguments: [id.description, user.description, photo.count, digest, Date()])
            }
        } catch {
            director.fail("the shared photo could not be stored: \(error)")
        }
    }

    nonisolated static func eta(_ mode: TravelMode, meters: CLLocationDistance) -> TimeInterval {
        let path = meters * 1.3
        return switch mode {
        case .walk: path / 1.25
        case .transit: 360 + path / 7
        case .car: 180 + path / 8
        }
    }

    func send(_ text: String, from composer: ChatComposerView) async -> ChatViewController? {
        await director.type(text, into: composer)
        await director.wait(0.3)
        director.tap(composer.send, "send")
        guard await until(seconds: 3, { self.assistantId != nil && self.director.top is ChatViewController }),
              let chat = director.top as? ChatViewController else {
            director.fail("the chat did not open after send")
            return nil
        }
        self.chat = chat
        await director.wait(0.35)
        chat.composer.focusInput(false)
        return chat
    }

    func status(_ tool: String) {
        session?.draftTool = tool
        session?.onStreamingStateChange?()
    }

    func say(_ text: String, wordsPerTick: Int = 2, tick: TimeInterval = 0.04) async {
        guard let session, let assistantId else { return director.fail("no reply to write into") }
        if session.draftTool != nil {
            session.draftTool = nil
            session.onStreamingStateChange?()
        }
        let breaks = Self.wordBreaks(in: text)
        var end = 0
        while end < breaks.count {
            end = min(breaks.count, end + wordsPerTick)
            try? session.store.updateAssistantTurn(messageId: assistantId, text: String(text[..<breaks[end - 1]]), status: .streaming)
            await director.wait(tick)
        }
        try? session.store.updateAssistantTurn(messageId: assistantId, text: text, status: .complete)
    }

    private static func wordBreaks(in text: String) -> [String.Index] {
        var breaks: [String.Index] = []
        for index in text.indices {
            let next = text.index(after: index)
            let wide = text[index].unicodeScalars.first.map { $0.properties.isIdeographic || (0x3000...0x303F).contains($0.value) || (0xFF00...0xFFEF).contains($0.value) }
            let found = text[index] == " " ? index : wide == true ? next : nil
            if let found, breaks.last != found { breaks.append(found) }
        }
        return breaks.last == text.endIndex ? breaks : breaks + [text.endIndex]
    }

    func finish() {
        session?.clearDraft()
        session?.finishMockReply()
    }

    func card(_ tool: String, payload: String, lead: TimeInterval = 0.35, chunk: Int = 12, tick: TimeInterval = 0.03,
              hold: (after: Int, seconds: TimeInterval)? = nil) async -> EntityID? {
        guard let session, let assistantId, let kind = ChatSession.cardKind(tool) else {
            director.fail("no reply to put the \(tool) card in")
            return nil
        }
        session.showDraft(tool: tool, payload: nil)
        await director.wait(lead)
        let characters = Array(payload)
        var end = 0
        while end < characters.count {
            end = min(characters.count, end + chunk)
            if let hold, end >= hold.after, end - chunk < hold.after { end = hold.after }
            if let closed = PartialJSON.close(String(characters[..<end])) { session.showDraft(tool: tool, payload: closed) }
            await director.wait(end == hold?.after ? hold?.seconds ?? tick : tick)
        }
        guard let id = commit(kind: kind, payload: payload, into: assistantId, store: session.store) else {
            director.fail("the \(tool) card could not be stored")
            return nil
        }
        _ = await until(seconds: 2) { session.draftCard == nil }
        finish()
        return id
    }

    private func commit(kind: MessageKind, payload: String, into assistantId: EntityID, store: LedgerStore) -> EntityID? {
        let conversationId = session?.conversation.id
        return try? store.writer.write { db -> EntityID in
            let text = try String.fetchOne(db, sql: "SELECT text FROM message WHERE id = ?", arguments: [assistantId.description]) ?? ""
            if text.isEmpty {
                try db.execute(sql: "UPDATE message SET kind = ?, payload = ?, proposalState = 'pending', status = 'complete' WHERE id = ?",
                               arguments: [kind.rawValue, payload, assistantId.description])
                return assistantId
            }
            guard let conversationId else { throw ProposalError.ledgerUnavailable(.debugSeed) }
            var message = Message.draft(conversationId: conversationId, kind: kind, payload: payload, targetLedgerId: nil)
            message.id = EntityID()
            message.status = .complete
            message.proposalState = .pending
            try message.insert(db)
            return message.id
        }
    }

    func button(_ title: String) -> UIButton? {
        guard let collection = chat?.collectionView else { return nil }
        return collection.allSubviews(of: UIButton.self).last { button in
            button.configuration?.title == title && button.isEnabled && button.window != nil
                && sequence(first: button as UIView, next: \.superview).allSatisfy { !$0.isHidden && $0.alpha > 0.5 && $0.isUserInteractionEnabled }
        }
    }

    func back() {
        let bar = director.navigation.navigationBar
        let point = bar.convert(CGPoint(x: bar.layoutMargins.left + 22, y: bar.bounds.midY), to: nil)
        director.tap(at: point, "back") { director.navigation.popViewController(animated: true) }
    }

    func shown(_ title: String) async -> Bool {
        guard await until(seconds: 3, { self.button(title) != nil }) else {
            director.fail("no “\(title)” button on screen")
            return false
        }
        await director.wait(0.95)
        director.mark("card-shown")
        return true
    }

    func press(_ title: String, _ label: String) async -> Bool {
        guard await until(seconds: 2, { self.button(title) != nil }), let button = button(title) else {
            director.fail("no “\(title)” button on screen")
            return false
        }
        director.tap(button, label)
        return true
    }

    func accepted(_ id: EntityID) async -> Bool {
        guard let store = session?.store else { return false }
        let landed = await until(seconds: 3) {
            (try? store.writer.read { try Message.fetchOne($0, key: id.description) })?.proposalState == .accepted
        }
        if !landed { director.fail("the card was not accepted") }
        return landed
    }

    func until(seconds: TimeInterval, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition() {
            guard Date() < deadline else { return false }
            await director.wait(0.03)
        }
        return true
    }
}

extension UIView {
    fileprivate func allSubviews<View: UIView>(of type: View.Type) -> [View] {
        subviews.flatMap { [$0 as? View].compactMap { $0 } + $0.allSubviews(of: type) }
    }
}
#endif
