import Foundation

public enum LedgerCovers {
    public static let fallback = "notebook"
    public static let all = [
        "fuji", "torii", "sakura", "onsen", "city", "island", "snow", "camping", "themepark", "car", "train", "suitcase",
        "hotpot", "ramen", "cafe", "cake", "beer", "concert",
        "wedding", "couple", "family", "baby", "pet", "apartment", "study", "football", "hongbao", "cart", fallback,
    ]

    private static let rules: [(cover: String, keywords: [String])] = [
        ("snow", ["滑雪", "雪山", "北海道", "ski"]),
        ("camping", ["露营", "徒步", "爬山", "登山", "camp"]),
        ("onsen", ["温泉", "泡汤", "箱根", "别府", "由布院", "汤布院", "草津", "onsen", "hot spring"]),
        ("sakura", ["赏樱", "樱花", "花见", "赏花", "sakura", "cherry blossom"]),
        ("torii", ["神社", "寺", "鸟居", "参拜", "御朱印", "shrine", "temple"]),
        ("themepark", ["迪士尼", "环球影城", "游乐园", "乐园", "主题公园", "disney", "universal", "theme park"]),
        ("island", ["海边", "海岛", "海滩", "岛", "冲绳", "三亚", "泰国", "普吉", "巴厘", "夏威夷", "beach"]),
        ("wedding", ["婚礼", "结婚", "婚纱", "备婚", "wedding"]),
        ("baby", ["宝宝", "育儿", "母婴", "奶粉", "带娃", "baby"]),
        ("pet", ["宠物", "猫粮", "狗粮", "养猫", "养狗", "铲屎", "毛孩子"]),
        ("study", ["学费", "课程", "考试", "学习", "培训", "留学", "考研", "study", "school"]),
        ("concert", ["演唱会", "音乐节", "音乐会", "演出", "concert"]),
        ("ramen", ["拉面", "寿司", "日料", "居酒屋", "ramen", "sushi"]),
        ("cafe", ["咖啡", "下午茶", "探店", "cafe", "café", "coffee"]),
        ("hotpot", ["火锅", "聚餐", "吃饭", "饭局"]),
        ("cake", ["生日", "派对", "庆祝", "party"]),
        ("beer", ["团建", "聚会", "喝酒", "酒局"]),
        ("apartment", ["合租", "室友", "房租"]),
        ("couple", ["情侣", "约会", "纪念日"]),
        ("family", ["家庭", "家用", "爸妈", "家里"]),
        ("football", ["球队", "运动", "健身", "足球", "篮球"]),
        ("hongbao", ["份子", "礼金", "随礼", "红包"]),
        ("cart", ["拼单", "团购", "代购"]),
        ("car", ["自驾", "租车", "开车", "road trip"]),
        ("train", ["高铁", "新干线", "火车", "动车", "铁路", "铁道", "railway", "shinkansen"]),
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
