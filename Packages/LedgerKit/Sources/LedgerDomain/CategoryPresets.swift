import Foundation

public struct CategoryPreset: Hashable, Sendable {
    public var id: String
    public var symbol: String
    public var synonyms: [String]

    public var name: String { CategoryPresets.localizedName(id) }
}

public enum CategoryPresets {
    public static let other = "other"

    public static let all: [CategoryPreset] = [
        CategoryPreset(id: "food", symbol: "fork.knife", synonyms: ["餐饮", "吃饭", "早餐", "午餐", "晚餐", "早饭", "午饭", "晚饭", "夜宵", "宵夜", "居酒屋", "拉面", "寿司", "餐厅", "食堂", "定食", "便当", "盖饭", "炒饭", "火锅", "烤肉", "烧肉", "汉堡", "麦当劳", "肯德基", "吉野家", "牛丼", "天妇罗", "乌冬", "ランチ", "ラーメン", "レストラン", "焼肉", "うどん", "そば", "弁当", "丼", "マクドナルド", "すき家", "松屋", "restaurant", "lunch", "dinner", "breakfast", "brunch", "ramen", "sushi", "burger", "McDonald", "KFC"]),
        CategoryPreset(id: "drinks", symbol: "cup.and.saucer.fill", synonyms: ["饮品", "咖啡", "奶茶", "茶", "饮料", "果汁", "コーヒー", "カフェ", "coffee", "cafe"]),
        CategoryPreset(id: "convenience", symbol: "cart.fill", synonyms: ["便利店", "药妆", "零食", "ドラッグストア", "おやつ"]),
        CategoryPreset(id: "alcohol", symbol: "wineglass.fill", synonyms: ["酒水", "啤酒", "清酒", "烧酒", "红酒", "威士忌", "酒吧", "ビール", "日本酒", "beer", "wine"]),
        CategoryPreset(id: "desserts", symbol: "birthday.cake.fill", synonyms: ["甜品", "甜点", "蛋糕", "冰淇淋", "和果子", "鲷鱼烧", "面包", "ケーキ", "アイス", "dessert", "cake"]),
        CategoryPreset(id: "takeout", symbol: "takeoutbag.and.cup.and.straw.fill", synonyms: ["外卖", "Uber Eats", "美团", "饿了么", "出前館", "出前", "delivery"]),
        CategoryPreset(id: "groceries", symbol: "basket.fill", synonyms: ["买菜", "超市", "生鲜", "菜市场", "水果", "スーパー", "supermarket"]),
        CategoryPreset(id: "household", symbol: "bubbles.and.sparkles.fill", synonyms: ["日用", "日用品", "纸巾", "洗护", "洗衣", "洗剤", "toiletries", "laundry"]),
        CategoryPreset(id: "transit", symbol: "tram.fill", synonyms: ["交通", "电车", "地铁", "新干线", "巴士", "公交", "JR", "Suica", "火车", "高铁", "電車", "地下鉄", "新幹線", "subway"]),
        CategoryPreset(id: "flights", symbol: "airplane", synonyms: ["机票", "航班", "飞机", "行李额", "飛行機", "flight"]),
        CategoryPreset(id: "taxi", symbol: "car.fill", synonyms: ["打车", "出租", "Uber", "滴滴"]),
        CategoryPreset(id: "driving", symbol: "fuelpump.fill", synonyms: ["自驾", "租车", "加油", "停车", "过路费", "高速", "ETC", "レンタカー", "ガソリン", "駐車", "rental car", "parking"]),
        CategoryPreset(id: "lodging", symbol: "bed.double.fill", synonyms: ["住宿", "酒店", "民宿", "Airbnb", "旅馆", "青旅", "ホテル", "旅館", "hotel", "hostel"]),
        CategoryPreset(id: "tickets", symbol: "ticket.fill", synonyms: ["门票", "景点", "博物馆", "展览", "乐园", "摩天轮", "过山车", "入場", "美術館", "博物館", "観覧車", "ジェットコースター", "museum", "admission", "Ferris wheel"]),
        CategoryPreset(id: "activities", symbol: "figure.surfing", synonyms: ["体验", "冲浪", "潜水", "浮潜", "滑雪", "和服", "一日游", "体験", "サーフィン", "ダイビング", "シュノーケル", "スキー場", "着物", "ツアー", "activity", "surfing", "diving", "snorkeling", "skiing", "kayak"]),
        CategoryPreset(id: "visa_insurance", symbol: "person.text.rectangle.fill", synonyms: ["签证保险", "签证", "保险", "手续费", "换汇", "ビザ", "保険", "手数料", "両替", "visa", "insurance"]),
        CategoryPreset(id: "shopping", symbol: "bag.fill", synonyms: ["购物", "衣服", "电器", "周边", "服装", "家電", "clothes"]),
        CategoryPreset(id: "souvenirs", symbol: "gift.fill", synonyms: ["手信", "礼物", "伴手礼", "纪念品", "土産", "プレゼント", "souvenir", "gift"]),
        CategoryPreset(id: "entertainment", symbol: "gamecontroller.fill", synonyms: ["娱乐", "KTV", "温泉", "游戏", "按摩", "电影", "カラオケ", "ゲーム", "映画", "karaoke", "movie"]),
        CategoryPreset(id: "medical", symbol: "cross.case.fill", synonyms: ["医疗", "药", "诊所", "医院", "薬", "病院", "pharmacy", "clinic"]),
        CategoryPreset(id: "telecom", symbol: "simcard.fill", synonyms: ["通讯", "SIM", "流量", "WiFi", "话费"]),
        CategoryPreset(id: "subscriptions", symbol: "repeat.circle.fill", synonyms: ["订阅", "会员", "流媒体", "Netflix", "Spotify", "iCloud"]),
        CategoryPreset(id: "rent", symbol: "house.fill", synonyms: ["房租", "租金", "物业", "管理費"]),
        CategoryPreset(id: "utilities", symbol: "bolt.fill", synonyms: ["水电", "水费", "电费", "燃气", "煤气", "网费", "宽带", "電気代", "ガス代", "水道代", "electricity", "internet"]),
        CategoryPreset(id: other, symbol: "tag.fill", synonyms: []),
    ]

    public static func preset(for category: String?) -> CategoryPreset? {
        guard let value = category?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        return all.first { $0.id == value } ?? all.first { $0.synonyms.contains { value.localizedCaseInsensitiveContains($0) } }
    }

    public static func displayName(for category: String?) -> String? {
        guard let category else { return nil }
        return all.contains { $0.id == category } ? localizedName(category) : category
    }

    static func localizedName(_ id: String) -> String {
        switch id {
        case "food": String(localized: "Food", bundle: .module)
        case "drinks": String(localized: "Drinks", bundle: .module)
        case "convenience": String(localized: "Convenience Store", bundle: .module)
        case "alcohol": String(localized: "Alcohol", bundle: .module)
        case "desserts": String(localized: "Desserts", bundle: .module)
        case "takeout": String(localized: "Takeout", bundle: .module)
        case "groceries": String(localized: "Groceries", bundle: .module)
        case "household": String(localized: "Household", bundle: .module)
        case "transit": String(localized: "Transit", bundle: .module)
        case "flights": String(localized: "Flights", bundle: .module)
        case "taxi": String(localized: "Taxi", bundle: .module)
        case "driving": String(localized: "Driving", bundle: .module)
        case "lodging": String(localized: "Lodging", bundle: .module)
        case "tickets": String(localized: "Tickets", bundle: .module)
        case "activities": String(localized: "Activities", bundle: .module)
        case "visa_insurance": String(localized: "Visa & Insurance", bundle: .module)
        case "shopping": String(localized: "Shopping", bundle: .module)
        case "souvenirs": String(localized: "Souvenirs", bundle: .module)
        case "entertainment": String(localized: "Entertainment", bundle: .module)
        case "medical": String(localized: "Medical", bundle: .module)
        case "telecom": String(localized: "Phone & Data", bundle: .module)
        case "subscriptions": String(localized: "Subscriptions", bundle: .module)
        case "rent": String(localized: "Rent", bundle: .module)
        case "utilities": String(localized: "Utilities", bundle: .module)
        default: String(localized: "Other", bundle: .module)
        }
    }
}
