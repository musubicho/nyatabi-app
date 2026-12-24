import Foundation
import LedgerDomain
import LedgerPersistence

// Japanese stops follow Suica records and the GPS track; international flights are demo data.
enum DebugSeedTrip {
    typealias Linked = (id: EntityID, place: Candidate?)

    private static func spot(_ name: String, _ lat: Double, _ lon: Double, _ category: String) -> Candidate {
        Candidate(name: name, latitude: lat, longitude: lon, providerId: "seed-\(name)", category: category)
    }

    static func seed(_ store: LedgerStore, ledgerId: EntityID, expenses: [String: Linked]) throws {
        @discardableResult
        func add(_ kind: PlanKind, _ title: String, _ day: String, _ time: String?, at place: Candidate? = nil, to end: Candidate? = nil,
                 until endDay: String? = nil, _ endTime: String? = nil, note: String? = nil, confirmation: String? = nil,
                 link: String? = nil, zone: String = "Asia/Tokyo", endZone: String? = nil) throws -> Plan {
            let linked = link.flatMap { expenses[$0] }
            let plan = try store.savePlan(id: nil, PlanDraft(
                ledgerId: ledgerId, kind: kind, title: title, startDate: "2026-\(day)", startTime: time,
                endDate: (endDay ?? (endTime == nil ? nil : day)).map { "2026-\($0)" }, endTime: endTime,
                timeZone: zone, endTimeZone: endZone, confirmation: confirmation, note: note
            ), place: place ?? linked?.place, endPlace: end)
            if let linked { try store.setExpensePlan(expenseId: linked.id, planId: plan.id) }
            return plan
        }
        func ride(_ title: String, _ day: String, _ from: Candidate, _ time: String, _ to: Candidate, _ endTime: String?, note: String? = nil, link: String? = nil) throws {
            try add(.train, title, day, time, at: from, to: to, until: day, endTime, note: note, link: link)
        }
        func station(_ name: String, _ lat: Double, _ lon: Double) -> Candidate { spot(name, lat, lon, "transit") }
        func sight(_ name: String, _ lat: Double, _ lon: Double) -> Candidate { spot(name, lat, lon, "tickets") }
        func food(_ name: String, _ lat: Double, _ lon: Double) -> Candidate { spot(name, lat, lon, "food") }

        let incheon = station("Incheon International Airport", 37.4602, 126.4407)
        let narita = station("成田空港 第2ターミナル", 35.7720, 140.3929)
        let narita2 = station("空港第2ビル", 35.772967, 140.387639)
        let oshiage = station("押上", 35.71075, 139.812889)
        let sumiyoshi = station("住吉", 35.689306, 139.816056)
        let kikukawa = station("菊川", 35.688389, 139.806028)
        let uenoOkachimachi = station("上野御徒町", 35.707977, 139.7733)
        let iwamotocho = station("岩本町", 35.695556, 139.775861)
        let suehirocho = station("末広町", 35.702944, 139.771667)
        let tawaramachi = station("田原町", 35.709861, 139.790778)
        let asakusa = station("浅草", 35.712083, 139.798417)
        let higashiNihombashi = station("東日本橋", 35.692, 139.7847)
        let toyosu = station("豊洲", 35.655, 139.796111)
        let shinToyosu = station("新豊洲", 35.648667, 139.790056)
        let daiba = station("台場", 35.625889, 139.771417)
        let shiodome = station("汐留", 35.662917, 139.759972)
        let bakuroYokoyama = station("馬喰横山", 35.69212, 139.78279)
        let bakurocho = station("馬喰町", 35.693361, 139.782389)
        let yokohama = station("横浜", 35.466111, 139.6225)
        let atami = station("熱海", 35.103608, 139.077444)
        let kyoto = station("京都", 34.985458, 135.757756)
        let shijo = station("四条", 35.003667, 135.759108)
        let kiyomizuGojo = station("清水五条", 34.996108, 135.768528)
        let inari = station("稲荷", 34.966833, 135.77085)
        let karasumaOike = station("烏丸御池", 35.010517, 135.759639)
        let kameshima = station("亀島", 35.1775, 136.876944)
        let sakae = station("栄", 35.169722, 136.908611)
        let nagoya = station("名古屋", 35.170694, 136.881637)
        let shinOsaka = station("新大阪", 34.733483, 135.500114)
        let namba = station("難波", 34.663411, 135.501911)
        let kansaiStation = station("関西空港", 34.435911, 135.243492)
        let kix = station("関西国際空港 第1ターミナル", 34.4389, 135.2321)

        try add(.flight, "去程航班", "09-15", nil, at: incheon, to: narita, until: "09-15", "14:22", link: "机票 去程", zone: "Asia/Seoul", endZone: "Asia/Tokyo")
        try add(.meal, "宮武讃岐うどん", "09-15", "15:20", at: food("宮武讃岐うどん 成田空港", 35.77765, 140.38591))
        try ride("京成スカイアクセス線", "09-15", narita2, "16:15", oshiage, "16:59", note: "Suica ¥1,194")
        try ride("半蔵門線", "09-15", oshiage, "17:04", sumiyoshi, "17:19", note: "Suica ¥178")
        try add(.lodging, "Airbnb 东京·墨田区", "09-15", "17:37", until: "09-18", "10:19", confirmation: "HMDEMO0001", link: "Airbnb 东京·墨田区 3晚")
        try ride("都営新宿線・大江戸線", "09-15", kikukawa, "18:24", uenoOkachimachi, nil, note: "森下换乘 · Suica ¥220")
        try add(.meal, "鳥貴族 上野御徒町", "09-15", "20:20", at: food("鳥貴族 上野御徒町", 35.70711, 139.77354))
        try ride("大江戸線・都営新宿線", "09-15", uenoOkachimachi, "21:13", kikukawa, "21:35", note: "森下换乘 · Suica ¥220")

        try ride("都営新宿線", "09-16", kikukawa, "12:01", iwamotocho, "12:24", note: "Suica ¥178")
        try add(.meal, "はま寿司 秋葉原", "09-16", "13:30", at: food("はま寿司 秋葉原", 35.69841, 139.77444))
        try add(.sight, "秋叶原 · 书店和 Animate", "09-16", "15:30", at: sight("秋葉原", 35.69923, 139.77167), until: "09-16", "17:10", note: "下了一整天雨")
        try ride("銀座線", "09-16", suehirocho, "17:12", tawaramachi, "17:38", note: "Suica ¥178")
        try add(.meal, "平城苑 浅草", "09-16", "17:45", at: food("平城苑 浅草", 35.71240, 139.79326), until: "09-16", "19:25", note: "和牛烤肉")
        try ride("都営浅草線", "09-16", asakusa, "21:37", higashiNihombashi, "21:55", note: "Suica ¥178")

        try ride("ゆりかもめ", "09-17", toyosu, "14:06", shinToyosu, "14:12", note: "Suica ¥189")
        try add(.sight, "teamLab Planets", "09-17", "14:16", until: "09-17", "18:19", link: "teamLab Planets TOKYO")
        try ride("ゆりかもめ", "09-17", shinToyosu, "18:26", daiba, "18:39", note: "Suica ¥325")
        try add(.meal, "リンガーハット", "09-17", "19:10", at: food("アクアシティお台場", 35.6274, 139.7731), note: "长崎拉面")
        try ride("ゆりかもめ", "09-17", daiba, "21:02", shiodome, "21:14", note: "Suica ¥325")
        try ride("大江戸線・都営新宿線", "09-17", shiodome, "21:18", kikukawa, "21:46", note: "森下换乘 · Suica ¥220")

        try ride("都営新宿線", "09-18", kikukawa, "10:22", bakuroYokoyama, "10:30", note: "Suica ¥178")
        try ride("JR 総武快速線・東海道線", "09-18", bakurocho, "10:38", yokohama, "11:27", note: "东京换乘 · Suica ¥616")
        try add(.meal, "かにチャーハンの店 横浜店", "09-18", "12:30", at: food("かにチャーハンの店 横浜店", 35.46567, 139.62076))
        try ride("JR 東海道線", "09-18", yokohama, "16:46", atami, "18:01", note: "Suica ¥1,408")
        try add(.other, "TOYOTA 租车", "09-18", "18:15", until: "09-21", "11:15", note: "3 天含 Full PKG，热海站取还", confirmation: "12345678900", link: "TOYOTA 租车 热海站店 3天")
        try add(.meal, "五味八珍 ラスカ熱海店", "09-18", "20:00", link: "五味八珍 ラスカ热海店")
        try add(.lodging, "Airbnb 伊东设计师公寓 301", "09-18", "21:54", until: "09-20", "11:35", confirmation: "HMDEMO0003", link: "Airbnb 伊东设计师公寓 301 2晚")

        try add(.sight, "大室山", "09-19", "13:02", at: sight("大室山", 34.9070, 139.0967), until: "09-19", "16:46", note: "山顶起雾")
        try add(.meal, "魚楽亭", "09-19", "19:00", at: food("魚楽亭", 34.97245, 139.09711), link: "晚餐 吃鱼")

        try add(.sight, "伊豆高原 猫の博物館", "09-20", "13:49", until: "09-20", "14:40", link: "伊豆高原 猫咪博物馆")
        try add(.lodging, "石花海別邸 海うさぎ", "09-20", "15:30", until: "09-21", "08:55", link: "石花海別邸 海うさぎ 1晚")
        try add(.meal, "笑ちゃん 拉面居酒屋", "09-20", "19:00", link: "晚餐 拉面居酒屋")

        try ride("新幹線 こだま823・のぞみ259", "09-21", atami, "13:50", kyoto, "16:03", note: "台风延误，名古屋换乘", link: "新干线 热海→京都")
        try ride("烏丸線", "09-21", kyoto, "16:58", shijo, "17:07", note: "Suica ¥220")
        try add(.lodging, "Airbnb 京都·下京区", "09-21", "17:20", until: "09-24", "09:30", confirmation: "HMDEMO0002", link: "Airbnb 京都·下京区 3晚")
        try add(.meal, "麺屋 猪一", "09-21", "19:00", link: "麺屋 猪一")

        try add(.sight, "清水寺", "09-22", "16:18", at: sight("清水寺", 34.9949, 135.7850), until: "09-22", "16:48")
        try add(.sight, "二年坂・産寧坂", "09-22", "17:12", at: sight("二年坂・産寧坂", 34.9959, 135.7814), until: "09-22", "17:47")
        try add(.meal, "新潟カツ丼タレカツ", "09-22", "18:30", link: "新潟カツ丼タレカツ 京都本店")

        try add(.meal, "北極星 四条河原町店", "09-23", "11:50", at: food("北極星 四条河原町店", 35.00376, 135.76944), link: "北極星 四条河原町店")
        try ride("京阪本線・JR 奈良線", "09-23", kiyomizuGojo, "12:49", inari, "13:05", note: "东福寺换乘 · Suica ¥240")
        try add(.sight, "伏見稲荷大社", "09-23", "13:10", at: sight("伏見稲荷大社", 34.9671, 135.7727), until: "09-23", "15:20", note: "千本鸟居")
        try add(.meal, "伏見稲荷 参道茶屋", "09-23", "15:25", at: food("伏見稲荷 参道茶屋", 34.9677, 135.7716), link: "伏見稲荷 参道茶屋")
        try ride("JR 奈良線・京阪本線", "09-23", inari, "16:39", kiyomizuGojo, "16:45", note: "东福寺换乘 · Suica ¥240")
        try ride("烏丸線", "09-23", shijo, "18:23", karasumaOike, "18:29", note: "Suica ¥220")
        try add(.meal, "麵屋優光", "09-23", "18:30", at: food("麵屋優光", 35.0098, 135.7600), link: "麵屋優光")

        try ride("烏丸線", "09-24", shijo, "09:42", kyoto, "09:52", note: "Suica ¥220")
        try ride("東海道新幹線", "09-24", kyoto, "10:00", nagoya, "10:38", note: "自由席")
        try add(.sight, "ノリタケの森", "09-24", "11:28", at: sight("ノリタケの森", 35.1797, 136.8800), until: "09-24", "13:53")
        try ride("東山線", "09-24", kameshima, "14:02", sakae, "14:17", note: "Suica ¥240")
        try add(.sight, "栄", "09-24", "14:25", at: sight("栄", 35.1718, 136.9084), until: "09-24", "16:20")
        try ride("東山線", "09-24", sakae, "16:48", nagoya, "17:00", note: "Suica ¥210")
        try ride("東海道新幹線", "09-24", nagoya, "18:35", shinOsaka, "19:28", note: "自由席")
        try ride("御堂筋線", "09-24", shinOsaka, "19:43", namba, "20:00", note: "Suica ¥290")
        try add(.lodging, "東横INN 大阪難波", "09-24", "21:30", at: spot("東横INN 大阪難波", 34.6674, 135.4997, "lodging"), until: "09-25", "09:38", note: "2 间")

        try add(.sight, "日本橋 でんでんタウン", "09-25", "10:13", at: sight("日本橋 でんでんタウン", 34.6615, 135.5054), until: "09-25", "10:58")
        try ride("南海空港急行", "09-25", namba, "12:10", kansaiStation, "12:51", note: "Suica ¥970")
        try add(.flight, "回程航班", "09-25", nil, at: kix, to: incheon, until: "09-25", nil, link: "机票 回程", endZone: "Asia/Seoul")
    }
}
