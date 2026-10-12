#if DEBUG
import Foundation

extension PromoPlan {
    static let bangkokStops: [Stop] = [
        Stop(day: 1, time: "09:30", kind: .sight, title: "大皇宫", area: "老城区", place: PromoBangkokSpot.palace),
        Stop(day: 1, time: "12:30", kind: .meal, title: "船面小馆", area: "老城区", place: PromoBangkokSpot.noodles),
        Stop(day: 1, time: "14:30", kind: .sight, title: "郑王庙", area: "吞武里", place: PromoBangkokSpot.watArun),
        Stop(day: 2, time: "09:00", kind: .sight, title: "恰图恰周末市场", area: "恰图恰", place: PromoBangkokSpot.chatuchak),
        Stop(day: 2, time: "10:00", kind: .sight, title: "乍都乍公园", area: "恰图恰", place: PromoBangkokSpot.chatuchakPark),
        Stop(day: 2, time: "14:30", kind: .sight, title: "暹罗商圈", area: "暹罗", place: PromoBangkokSpot.siam),
        Stop(day: 3, time: "09:00", kind: .sight, title: "金山寺", area: "老城区", place: PromoBangkokSpot.goldenMount),
        Stop(day: 3, time: "10:30", kind: .sight, title: "帕空花市", area: "老城区", place: PromoBangkokSpot.flowerMarket),
    ]
}
#endif
