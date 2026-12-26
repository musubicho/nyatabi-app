import GRDB
import LedgerDomain
import LedgerPersistence
import UIKit

// Uses the production cells, database observation and card actions; no model/network request.
final class DebugChatScrollRegression: UIViewController {
    private let scenario: String
    private let chat: ChatViewController
    private let session: ChatSession
    private let result = UILabel()
    private var assistantId: EntityID?
    private var reply = ""
    private var displayLink: CADisplayLink?
    private var samples: [CGFloat] = []
    private var heights: [CGFloat] = []
    private var geometry: [[CGFloat]] = []
    private var anchor: IndexPath?
    private var collection: UICollectionView { chat.view.subviews.compactMap { $0 as? UICollectionView }.first! }

    init(scenario: String) throws {
        self.scenario = scenario
        let store = try LedgerStore.inMemory()
        let ledger = try store.createLedger(name: "Scroll QA \(UUID().uuidString.prefix(8))", currency: "CNY", myName: "Tester").ledger
        let conversation = try store.openConversation(ledgerId: ledger.id)
        session = ChatSession(fakeConversation: conversation, scope: .ledger(ledger), reply: "", store: store)
        chat = ChatViewController(session: session)
        super.init(nibName: nil, bundle: nil)
        session.mockReply = { [weak self] in self?.assistantId = $0 }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    private func samplePhotos() -> [Data] {
        ["login-fuji", "login-cat"].compactMap { name -> Data? in
            guard let image = UIImage(named: name) else { return nil }
            let format = UIGraphicsImageRendererFormat(for: UITraitCollection(userInterfaceStyle: .light))
            format.opaque = true
            return UIGraphicsImageRenderer(size: image.size, format: format).image { context in
                UIColor(red: 0.84, green: 0.91, blue: 0.95, alpha: 1).setFill()
                context.fill(CGRect(origin: .zero, size: image.size))
                image.draw(at: .zero)
            }.jpegData(compressionQuality: 0.8)
        }
    }

    // A cloud photo message stopped before the relay has its photos: mid-upload, or with the second photo failed.
    private func showPhotoUpload(failed: Bool) throws {
        let store = session.store
        let message = try store.beginPhotoMessage(conversationId: session.conversation.id, text: "Ramen receipt from tonight",
                                                  images: samplePhotos().map { AgentImage(mimeType: "image/jpeg", data: $0) })
        let ids = try store.photoUploads(messageId: message).map(\.id)
        if failed, ids.count == 2 {
            try store.markPhotoUploaded(imageId: ids[0])
            try store.markPhotoFailed(imageId: ids[1], reason: "offline")
        } else {
            zip(ids, [0.62, 0.18]).forEach { chat.photoUploads.progress[$0] = $1 }
        }
        result.accessibilityValue = "ready"
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [chat] in chat.refreshPhotoMessages() }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        addChild(chat)
        chat.view.frame = view.bounds
        chat.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(chat.view)
        chat.didMove(toParent: self)
        result.text = scenario
        result.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        result.accessibilityIdentifier = "scroll-probe"
        result.accessibilityValue = "preparing"
        navigationItem.titleView = result
        navigationItem.prompt = scenario.contains("card") ? "Tap Measure, then confirm or dismiss the card." : "Tap Measure to finish the mock reply."
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "Measure", primaryAction: UIAction { [weak self] _ in self?.measure() })
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard assistantId == nil else { return }
        do {
            if scenario == "photo-uploading" || scenario == "photo-failed" {
                try showPhotoUpload(failed: scenario == "photo-failed")
                return
            }
            if scenario == "photo-bubble" {
                let run = try session.store.beginAgentRun(conversationId: session.conversation.id, text: "Where was this taken?",
                                                          images: samplePhotos().map { AgentImage(mimeType: "image/jpeg", data: $0) })
                try session.store.finishAgentRun(conversationId: session.conversation.id, runId: run.run.id, status: .complete)
                return
            }
            if scenario == "memory-card" {
                for index in 0..<5 {
                    let turn = try session.store.appendUserTurn(conversationId: session.conversation.id, text: "Earlier preference \(index)")
                    try session.store.updateAssistantTurn(messageId: turn.assistant.id, text: "An earlier reply with enough history to scroll before expanding the memory.", status: .complete)
                }
            }
            try chat.startMessage("Keep this message in place")
            guard let assistantId else { return }
            if scenario == "long-reply-usage" {
                let runId = EntityID()
                try session.store.writer.write { db in
                    let user = try Message.filter(Column("conversationId") == session.conversation.id.description)
                        .filter(Column("role") == "user").fetchOne(db)!
                    try db.execute(sql: "INSERT INTO agentRun (id, conversationId, userMessageId, status, createdAt, updatedAt) VALUES (?, ?, ?, 'complete', ?, ?)",
                                   arguments: [runId.description, session.conversation.id.description, user.id.description, Date(), Date()])
                    try db.execute(sql: "UPDATE message SET agentRunId = ? WHERE conversationId = ?",
                                   arguments: [runId.description, session.conversation.id.description])
                }
                try session.store.recordUsage(runId: runId, kind: "chat", input: 100, cacheRead: 0, cacheWrite: 0, output: 150,
                                              requestInput: 100, requestCacheRead: 0, requestCacheWrite: 0, searches: 0, cold: false,
                                              costUSD: 0.01, ttftMs: 200, durationMs: 1200)
            }
            if scenario == "memory-card" {
                let payload = #"{"items":[{"id":"qa-memory","op":"add","text":"Vegetarian, no meat","feature":"diet","dimension":"diet","lifetime":"long"}]}"#
                try session.store.writer.write { db in
                    try db.execute(sql: "UPDATE message SET kind = 'memoryWritten', payload = ?, status = 'complete' WHERE id = ?", arguments: [payload, assistantId.description])
                }
                session.finishMockReply()
                try session.store.writer.write { db in
                    for index in 0..<2 {
                        let at = Date().addingTimeInterval(Double(index + 1))
                        try db.execute(sql: "INSERT INTO message (id, conversationId, role, text, status, createdAt, updatedAt) VALUES (?, ?, 'assistant', ?, 'complete', ?, ?)",
                                       arguments: [EntityID().description, session.conversation.id.description, "I will keep this preference in mind when planning meals. Vegetarian meals without cilantro, and no peanuts for your partner.", at, at])
                    }
                }
            } else if scenario.contains("card") {
                if scenario == "long-card" {
                    // Let the thinking row reach the screen before the card and trailing text arrive.
                    Task { @MainActor [weak self] in
                        try? await Task.sleep(for: .milliseconds(500))
                        guard let self else { return }
                        do {
                            try showProposal(assistantId)
                            try await Task.sleep(for: .milliseconds(700))
                            result.accessibilityValue = "ready"
                        } catch { result.text = error.localizedDescription }
                    }
                    return
                }
                try showProposal(assistantId)
            } else {
                reply = scenario.hasPrefix("long-reply") ? (1...16).map { "Paragraph \($0). A streaming reply fills the viewport while we keep reading the latest response." }.joined(separator: "<next/>") : "A short reply with space underneath."
                try session.store.updateAssistantTurn(messageId: assistantId, text: reply, status: scenario == "long-reply-usage" ? .complete : .streaming)
            }
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(700))
                self?.result.accessibilityValue = "ready"
            }
        } catch { result.text = error.localizedDescription }
    }

    private func showProposal(_ assistantId: EntityID) throws {
        if scenario == "feedback-card" {
            let payload = #"{"title":"Plan change said updated, but the place stayed","happened":"Confirmed the card that moves dinner to Haiwei Chanshi","expected":"Dinner's place becomes the Waimao Road shop","actual":"The card says Updated; the plan still shows the old place","cards":[]}"#
            try session.store.writer.write { db in
                try db.execute(sql: "UPDATE message SET kind = 'feedback', payload = ?, proposalState = 'pending', status = 'complete' WHERE id = ?",
                               arguments: [payload, assistantId.description])
            }
            session.finishMockReply()
            return
        }
        let items = (1...24).map { #"{"name":"Grocery item \#($0)","amount":"3"}"# }.joined(separator: ",")
        let attached = scenario.hasPrefix("attached-") // a place the agent attached by ref: Apple as is, Google by id + search centre
        let payload = scenario == "long-card"
            ? #"{"merchant":"Scroll QA Market","amount":"72","currency":"CNY","payer":"Tester","category":"groceries","items":[\#(items)]}"#
            : attached ? #"{"merchant":"% Arabica","amount":"88","currency":"CNY","payer":"Tester","category":"drinks","place":{"name":"% Arabica","area":"Kyoto","ref":1}}"#
            : #"{"merchant":"Scroll QA Cafe","amount":"88","currency":"CNY","payer":"Tester","category":"food","note":"A mock expense with enough detail to reproduce the confirmation card shrinking."}"#
        let places = scenario == "attached-google-card"
            ? #"{"place":{"near":{"latitude":39.9327,"longitude":116.4547},"placeId":"debug-google","provider":"google"}}"#
            : #"{"place":{"address":"87-5 Hoshinocho, Higashiyama, Kyoto","latitude":35.004,"longitude":135.779,"name":"% Arabica Kyoto Higashiyama","placeId":"debug-apple","provider":"apple"}}"#
        try session.store.writer.write { db in
            try db.execute(sql: "UPDATE message SET kind = 'proposal', payload = ?, proposalState = 'pending', status = 'complete', resolvedPlaces = ? WHERE id = ?",
                           arguments: [payload, attached ? places : nil, assistantId.description])
        }
        session.finishMockReply()
        if scenario == "long-card" {
            let replies = ["I've read all 24 items; the total matches the paid amount.", "Tap Record if it looks right, or tell me what to change."]
            try session.store.writer.write { db in
                for (index, text) in replies.enumerated() {
                    let at = Date().addingTimeInterval(Double(index + 1))
                    try db.execute(sql: "INSERT INTO message (id, conversationId, role, text, status, createdAt, updatedAt) VALUES (?, ?, 'assistant', ?, 'complete', ?, ?)",
                                   arguments: [EntityID().description, session.conversation.id.description, text, at, at])
                }
            }
        }
        if scenario == "scrolled-card" {
            for index in 0..<5 {
                let turn = try session.store.appendUserTurn(conversationId: session.conversation.id, text: "Later message \(index)")
                try session.store.updateAssistantTurn(messageId: turn.assistant.id, text: "A later reply that makes the earlier card scrollable.", status: .complete)
            }
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        displayLink?.invalidate()
        displayLink = nil
    }

    private func measure() {
        displayLink?.invalidate()
        samples = []
        heights = []
        geometry = []
        if scenario.contains("card") {
            anchor = IndexPath(item: scenario == "memory-card" ? 11 : 1, section: 0)
        } else if scenario.hasPrefix("long-reply") {
            anchor = collection.indexPathsForVisibleItems.sorted().last { $0.item < collection.numberOfItems(inSection: 0) - 1 }
        } else { anchor = IndexPath(item: 0, section: 0) }
        result.accessibilityValue = "measuring"
        sample()
        let link = CADisplayLink(target: self, selector: #selector(sample))
        link.add(to: .main, forMode: .common)
        displayLink = link
        if !scenario.contains("card"), let assistantId {
            if scenario == "streaming-reply" || scenario == "long-reply-growth" {
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    for index in 1...3 {
                        try? await Task.sleep(for: .milliseconds(250))
                        reply += "<next/>Streaming paragraph \(index)."
                        try? session.store.updateAssistantTurn(messageId: assistantId, text: reply, status: .streaming)
                    }
                    try? session.store.updateAssistantTurn(messageId: assistantId, text: reply, status: .complete)
                    session.finishMockReply()
                }
            } else {
                try? session.store.updateAssistantTurn(messageId: assistantId, text: reply, status: .complete)
                session.finishMockReply()
            }
        }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard let self else { return }
            sample()
            displayLink?.invalidate()
            displayLink = nil
            // A collapsing long card has to move; report the largest share of that travel taken in a single frame.
            let travel = abs((samples.last ?? 0) - (samples.first ?? 0))
            let step = zip(samples, samples.dropFirst()).map { abs($1 - $0) }.max() ?? 0
            let drift: CGFloat
            if scenario == "long-reply-growth" {
                drift = step
            } else {
                drift = scenario == "long-card" ? (travel > 0 ? step / travel : 0) : (samples.max() ?? 0) - (samples.min() ?? 0)
            }
            result.text = String(format: "Δ %.1f pt · %d frames", drift, samples.count)
            let low = heights.min() ?? 0
            let high = heights.max() ?? 0
            let intermediate = heights.filter { $0 > low + 2 && $0 < high - 2 }.count
            let gap = scenario == "long-reply-growth" ? travel : Self.progressGap(geometry)
            result.accessibilityValue = "done:\(drift):\(samples.count):\(intermediate):\(gap)"
            print("SCROLL_QA \(scenario) drift=\(drift) frames=\(samples.count) intermediate=\(intermediate)")
            let file = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appending(path: "scroll-\(scenario).json")
            try? JSONEncoder().encode(geometry).write(to: file)
        }
    }

    // How far the card height and the viewport drift apart in progress (0…1) on any frame; 0 means one curve drives both.
    private static func progressGap(_ frames: [[CGFloat]]) -> CGFloat {
        guard let first = frames.first, let last = frames.last, abs(first[4] - last[4]) > 1, abs(first[1] - last[1]) > 1 else { return 0 }
        return frames.map { abs((first[4] - $0[4]) / (first[4] - last[4]) - (first[1] - $0[1]) / (first[1] - last[1])) }.max() ?? 0
    }

    @objc private func sample() {
        guard let anchor, let cell = collection.cellForItem(at: anchor) else { return }
        // Presentation coordinates catch transient movement that a final screenshot misses.
        let frame = cell.layer.presentation()?.frame ?? cell.frame
        let bounds = collection.layer.presentation()?.bounds ?? collection.bounds
        // A card taller than the screen is confirmed from its bottom edge, so that edge is what must stay in view.
        samples.append((scenario == "long-card" ? frame.maxY : frame.minY) - bounds.minY)
        heights.append(frame.height)
        geometry.append([frame.minY, bounds.minY, cell.frame.minY, collection.contentOffset.y, frame.height, collection.contentInset.bottom, collection.contentSize.height])
    }
}
