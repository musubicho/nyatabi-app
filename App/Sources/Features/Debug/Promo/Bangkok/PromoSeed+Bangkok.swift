#if DEBUG
import Foundation
import LedgerDomain

extension PromoSeed {
    static let bangkokBills: [Bill] = [
        Bill(merchant: "绿篮超市", category: "groceries", amount: 14_260),
        Bill(merchant: "光速宽带", category: "utilities", amount: 6_500, samPaid: true),
        Bill(merchant: "街角咖啡", category: "drinks", amount: 480, shared: false),
        Bill(merchant: "水费", category: "utilities", amount: 4_820),
        Bill(merchant: "海南鸡饭外卖", category: "takeout", amount: 3_840, samPaid: true),
        Bill(merchant: bangkokSyncedBill, category: "groceries", amount: syncedAmount, samPaid: true),
        Bill(merchant: "家居百货", category: "household", amount: 5_420),
        Bill(merchant: "披萨之夜", category: "takeout", amount: 3_260),
        Bill(merchant: "煤气费", category: "utilities", amount: 4_100, samPaid: true),
        Bill(merchant: "巴刹", category: "groceries", amount: 2_740),
        Bill(merchant: "视频会员", category: "subscriptions", amount: 1_598, samPaid: true),
        Bill(merchant: "拉面", category: "food", amount: 4_620),
        Bill(merchant: "绿篮超市", category: "groceries", amount: 15_120, samPaid: true),
        Bill(merchant: "洗衣店", category: "household", amount: 1_200),
        Bill(merchant: "保洁服务", category: "household", amount: 12_000, samPaid: true),
        Bill(merchant: "早午餐", category: "food", amount: 5_860),
        Bill(merchant: "自行车保养", category: "other", amount: 4_500, shared: false),
        Bill(merchant: "绿篮超市", category: "groceries", amount: 8_820),
        Bill(merchant: "电影之夜", category: "entertainment", amount: 3_100, samPaid: true),
        Bill(merchant: "日用品批发", category: "household", amount: 19_762, samPaid: true),
    ]

    static let bangkokSyncedBill = "买菜"

    static let bangkokStops: [Stop] = [
        Stop(day: 0, time: "09:20", kind: .flight, title: "Skyline Air · SIN → BKK", place: PromoBangkokSpot.changi, to: PromoBangkokSpot.suvarnabhumi,
             endTime: "10:45", confirmation: "S7QM2D", zone: "Asia/Singapore"),
        Stop(day: 0, time: "11:30", kind: .train, title: "机场快线到帕亚泰", place: PromoBangkokSpot.airportLink, to: PromoBangkokSpot.phayaThai, endTime: "12:00"),
        Stop(day: 0, time: "14:00", kind: .lodging, title: "湄南河畔旅舍", place: PromoBangkokSpot.inn, endTime: "10:00", endDay: 3, confirmation: "CR-2048"),
        Stop(day: 0, time: "17:30", kind: .sight, title: "考山路夜游", place: PromoBangkokSpot.khaoSan),
        Stop(day: 0, time: "19:30", kind: .meal, title: "阿泰炒河粉", place: PromoBangkokSpot.padThai),
        Stop(day: 1, time: "09:30", kind: .sight, title: "大皇宫", place: PromoBangkokSpot.palace),
        Stop(day: 1, time: "11:00", kind: .sight, title: "卧佛寺", place: PromoBangkokSpot.watPho),
        Stop(day: 1, time: "12:30", kind: .meal, title: "船面小馆", place: PromoBangkokSpot.noodles),
        Stop(day: 1, time: "14:30", kind: .sight, title: "郑王庙", place: PromoBangkokSpot.watArun),
        Stop(day: 1, time: "16:30", kind: .meal, title: "芒果糯米饭", place: PromoBangkokSpot.mango),
        Stop(day: 1, time: "19:00", kind: .meal, title: "暹罗冬阴功", place: PromoBangkokSpot.tomYum),
        Stop(day: 2, time: "08:00", kind: .meal, title: "河畔早餐铺", place: PromoBangkokSpot.breakfast),
        Stop(day: 2, time: "09:00", kind: .sight, title: "恰图恰周末市场", place: PromoBangkokSpot.chatuchak),
        Stop(day: 2, time: "10:00", kind: .sight, title: "乍都乍公园", place: PromoBangkokSpot.chatuchakPark),
        Stop(day: 2, time: "12:00", kind: .meal, title: "椰林泰菜", place: PromoBangkokSpot.coconut),
        Stop(day: 2, time: "14:30", kind: .sight, title: "暹罗商圈", place: PromoBangkokSpot.siam),
        Stop(day: 2, time: "16:30", kind: .sight, title: "耀华力路", place: PromoBangkokSpot.yaowarat),
        Stop(day: 2, time: "19:30", kind: .meal, title: "唐人街海鲜大排档", place: PromoBangkokSpot.seafood),
        Stop(day: 3, time: "09:00", kind: .sight, title: "金山寺", place: PromoBangkokSpot.goldenMount),
        Stop(day: 3, time: "10:30", kind: .sight, title: "帕空花市", place: PromoBangkokSpot.flowerMarket),
        Stop(day: 3, time: "14:00", kind: .train, title: "地铁到山燕", place: PromoBangkokSpot.sanamChai, to: PromoBangkokSpot.samYan, endTime: "14:30"),
        Stop(day: 3, time: "15:30", kind: .lodging, title: "暹罗灯笼酒店", place: PromoBangkokSpot.lantern, endTime: "11:00", endDay: 4, confirmation: "SL-3107"),
        Stop(day: 3, time: "19:00", kind: .meal, title: "湄南河夜游晚餐", place: PromoBangkokSpot.iconsiam),
        Stop(day: 4, time: "09:30", kind: .sight, title: "金汤普森之家", place: PromoBangkokSpot.jimThompson),
        Stop(day: 4, time: "12:00", kind: .meal, title: "水门海南鸡饭", place: PromoBangkokSpot.chickenRice),
        Stop(day: 4, time: "18:20", kind: .flight, title: "Skyline Air · BKK → SIN", place: PromoBangkokSpot.suvarnabhumi, to: PromoBangkokSpot.changi,
             endTime: "21:45", confirmation: "S7QR8F", endZone: "Asia/Singapore"),
    ]

    static let bangkokSpends: [Spend] = [
        Spend(day: -30, time: "21:00", merchant: "Skyline Air · SIN → BKK ×3", category: "flights", payer: .me, amount: 15_600_00, plan: "Skyline Air · SIN → BKK"),
        Spend(day: -28, time: "22:10", merchant: "湄南河畔旅舍 · 3 晚", category: "lodging", payer: .alex, amount: 10_500_00, plan: "湄南河畔旅舍"),
        Spend(day: -26, time: "20:40", merchant: "暹罗灯笼酒店 · 1 晚", category: "lodging", payer: .sam, amount: 4_200_00, plan: "暹罗灯笼酒店"),
        Spend(day: 0, time: "11:25", merchant: "机场快线 ×3", category: "transit", payer: .me, amount: 135_00, plan: "机场快线到帕亚泰"),
        Spend(day: 0, time: "12:10", merchant: "车站鸡饭", category: "food", payer: .me, amount: 240_00, place: PromoBangkokSpot.phayaThai),
        Spend(day: 0, time: "19:30", merchant: "阿泰炒河粉", category: "food", payer: .sam, amount: 690_00, plan: "阿泰炒河粉"),
        Spend(day: 0, time: "22:00", merchant: "便利店零食", category: "convenience", payer: .me, amount: 204_00, place: PromoBangkokSpot.store),
        Spend(day: 1, time: "09:00", merchant: "出租车", category: "taxi", payer: .me, amount: 120_00),
        Spend(day: 1, time: "09:30", merchant: "大皇宫 ×3", category: "tickets", payer: .me, amount: 1_500_00, plan: "大皇宫"),
        Spend(day: 1, time: "11:00", merchant: "卧佛寺 ×3", category: "tickets", payer: .alex, amount: 900_00, plan: "卧佛寺"),
        Spend(day: 1, time: "12:30", merchant: "船面小馆", category: "food", payer: .sam, amount: 360_00, plan: "船面小馆"),
        Spend(day: 1, time: "14:30", merchant: "郑王庙 ×3", category: "tickets", payer: .alex, amount: 600_00, plan: "郑王庙"),
        Spend(day: 1, time: "16:30", merchant: "芒果糯米饭", category: "food", payer: .sam, amount: 330_00, plan: "芒果糯米饭"),
        Spend(day: 1, time: "19:00", merchant: "暹罗冬阴功", category: "food", payer: .sam, amount: 2_460_00, plan: "暹罗冬阴功"),
        Spend(day: 2, time: "08:00", merchant: "河畔早餐铺", category: "food", payer: .me, amount: 210_00, plan: "河畔早餐铺"),
        Spend(day: 2, time: "09:30", merchant: "泰式按摩 ×3", category: "entertainment", payer: .alex, amount: 1_050_00, place: PromoBangkokSpot.chatuchak),
        Spend(day: 2, time: "12:00", merchant: "椰林泰菜", category: "food", payer: .me, amount: 780_00, plan: "椰林泰菜"),
        Spend(day: 2, time: "16:30", merchant: "耀华力路小吃", category: "food", payer: .sam, amount: 450_00, plan: "耀华力路"),
        Spend(day: 2, time: "19:30", merchant: "唐人街海鲜大排档", category: "food", payer: .sam, amount: 1_860_00, plan: "唐人街海鲜大排档"),
        Spend(day: 3, time: "09:00", merchant: "金山寺 ×3", category: "tickets", payer: .alex, amount: 300_00, plan: "金山寺"),
        Spend(day: 3, time: "12:30", merchant: "老城猪脚饭", category: "food", payer: .me, amount: 270_00, place: PromoBangkokSpot.trotter),
        Spend(day: 3, time: "14:00", merchant: "地铁 ×3", category: "transit", payer: .me, amount: 126_00, plan: "地铁到山燕"),
        Spend(day: 3, time: "19:00", merchant: "湄南河夜游晚餐 ×3", category: "food", payer: .sam, amount: 4_500_00, plan: "湄南河夜游晚餐"),
        Spend(day: 3, time: "21:30", merchant: "云顶天台酒吧", category: "alcohol", payer: .sam, amount: 1_280_00, consumers: [.me, .alex], place: PromoBangkokSpot.rooftop),
        Spend(day: 4, time: "09:30", merchant: "金汤普森之家 ×3", category: "tickets", payer: .alex, amount: 600_00, plan: "金汤普森之家"),
        Spend(day: 4, time: "12:00", merchant: "水门海南鸡饭", category: "food", payer: .alex, amount: 270_00, plan: "水门海南鸡饭"),
        Spend(day: 4, time: "15:00", merchant: "泰丝纪念品", category: "souvenirs", payer: .sam, amount: 1_350_00, consumers: [.sam], place: PromoBangkokSpot.souvenirs),
        Spend(day: 4, time: "16:00", merchant: "机场快线 ×3", category: "transit", payer: .me, amount: 135_00, place: PromoBangkokSpot.phayaThai),
    ]
}

enum PromoBangkokSpot {
    private static func place(_ key: String, _ name: String, _ latitude: Double, _ longitude: Double, _ category: String) -> Candidate {
        PromoSpot.place("bkk-\(key)", name, latitude, longitude, category)
    }

    static let changi = place("changi", "樟宜机场 1 号航站楼", 1.3644, 103.9915, "transit")
    static let suvarnabhumi = place("suvarnabhumi", "素万那普机场", 13.6900, 100.7501, "transit")
    static let airportLink = place("airport-link", "素万那普机场快线站", 13.6981, 100.7520, "transit")
    static let phayaThai = place("phaya-thai", "帕亚泰站", 13.7566, 100.5346, "transit")
    static let inn = place("riverside-inn", "湄南河畔旅舍", 13.7448, 100.4935, "lodging")
    static let khaoSan = place("khao-san", "考山路", 13.7590, 100.4972, "tickets")
    static let padThai = place("a-thai", "阿泰炒河粉", 13.7585, 100.4960, "food")
    static let store = place("corner-store", "王宫路便利店", 13.7458, 100.4950, "convenience")
    static let palace = place("grand-palace", "大皇宫", 13.7500, 100.4913, "tickets")
    static let watPho = place("wat-pho", "卧佛寺", 13.7465, 100.4927, "tickets")
    static let noodles = place("boat-noodles", "船面小馆", 13.7525, 100.4950, "food")
    static let watArun = place("wat-arun", "郑王庙", 13.7437, 100.4888, "tickets")
    static let pier = place("tha-tien", "塔田码头", 13.7462, 100.4908, "transit")
    static let mango = place("mango-house", "芒果甜品店", 13.7480, 100.4945, "food")
    static let tomYum = place("siam-tom-yum", "暹罗冬阴功", 13.7560, 100.4985, "food")
    static let breakfast = place("river-breakfast", "河畔早餐铺", 13.7452, 100.4942, "food")
    static let chatuchak = place("chatuchak", "恰图恰周末市场", 13.7999, 100.5502, "shopping")
    static let chatuchakPark = place("chatuchak-park", "乍都乍公园", 13.8042, 100.5530, "tickets")
    static let coconut = place("coconut-grove", "椰林泰菜", 13.7985, 100.5480, "food")
    static let siam = place("siam", "暹罗商圈", 13.7462, 100.5347, "shopping")
    static let yaowarat = place("yaowarat", "耀华力路", 13.7398, 100.5094, "food")
    static let seafood = place("yaowarat-seafood", "唐人街海鲜大排档", 13.7402, 100.5110, "food")
    static let goldenMount = place("golden-mount", "金山寺", 13.7538, 100.5066, "tickets")
    static let flowerMarket = place("flower-market", "帕空花市", 13.7425, 100.4965, "shopping")
    static let trotter = place("trotter-rice", "老城猪脚饭", 13.7445, 100.4990, "food")
    static let sanamChai = place("sanam-chai", "沙南猜站", 13.7442, 100.4940, "transit")
    static let samYan = place("sam-yan", "山燕站", 13.7323, 100.5293, "transit")
    static let lantern = place("siam-lantern", "暹罗灯笼酒店", 13.7440, 100.5300, "lodging")
    static let iconsiam = place("iconsiam", "ICONSIAM", 13.7267, 100.5106, "shopping")
    static let rooftop = place("rooftop", "云顶天台酒吧", 13.7240, 100.5150, "food")
    static let jimThompson = place("jim-thompson", "金汤普森之家", 13.7493, 100.5283, "tickets")
    static let chickenRice = place("pratunam-chicken", "水门海南鸡饭", 13.7510, 100.5405, "food")
    static let souvenirs = place("siam-gifts", "暹罗手信店", 13.7458, 100.5330, "shopping")
}
#endif
