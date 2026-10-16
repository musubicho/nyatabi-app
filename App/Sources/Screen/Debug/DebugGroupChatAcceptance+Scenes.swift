import LedgerDomain
import LedgerPersistence
import LedgerSync
import UIKit

extension GroupChatAcceptance {
    @MainActor
    static func stage(_ scenario: Scenario, _ cast: Cast) throws -> (stage: GroupChatStage, focus: EntityID?) {
        var stage = GroupChatStage(online: true, agentReady: true)
        var focus: EntityID?
        switch scenario {
        case .thread, .offline, .ended:
            try thread(cast)
            if scenario == .offline { stage.online = false }
            if scenario == .ended { try AppServices.store.archiveLedger(id: cast.ledger.id) }
        case .reply:
            try thread(cast)
            stage.compose = .reply(cast.messages[3].id)
        case .edit:
            try thread(cast)
            stage.compose = .edit(cast.messages[4].id)
        case .mention:
            try thread(cast)
            stage.compose = .text("@")
        case .empty:
            break
        case .history:
            focus = try history(cast)
        case .pending:
            try pending(cast)
        case .photos:
            try photos(cast)
        case .location:
            try location(cast)
        case .musubi:
            stage = try musubi(cast, stage)
        case .cards:
            try cards(cast)
        case .left:
            try thread(cast)
            try cast.draft("我已经退出这趟旅行了", failure: "NOT_MEMBER")
            try cast.leave()
        }
        return (stage, focus)
    }

    @MainActor
    private static func thread(_ cast: Cast) throws {
        try cast.post([
            Message(from: .shiro, body: "明天几点出发？", minutesAgo: 22 * 60),
            Message(from: .shiro, body: "到京都了，先去酒店放行李", minutesAgo: 95),
            Message(from: .shiro, body: "晚饭想吃烤肉还是拉面？", minutesAgo: 94),
            Message(from: .mika, body: "@innei 拉面！上次那家一乘寺的", minutesAgo: 92, mentions: [.me],
                    reactions: ["👍": [.shiro, .me], "😂": [.taro]]),
            Message(from: .me, body: "好，我订 7 点，@Shiro @Mika 记得带护照", minutesAgo: 70, mentions: [.shiro, .mika], replyTo: 3),
            Message(from: .taro, body: "我晚点到，大概八点", minutesAgo: 68, replyTo: 4, reactions: ["🙏": [.me]], edited: true),
            Message(from: .shiro, body: "这条发错了", minutesAgo: 66, recalled: true),
            Message(from: .me, body: "手滑", minutesAgo: 65, recalled: true),
            Message(from: .mika, body: String(repeating: "长消息会换行到很多行，", count: 8), minutesAgo: 30),
            Message(from: .taro, body: "Running a bit late — grab a table near the window if you can.", minutesAgo: 3),
        ])
    }

    @MainActor
    private static func history(_ cast: Cast) throws -> EntityID? {
        let lines = ["早", "Morning!", "今天去哪", "先去清水寺", "好的", "我买了票", "👍", "等我五分钟", "到了", "人好多"]
        let people: [Person] = [.shiro, .mika, .taro, .me]
        try cast.post((0..<120).map { index in
            Message(from: people[index % people.count], body: "\(lines[index % lines.count]) #\(index + 1)", minutesAgo: Double(120 - index) * 6)
        })
        return cast.messages[20].id
    }

    @MainActor
    private static func pending(_ cast: Cast) throws {
        try cast.post([
            Message(from: .shiro, body: "晚饭想吃烤肉还是拉面？", minutesAgo: 12),
            Message(from: .mika, body: "都行", minutesAgo: 11),
        ])
        try cast.draft("拉面！")
        try cast.draft("我到门口了", secondsAgo: 20)
        try cast.draft(images: [try Picture.fuji.local(), try Picture.city.local()].compactMap { $0 }, secondsAgo: 20)
        try cast.draft("网断了这条没发出去", secondsAgo: 300, failure: "TIMEOUT")
        try cast.draft(images: [try Picture.fuji.local()].compactMap { $0 }, secondsAgo: 240, failure: "STORAGE_FULL")
        try cast.draft("原图太大", images: [try Picture.cat.local()].compactMap { $0 }, secondsAgo: 180, failure: "PAYLOAD_TOO_LARGE")
    }

    @MainActor
    private static func photos(_ cast: Cast) throws {
        let id = cast.ledger.id
        let set = { (pictures: [Picture], cached: Bool, deleted: Bool) in
            pictures.compactMap { $0.remote(id, cached: cached, deleted: deleted) }
        }
        try cast.post([
            Message(from: .shiro, minutesAgo: 60, images: [Picture.cat.remote(id, size: Picture.portrait)].compactMap { $0 }),
            Message(from: .shiro, body: "酒店窗外", minutesAgo: 59, images: set([.fuji], true, false)),
            Message(from: .me, minutesAgo: 50, images: set([.fuji, .city], true, false)),
            Message(from: .mika, body: "今天的晚霞", minutesAgo: 40, images: set([.cat, .fuji, .city], true, false)),
            Message(from: .me, minutesAgo: 35, images: set([.fuji, .city, .cat, .promenade], true, false)),
            Message(from: .taro, minutesAgo: 30, images: set([.city, .cat, .fuji, .promenade, .fuji, .cat], true, false)),
            Message(from: .taro, minutesAgo: 20, images: set([.fuji], true, true)),
            Message(from: .shiro, minutesAgo: 15, images: set([.fuji, .cat], true, true)),
            Message(from: .mika, body: "Thumbnail still on its way", minutesAgo: 5, images: set([.promenade, .city, .fuji], false, false)),
        ])
    }

    @MainActor
    private static func location(_ cast: Cast) throws {
        let now = cast.now
        let live = { (started: Double, expires: Double, stopped: Double?) in
            GroupLocation.live(GroupLive(startedAt: now.addingTimeInterval(started * 60), expiresAt: now.addingTimeInterval(expires * 60),
                                         stoppedAt: stopped.map { now.addingTimeInterval($0 * 60) }))
        }
        try cast.post([
            Message(from: .shiro, minutesAgo: 80, location: .point(GroupPoint(lat: 34.96714, lng: 135.77267, name: "伏見稲荷大社",
                                                                            address: "京都府京都市伏見区深草藪之内町68", providerId: "ui-inari", provider: "apple"))),
            Message(from: .me, minutesAgo: 75, location: .point(GroupPoint(lat: 35.01163, lng: 135.76809, accuracy: 12))),
            Message(from: .shiro, minutesAgo: 70, location: live(-70, 50, -10)),
            Message(from: .mika, minutesAgo: 48, location: live(-48, 72, nil)),
            Message(from: .taro, minutesAgo: 30, location: live(-30, 15, nil)),
            Message(from: .me, minutesAgo: 5, location: live(-5, 55, nil)),
        ])
        let fixes: [(Person, Double, Double, Double)] = [(.mika, 35.00366, 135.77880, 20), (.taro, 34.98580, 135.75880, 6 * 60)]
        for (person, lat, lng, ago) in fixes {
            CompanionLocations.shared.apply(CompanionUpdate(ledgerId: cast.ledger.id, deviceId: person.device,
                                                            fix: CompanionFix(latitude: lat, longitude: lng, accuracy: 10, at: now.addingTimeInterval(-ago), live: true)))
        }
        try cast.draft(location: .point(GroupPoint(lat: 35.00393, lng: 135.77510, name: "Gion Shijo")))
    }

    @MainActor
    private static func musubi(_ cast: Cast, _ stage: GroupChatStage) throws -> GroupChatStage {
        var stage = stage
        let posted = try cast.post([
            Message(from: .mika, body: "@\(GroupPeople.agentName) 明天岚山几点出发比较好？", minutesAgo: 40, mentions: [.musubi]),
            Message(from: .musubi, body: "8:30 前到嵯峨岚山站，先去竹林，人少很多。从酒店坐 JR 约 25 分钟，7:50 出门就够。", minutesAgo: 39,
                    invokedBy: .mika, trigger: 0),
            Message(from: .musubi, body: "回来的路上可以在嵐山站附近吃豆腐料理。", minutesAgo: 39, invokedBy: .mika, trigger: 0),
            Message(from: .me, body: "昨晚居酒屋一共 ¥18,600，我先付了", minutesAgo: 10),
            Message(from: .me, body: "明早 8:30 岚山站集合", minutesAgo: 6),
            Message(from: .shiro, body: "@\(GroupPeople.agentName) 附近有什么好吃的？", minutesAgo: 1, mentions: [.musubi]),
        ])
        let expires = cast.now.addingTimeInterval(3600)
        let expense = GroupSuggestion(id: EntityID(), ledgerId: cast.ledger.id, intent: .expense, triggerId: posted[3].id, expiresAt: expires)
        let plan = GroupSuggestion(id: EntityID(), ledgerId: cast.ledger.id, intent: .plan, triggerId: posted[4].id, expiresAt: expires)
        stage.suggestions = [expense, plan]
        stage.asking = [plan.id]
        stage.typing = [cast.id(.shiro)]
        return stage
    }

    @MainActor
    private static func cards(_ cast: Cast) throws {
        let lunch = #"{"merchant":"Ramen Kagetsu","amount":"6000","currency":"JPY","payer":"innei","category":"food","items":[{"name":"Ramen set","amount":"6000","consumers":["innei","Mika","Shiro"]}]}"#
        let taxi = #"{"merchant":"MK Taxi","amount":"3600","currency":"JPY","payer":"Mika","category":"transit","items":[{"name":"Taxi","amount":"3600","consumers":["innei","Mika","Shiro"]}]}"#
        let repay = #"{"from":"Shiro","to":"innei","amount":"2000","currency":"JPY","note":"Lunch"}"#
        let plans = #"{"plans":[{"kind":"sight","title":"Arashiyama bamboo grove","startDate":"2026-11-03","startTime":"08:30"},{"kind":"meal","title":"Yudofu lunch","startDate":"2026-11-03","startTime":"12:00"}]}"#
        let hotel = #"{"booking":{"kind":"lodging","title":"Hotel Kanra","startDate":"2026-11-02","endDate":"2026-11-05","confirmation":"KX-4821"},"payment":{"merchant":"Hotel Kanra","amount":"84000","currency":"JPY","payer":"innei"}}"#
        let card = { (kind: GroupAgentCard.Kind, tool: String, payload: String) in GroupAgentCard(kind: kind, tool: tool, payload: payload) }
        try cast.post([
            Message(from: .me, body: "@\(GroupPeople.agentName) Record lunch, ¥6,000 for the three of us", minutesAgo: 50, mentions: [.musubi]),
            Message(from: .musubi, body: "Here's the expense. Check it and tap Record.", minutesAgo: 49, invokedBy: .me, trigger: 0),
            Message(from: .musubi, minutesAgo: 49, invokedBy: .me, trigger: 0, card: card(.proposal, "propose_expense", lunch)),
            Message(from: .mika, body: "@\(GroupPeople.agentName) 出租车 3600 记一下", minutesAgo: 40, mentions: [.musubi]),
            Message(from: .musubi, minutesAgo: 39, invokedBy: .mika, trigger: 3, card: card(.proposal, "propose_expense", taxi)),
            Message(from: .musubi, minutesAgo: 30, invokedBy: .mika, trigger: 3, card: card(.proposal, "propose_expense", taxi), cardState: .dismissed),
            Message(from: .me, body: "@\(GroupPeople.agentName) Shiro 还我午饭钱", minutesAgo: 20, mentions: [.musubi]),
            Message(from: .musubi, minutesAgo: 19, invokedBy: .me, trigger: 6, card: card(.repayment, "propose_repayment", repay)),
            Message(from: .musubi, minutesAgo: 10, invokedBy: .mika, trigger: 3, card: card(.planProposal, "propose_plans", plans)),
            Message(from: .musubi, minutesAgo: 5, invokedBy: .me, trigger: 6, card: card(.booking, "propose_booking", hotel)),
        ])
    }
}
