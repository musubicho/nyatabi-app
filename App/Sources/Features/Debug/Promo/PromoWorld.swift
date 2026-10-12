#if DEBUG
import Foundation

enum PromoWorld: String, Sendable {
    case kansai, bangkok

    static let current: PromoWorld = {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "-promo-world"), arguments.indices.contains(index + 1) else { return .kansai }
        return PromoWorld(rawValue: arguments[index + 1]) ?? .kansai
    }()

    var content: PromoContent {
        switch self {
        case .kansai: .kansai
        case .bangkok: .bangkok
        }
    }
}

struct PromoSaid: Sendable {
    var prompt: String
    var payload: String
}

struct PromoFlightBooking: Sendable {
    var title: String
    var departs: String
    var arrives: String
    var zone: String
    var endZone: String?
    var confirmation: String
    var merchant: String
    var amount: String
}

struct PromoContent: Sendable {
    var tripName: String
    var homeName: String
    var tripCurrency: String
    var homeCurrency: String
    var tripZone: String
    var checkIn: (city: String, country: String)
    var phones: (alex: String, sam: String)

    var planPrompt: String
    var adjustPrompt: String
    var adjustMoves: [(plan: String, time: String)]
    var flightPrompt: String
    var flight: PromoFlightBooking
    var flightScreenshot: String
    var receiptPhoto: String
    var receiptPayload: String
    var billScreenshot: String
    var billPayload: String

    var taxi: PromoSaid
    var coffee: PromoSaid
    var treat: PromoSaid
    var souvenir: PromoSaid
    var souvenirRates: [String: Decimal]
    var foodQuestion: String
    var foodReply: String
    var foodReplyPace: Int
    var meetChat: (ask: String, reply: String, incoming: String)

    static var current: PromoContent { PromoWorld.current.content }

    static let kansai = PromoContent(
        tripName: "Kansai with friends",
        homeName: "Home",
        tripCurrency: "JPY",
        homeCurrency: "USD",
        tripZone: "Asia/Tokyo",
        checkIn: ("Kyoto", "JP"),
        phones: ("Alex's iPhone", "Sam's iPhone"),
        planPrompt: "3 days in Kyoto, 3 of us, ramen & temples",
        adjustPrompt: "Move Fushimi Inari to the morning",
        adjustMoves: [("Fushimi Inari Taisha", "08:00"), ("Kiyomizu-dera", "10:30"), ("Sannenzaka", "12:00"), ("Ramen Kazan", "13:00")],
        flightPrompt: "Add our flight",
        flight: PromoFlightBooking(title: "Skyline Air · NRT → KIX", departs: "09:20", arrives: "10:55", zone: "Asia/Tokyo", confirmation: "K7QM2D",
                                   merchant: "Skyline Air · NRT → KIX ×3", amount: "18900"),
        flightScreenshot: "flight-confirmation.png",
        receiptPhoto: "ramen-receipt.jpg",
        receiptPayload: #"""
            {"merchant":"Menya Kuromame","amount":"3200","currency":"JPY","payer":"Innei","category":"food","items":[{"name":"Shoyu Ramen","amount":"1100","consumers":["Innei"]},{"name":"Gyoza","amount":"700","consumers":["Sam"]},{"name":"Tonkotsu Ramen","amount":"1400","consumers":["Alex"]}]}
            """#,
        billScreenshot: "electricity-bill.png",
        billPayload: #"{"merchant":"Electricity","amount":"86","currency":"USD","payer":"Innei","category":"utilities","note":"Brightgrid Energy · Sep 1 – Sep 30"}"#,
        taxi: PromoSaid(prompt: "Taxi 2,400, I paid",
                        payload: #"{"merchant":"Taxi","amount":"2400","currency":"JPY","payer":"Innei","category":"transit"}"#),
        coffee: PromoSaid(prompt: "coffee 5.40",
                          payload: #"{"merchant":"Coffee","amount":"5.40","currency":"USD","payer":"Innei","consumers":["Innei"],"category":"drinks"}"#),
        treat: PromoSaid(prompt: "Dinner ¥9,600, I'll treat everyone",
                         payload: #"{"merchant":"Dinner","amount":"9600","currency":"JPY","payer":"Innei","category":"food","treat":{"by":"Innei"}}"#),
        souvenir: PromoSaid(prompt: "Souvenir 25 USD",
                            payload: #"{"merchant":"Souvenir","amount":"25","currency":"USD","payer":"Innei","consumers":["Innei"],"category":"souvenirs"}"#),
        souvenirRates: ["USD": 150],
        foodQuestion: "How much on food so far?",
        foodReply: """
            You've spent **¥48,600** on food so far.

            - Day 1 · ¥20,400: station bento, Pontocho dinner
            - Day 2 · ¥25,500: Ramen Kazan, matcha parfait, kaiseki
            - Day 3 · ¥2,700: Morning Bakery
            """,
        foodReplyPace: 3,
        meetChat: ("Meet at Nishiki Market?", "On my way", "where are you?")
    )
}
#endif
