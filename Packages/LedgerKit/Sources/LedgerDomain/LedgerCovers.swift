import Foundation

public enum LedgerCovers {
    public static let fallback = "notebook"
    public static let all = rules.map(\.cover) + [fallback]

    private static let rules: [(cover: String, keywords: [String])] = [
        ("snow", ["滑雪", "雪山", "北海道", "ski"]),
        ("camping", ["露营", "徒步", "爬山", "登山", "camp"]),
        ("island", ["海边", "海岛", "海滩", "岛", "冲绳", "三亚", "泰国", "普吉", "巴厘", "夏威夷", "beach"]),
        ("hotpot", ["火锅", "聚餐", "吃饭", "饭局"]),
        ("cake", ["生日", "派对", "庆祝", "party"]),
        ("beer", ["团建", "聚会", "喝酒", "酒局"]),
        ("apartment", ["合租", "室友", "房租"]),
        ("couple", ["情侣", "约会", "纪念日"]),
        ("family", ["家庭", "家用", "爸妈", "家里"]),
        ("football", ["球队", "运动", "健身", "足球", "篮球"]),
        ("hongbao", ["份子", "礼金", "随礼", "红包"]),
        ("cart", ["拼单", "团购", "代购"]),
        ("fuji", ["日本", "东京", "京都", "大阪", "奈良", "名古屋", "福冈", "japan", "tokyo", "osaka", "kyoto"]),
        ("city", ["首尔", "上海", "香港", "台北", "新加坡", "纽约", "巴黎", "伦敦", "城市", "seoul"]),
        ("suitcase", ["旅行", "旅游", "出差", "游", "trip", "travel"]),
    ]

    public static func cover(type: String, name: String) -> String {
        all.contains(type) ? type : cover(for: name)
    }

    public static func cover(for ledgerName: String) -> String {
        rules.first { $0.keywords.contains { ledgerName.localizedCaseInsensitiveContains($0) } }?.cover ?? fallback
    }
}
