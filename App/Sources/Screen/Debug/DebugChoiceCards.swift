import LedgerDomain
import LedgerPersistence
import UIKit

// Pick cards on the real chat page over an in-memory trip; replies are canned, nothing reaches a model.
@MainActor enum DebugChoiceCards {
    static let variants = ["place", "place-footprint", "place-answered", "place-dismissed", "date", "date-answered", "date-dismissed", "people", "people-answered", "people-dismissed"]

    static let placeCard = #"{"scene":"place","question":"Where are you right now?","center":{"latitude":35.0007,"longitude":135.7790},"places":[{"ref":1,"placeId":"debug-arabica","name":"% Arabica Kyoto Higashiyama","address":"87-5 Hoshinocho, Higashiyama Ward, Kyoto","latitude":35.0010,"longitude":135.7806,"distanceM":40},{"ref":2,"placeId":"debug-yasaka","name":"Yasaka Pagoda (Hokan-ji)","address":"388 Yasakakamimachi, Higashiyama Ward, Kyoto","latitude":34.9986,"longitude":135.7794,"distanceM":130},{"ref":3,"placeId":"debug-starbucks","name":"Starbucks Ninenzaka Yasaka Chaya","address":"349 Masuyacho, Higashiyama Ward, Kyoto","latitude":34.9981,"longitude":135.7811,"distanceM":210}]}"#

    // Two stays from the footprint: lunch in Gion an hour ago, and a coffee stop earlier.
    static var footprintCard: String {
        let now = Date().timeIntervalSince1970 * 1000
        let minute = 60_000.0
        let lunch = (now - 95 * minute, now - 40 * minute), coffee = (now - 170 * minute, now - 135 * minute)
        return #"{"scene":"place","question":"Where did you have lunch?","places":["#
            + #"{"ref":1,"placeId":"debug-gion-duck","name":"Gion Duck Noodles","address":"Gionmachi Kitagawa, Higashiyama Ward","latitude":35.0037,"longitude":135.7752,"distanceM":25},"#
            + #"{"ref":2,"placeId":"debug-yasaka-udon","name":"Yasaka Udon","address":"Gionmachi Minamigawa, Higashiyama Ward","latitude":35.0030,"longitude":135.7766,"distanceM":110},"#
            + #"{"ref":4,"placeId":"debug-arabica","name":"% Arabica Kyoto Higashiyama","address":"87-5 Hoshinocho, Higashiyama Ward","latitude":35.0010,"longitude":135.7806,"distanceM":15}],"#
            + #""stays":[{"start":\#(lunch.0),"end":\#(lunch.1),"area":"Gion","refs":[1,2]},{"start":\#(coffee.0),"end":\#(coffee.1),"area":"Higashiyama","refs":[4]}]}"#
    }

    private static func day(_ offset: Int) -> String {
        Date().addingTimeInterval(Double(offset) * 86_400).formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day().dateSeparator(.dash))
    }

    static func make(_ variant: String) throws -> ChatViewController {
        let store = try LedgerStore.inMemory()
        let (ledger, _) = try store.createLedger(name: "Kyoto Trip", currency: "JPY", startsOn: day(-1), endsOn: day(2), myName: "Me")
        let friends = try ["Yuri", "Neko", "Momo"].map { try store.addParticipant(ledgerId: ledger.id, name: $0) }
        let me = try store.myParticipantId(ledgerId: ledger.id)
        let conversation = try store.openConversation(ledgerId: ledger.id)
        var clock = Date().addingTimeInterval(-600)
        func add(_ role: MessageRole, _ text: String = "", kind: MessageKind = .text, payload: String? = nil, state: ProposalState? = nil) throws -> Message {
            var message = Message.draft(conversationId: conversation.id, kind: kind, payload: payload, targetLedgerId: nil)
            clock = clock.addingTimeInterval(5)
            message.id = EntityID()
            message.role = role
            message.text = text
            message.status = .complete
            message.proposalState = state
            message.createdAt = clock
            message.updatedAt = clock
            try store.writer.write { try message.insert($0) }
            return message
        }
        let (ask, intro, payload): (String, String, String) = switch variant.split(separator: "-").first {
        case "date": ("Coffee 680 yen", "Which day was the coffee?",
                      #"{"scene":"date","question":"Which day was it?","dates":["\#(day(-1))","\#(day(0))","\#(day(1))","\#(day(2))"]}"#)
        case "people": ("Dinner 12,000 yen", "Who shares this dinner?",
                        #"{"scene":"people","question":"Split with whom?","people":[{"id":"\#(me?.description ?? "")","name":"Me"},"# + friends.map { #"{"id":"\#($0.id)","name":"\#($0.name)"}"# }.joined(separator: ",")
                            + #"],"preselected":["\#(me?.description ?? "")","\#(friends[0].id)"]}"#)
        case "place" where variant == "place-footprint":
            ("Record the place I just had lunch at", "I checked your footprint. Where did you eat?", footprintCard)
        default: ("Record where I am right now", "There are a few places nearby. Which one are you at? Just tap it.", placeCard)
        }
        _ = try add(.user, ask)
        _ = try add(.assistant, intro)
        let state: ProposalState = variant.hasSuffix("dismissed") ? .dismissed : .pending
        let card = try add(.assistant, kind: .choice, payload: payload, state: state)
        if variant.hasSuffix("answered"), let choice = ChoiceCard.decode(payload) {
            let (answer, text): (ChoiceAnswer, String) = switch choice.scene {
            case .place: (try choice.answer(messageId: card.id, place: choice.places[0]), String(localized: "I'm here"))
            case .date: (try choice.answer(messageId: card.id, date: choice.dates[1]), DayFormat.monthDay(choice.dates[1]) ?? "")
            case .people: (try choice.answer(messageId: card.id, people: Set(choice.preselected)), "Split with Me and Yuri")
            case .card: throw ProposalError.malformed(.uiCard)
            }
            _ = try store.appendUserTurn(conversationId: conversation.id, text: text, answer: answer)
            try store.writer.write { db in
                try db.execute(sql: "UPDATE message SET text = ?, status = 'complete' WHERE conversationId = ? AND role = 'assistant' AND status = 'streaming'",
                               arguments: ["Got it, noted.", conversation.id.description])
            }
        }
        if state == .dismissed { _ = try add(.user, "Never mind, the first one") }
        let session = ChatSession(fakeConversation: conversation, scope: .ledger(ledger), reply: "Got it, noted.", store: store)
        return ChatViewController(session: session)
    }
}
