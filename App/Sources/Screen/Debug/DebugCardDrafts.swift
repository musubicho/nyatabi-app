import GRDB
import LedgerDomain
import LedgerPersistence
import UIKit

// Plays a recorded tool call into the production chat list; no model or network request.
final class DebugCardDraftChat: UIViewController {
    let chat: ChatViewController
    let session: ChatSession
    var assistantId: EntityID?
    var replay: Task<Void, Never>?

    static func make() throws -> DebugCardDraftChat {
        let store = try LedgerStore.inMemory()
        try DebugSeed.seedIfEmpty(store)
        guard let ledger = try store.writer.read({ try Ledger.filter(Column("deletedAt") == nil).order(Column("createdAt")).fetchOne($0) }) else {
            throw ProposalError.ledgerUnavailable(.debugSeed)
        }
        return DebugCardDraftChat(session: ChatSession(fakeConversation: try store.openConversation(ledgerId: ledger.id), scope: .ledger(ledger), reply: "", store: store))
    }

    private init(session: ChatSession) {
        self.session = session
        chat = ChatViewController(session: session)
        super.init(nibName: nil, bundle: nil)
        session.mockReply = { [weak self] in self?.assistantId = $0 }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Card Drafts"
        addChild(chat)
        chat.view.frame = view.bounds
        chat.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(chat.view)
        chat.didMove(toParent: self)
        let actions = DraftSample.all.map { sample in
            UIAction(title: sample.title, image: UIImage(systemName: sample.symbol)) { [weak self] _ in self?.play(sample) }
        } + [UIAction(title: "Several Expenses", image: UIImage(systemName: "square.stack")) { [weak self] _ in self?.playSeveral() },
             UIAction(title: "Memories", image: UIImage(systemName: "bookmark")) { [weak self] _ in self?.insertMemories() },
             UIAction(title: "Nearby Search", image: UIImage(systemName: "mappin")) { [weak self] _ in self?.playNearby() },
             UIAction(title: "Nearby Cards", image: UIImage(systemName: "mappin.and.ellipse")) { [weak self] _ in self?.insertNearbyCards() }]
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "Insert", image: UIImage(systemName: "plus"), menu: UIMenu(children: actions))
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        replay?.cancel()
        PlanRouteLoader.debugPlaces = nil
    }

    private func insertMemories() {
        let conversationId = session.conversation.id
        let notices: [(MessageKind, String)] = [
            (.memoryUsed, #"{"items":[{"id":"f","op":"use","text":"很能吃辣","feature":"diet.taste","dimension":"diet","resident":false},{"id":"g","op":"use","text":"不吃香菜","feature":"diet.avoid","dimension":"diet","resident":true}]}"#),
            (.memoryWritten, #"{"items":[{"id":"a","op":"add","text":"不吃牛肉","feature":"diet.avoid","dimension":"diet","lifetime":"long","source":"stated"},{"id":"b","op":"add","text":"不吃牛肉","feature":"diet.avoid","dimension":"diet","lifetime":"long","source":"stated","subject":"Alice"},{"id":"c","op":"add","text":"这次行程不要排太早","feature":"travel.pace","dimension":"travel","lifetime":"trip","source":"stated"},{"id":"d","op":"delete","text":"不吃香菜","feature":"diet.avoid","dimension":"diet"},{"id":"e","op":"add","text":"喜欢安静的地方","feature":"travel.lodging","dimension":"travel","source":"inferred","observations":1}]}"#),
        ]
        try? session.store.writer.write { db in
            for (kind, payload) in notices {
                var message = Message.draft(conversationId: conversationId, kind: kind, payload: payload, targetLedgerId: nil)
                message.id = EntityID()
                message.status = .complete
                message.proposalState = nil
                try message.insert(db)
            }
        }
    }

    private func play(_ sample: DraftSample) {
        guard replay == nil, (try? chat.startMessage(sample.prompt)) != nil, let assistantId else { return }
        PlanRouteLoader.debugPlaces = sample.places
        replay = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(900))
            self?.session.showDraft(tool: sample.tool, payload: nil)
            try? await Task.sleep(for: .milliseconds(700))
            let characters = Array(sample.payload)
            var end = 0
            while end < characters.count, !Task.isCancelled {
                end = min(characters.count, end + 4)
                if let closed = PartialJSON.close(String(characters[..<end])) { self?.session.showDraft(tool: sample.tool, payload: closed) }
                try? await Task.sleep(for: .milliseconds(40))
            }
            guard let self, !Task.isCancelled else { return }
            let kind = ChatSession.cardKind(sample.tool)?.rawValue
            _ = try? await session.store.writer.write { db in
                try db.execute(sql: "UPDATE message SET kind = ?, payload = ?, proposalState = 'pending', status = 'complete' WHERE id = ?",
                               arguments: [kind, sample.payload, assistantId.description])
            }
            try? await Task.sleep(for: .milliseconds(1200))
            session.clearDraft()
            session.finishMockReply()
            replay = nil
        }
    }
}

extension DebugCardDraftChat {
    private static let several = [
        #"{"merchant":"早餐","amount":"1800","currency":"JPY","payer":"innei","category":"food"}"#,
        #"{"merchant":"午饭","amount":"4200","currency":"JPY","payer":"innei","category":"food"}"#,
        #"{"merchant":"タクシー","amount":"2500","currency":"JPY","payer":"willow","category":"transit"}"#,
    ]

    // One script that proposes three expenses: each card is drawn at its place as its call is written, then the cards are stored in turn.
    func playSeveral() {
        guard replay == nil, (try? chat.startMessage("早餐 1800、午饭 4200 我付的，打车 2500 百合付的")) != nil, let assistantId else { return }
        replay = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(900))
            self?.session.showDraft(tool: "repl", payload: nil)
            try? await Task.sleep(for: .milliseconds(700))
            for (index, payload) in Self.several.enumerated() {
                let characters = Array(payload)
                var end = 0
                while end < characters.count, !Task.isCancelled {
                    end = min(characters.count, end + 3)
                    if let closed = PartialJSON.close(String(characters[..<end])) { self?.session.showDraft(tool: "propose_expense", payload: closed, index: index) }
                    try? await Task.sleep(for: .milliseconds(40))
                }
                try? await Task.sleep(for: .milliseconds(500))
            }
            guard let self, !Task.isCancelled else { return }
            let conversationId = session.conversation.id
            for (index, payload) in Self.several.enumerated() {
                _ = try? await session.store.writer.write { db in
                    if index == 0 {
                        try db.execute(sql: "UPDATE message SET kind = 'proposal', payload = ?, proposalState = 'pending', status = 'complete' WHERE id = ?",
                                       arguments: [payload, assistantId.description])
                    } else {
                        var card = Message.draft(conversationId: conversationId, kind: .proposal, payload: payload, targetLedgerId: nil)
                        card.id = EntityID()
                        card.status = .complete
                        card.proposalState = .pending
                        try card.insert(db)
                    }
                }
                try? await Task.sleep(for: .milliseconds(400))
            }
            try? await Task.sleep(for: .milliseconds(1200))
            session.clearDraft()
            session.finishMockReply()
            replay = nil
        }
    }
}

enum PartialJSON {
    static func close(_ prefix: String) -> String? {
        var text = Substring(prefix)
        while !text.isEmpty {
            if let closed = closing(text), (try? JSONSerialization.jsonObject(with: Data(closed.utf8))) != nil { return closed }
            text = text.dropLast()
        }
        return nil
    }

    private static func closing(_ text: Substring) -> String? {
        var closers: [Character] = []
        var inString = false
        var escaped = false
        for character in text {
            if inString {
                if escaped { escaped = false } else if character == "\\" { escaped = true } else if character == "\"" { inString = false }
            } else if character == "\"" {
                inString = true
            } else if character == "{" {
                closers.append("}")
            } else if character == "[" {
                closers.append("]")
            } else if character == "}" || character == "]" {
                _ = closers.popLast()
            }
        }
        if escaped { return nil }
        return String(text) + (inString ? "\"" : "") + String(closers.reversed())
    }
}

private struct DraftSample {
    var title: String
    var symbol: String
    var tool: String
    var prompt: String
    var payload: String
    // China-region MapKit can't find Kyoto; these stand in for the place search, with its delay, so the map still streams in.
    var places: [String: Candidate]?

    static let all: [DraftSample] = [
        DraftSample(title: "Plans", symbol: "star", tool: "propose_plans", prompt: "京都第一天去哪？", payload: #"""
        {"plans":[{"kind":"sight","title":"伏見稲荷大社","startDate":"2026-09-18","startTime":"08:00","place":{"name":"伏見稲荷大社","area":"京都"},"note":"早上 8 点前人少"},{"kind":"meal","title":"祇園 権兵衛","startDate":"2026-09-18","startTime":"12:00","place":{"name":"祇園 権兵衛","area":"祇園"},"note":"周四休"},{"kind":"sight","title":"清水寺","startDate":"2026-09-18","startTime":"14:30","place":{"name":"清水寺","area":"東山"}},{"kind":"sight","title":"二年坂・三年坂","place":{"name":"二年坂","area":"東山"},"note":"傍晚光线好"}]}
        """#, places: [
            "伏見稲荷大社": Candidate(name: "伏見稲荷大社", latitude: 34.9671, longitude: 135.7727),
            "祇園 権兵衛": Candidate(name: "祇園 権兵衛", latitude: 35.0037, longitude: 135.7751),
            "清水寺": Candidate(name: "清水寺", latitude: 34.9949, longitude: 135.7850),
            "二年坂": Candidate(name: "二年坂", latitude: 34.9981, longitude: 135.7808),
        ]),
        DraftSample(title: "Plan Changes", symbol: "calendar.badge.clock", tool: "propose_plan_changes", prompt: "清水寺挪到第二天早上", payload: #"""
        {"changes":[{"plan":"清水寺","action":"reschedule","startDate":"2026-09-19","startTime":"09:00"},{"plan":"祇園 権兵衛","action":"edit_note","note":"改成晚饭，需要预约"},{"plan":"嵐山小火车","action":"cancel"}]}
        """#),
        DraftSample(title: "Expense", symbol: "square.and.pencil", tool: "propose_expense", prompt: "鸟贵族 6820 百合付的，饮料我和百合喝", payload: #"""
        {"merchant":"鳥貴族 四条河原町店","amount":"6820","currency":"JPY","payer":"willow","category":"food","items":[{"name":"焼鳥盛り合わせ","amount":"2400"},{"name":"生ビール","amount":"1960","consumers":["innei","willow"]},{"name":"釜飯","amount":"1280","consumers":["nuka"]},{"name":"唐揚げ","amount":"1180","consumers":["razumi"]}],"note":"饮料两人喝"}
        """#),
        DraftSample(title: "Repayment", symbol: "arrow.left.arrow.right", tool: "propose_repayment", prompt: "nuka 还了我 4600", payload: #"""
        {"from":"nuka","to":"innei","amount":"4600","currency":"JPY","note":"teamLab 门票"}
        """#),
        DraftSample(title: "New Trip", symbol: "suitcase", tool: "propose_ledger", prompt: "下个月和阿猫小林去冲绳", payload: #"""
        {"name":"冲绳 5 日","note":"自驾，北部住两晚","members":["阿猫","小林"],"currency":"JPY","settlementCurrency":"CNY","startsOn":"2026-10-12","endsOn":"2026-10-16","cover":"beach","stays":[{"area":"那霸","checkIn":"2026-10-12","checkOut":"2026-10-14"},{"area":"本部","checkIn":"2026-10-14","checkOut":"2026-10-16"}]}
        """#),
        DraftSample(title: "Booking", symbol: "ticket", tool: "propose_booking", prompt: "订好了京阪酒店两晚 38400", payload: #"""
        {"booking":{"kind":"lodging","title":"ホテル京阪 京都 グランデ","startDate":"2026-09-18","startTime":"15:00","endDate":"2026-09-20","endTime":"11:00","confirmation":"HK2931"},"payment":{"merchant":"ホテル京阪 京都 グランデ","amount":"38400","currency":"JPY","payer":"innei","category":"lodging"}}
        """#),
    ]
}
