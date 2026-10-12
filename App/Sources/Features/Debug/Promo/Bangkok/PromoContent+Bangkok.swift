#if DEBUG
import Foundation

extension PromoContent {
    static let bangkok = PromoContent(
        tripName: "曼谷之旅",
        homeName: "家",
        tripCurrency: "THB",
        homeCurrency: "SGD",
        tripZone: "Asia/Bangkok",
        checkIn: ("曼谷", "TH"),
        phones: ("Alex 的 iPhone", "Sam 的 iPhone"),
        planPrompt: "曼谷三天，三个人，想逛寺庙、吃路边摊",
        adjustPrompt: "把郑王庙挪到上午",
        adjustMoves: [("郑王庙", "08:00"), ("大皇宫", "10:30"), ("卧佛寺", "12:00"), ("船面小馆", "13:00")],
        flightPrompt: "把我们的航班加进去",
        flight: PromoFlightBooking(title: "Skyline Air · SIN → BKK", departs: "09:20", arrives: "10:45", zone: "Asia/Singapore", endZone: "Asia/Bangkok",
                                   confirmation: "S7QM2D", merchant: "Skyline Air · SIN → BKK ×3", amount: "15600"),
        flightScreenshot: "flight-confirmation-zh.png",
        receiptPhoto: "bangkok-receipt.jpg",
        receiptPayload: #"""
            {"merchant":"Saeng Dao Kitchen","amount":"520","currency":"THB","payer":"Innei","category":"food","items":[{"name":"泰式炒河粉","amount":"160","consumers":["Innei"]},{"name":"芒果糯米饭","amount":"120","consumers":["Sam"]},{"name":"冬阴功汤","amount":"240","consumers":["Alex"]}]}
            """#,
        billScreenshot: "electricity-bill-zh.png",
        billPayload: #"{"merchant":"电费","amount":"86.40","currency":"SGD","payer":"Innei","category":"utilities","note":"Brightgrid Energy · 9月1日 – 9月30日"}"#,
        taxi: PromoSaid(prompt: "嘟嘟车 300，我付的",
                        payload: #"{"merchant":"嘟嘟车","amount":"300","currency":"THB","payer":"Innei","category":"taxi"}"#),
        coffee: PromoSaid(prompt: "咖啡 5.40",
                          payload: #"{"merchant":"咖啡","amount":"5.40","currency":"SGD","payer":"Innei","consumers":["Innei"],"category":"drinks"}"#),
        treat: PromoSaid(prompt: "晚饭 2,400 泰铢，我请大家",
                         payload: #"{"merchant":"晚饭","amount":"2400","currency":"THB","payer":"Innei","category":"food","treat":{"by":"Innei"}}"#),
        souvenir: PromoSaid(prompt: "纪念品 25 新元",
                            payload: #"{"merchant":"纪念品","amount":"25","currency":"SGD","payer":"Innei","consumers":["Innei"],"category":"souvenirs"}"#),
        souvenirRates: ["SGD": 26],
        foodQuestion: "到现在吃饭花了多少？",
        foodReply: """
            到现在吃饭一共花了 **฿4,290**。

            - 第 1 天 · ฿930：车站鸡饭、阿泰炒河粉
            - 第 2 天 · ฿3,150：船面小馆、芒果糯米饭、暹罗冬阴功
            - 第 3 天 · ฿210：河畔早餐铺
            """,
        foodReplyPace: 4,
        meetChat: ("在耀华力路碰头？", "马上到", "你们在哪？")
    )
}
#endif
