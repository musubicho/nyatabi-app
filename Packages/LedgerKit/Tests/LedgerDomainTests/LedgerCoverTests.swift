import Foundation
import LedgerDomain
import Testing

@Test func coversMatchActivityBeforeDestination() {
    #expect(LedgerCovers.cover(for: "东京五日游") == "fuji")
    #expect(LedgerCovers.cover(for: "北海道滑雪") == "snow")
    #expect(LedgerCovers.cover(for: "冲绳海岛") == "island")
    #expect(LedgerCovers.cover(for: "上海出差") == "city")
    #expect(LedgerCovers.cover(for: "Tokyo Trip") == "fuji")
    #expect(LedgerCovers.cover(for: "周五火锅") == "hotpot")
    #expect(LedgerCovers.cover(for: "五一出游") == "suitcase")
    #expect(LedgerCovers.cover(for: "零碎开销") == LedgerCovers.fallback)
}

@Test func agentCoverWinsOverKeywordsAndInvalidCoverIsDropped() throws {
    #expect(LedgerCovers.cover(type: "hotpot", name: "东京五日游") == "hotpot")
    #expect(LedgerCovers.cover(type: "trip", name: "东京五日游") == "fuji")
    let picked = try LedgerProposal.decode(#"{"name":"周末","currency":"CNY","members":[],"cover":"camping"}"#)
    #expect(picked.cover == "camping")
    let bogus = try LedgerProposal.decode(#"{"name":"周末","currency":"CNY","members":[],"cover":"spaceship"}"#)
    #expect(bogus.cover == nil)
}

@Test func specificThemesWinOverTheirDestination() {
    #expect(LedgerCovers.cover(for: "箱根温泉两日") == "onsen")
    #expect(LedgerCovers.cover(for: "京都赏樱") == "sakura")
    #expect(LedgerCovers.cover(for: "奈良寺庙巡礼") == "torii")
    #expect(LedgerCovers.cover(for: "大阪环球影城") == "themepark")
    #expect(LedgerCovers.cover(for: "日本自驾") == "car")
    #expect(LedgerCovers.cover(for: "新干线关西行") == "train")
    #expect(LedgerCovers.cover(for: "日料聚餐") == "ramen")
    #expect(LedgerCovers.cover(for: "周末咖啡探店") == "cafe")
    #expect(LedgerCovers.cover(for: "上海演唱会") == "concert")
    #expect(LedgerCovers.cover(for: "备婚开销") == "wedding")
    #expect(LedgerCovers.cover(for: "宝宝奶粉") == "baby")
    #expect(LedgerCovers.cover(for: "养猫开销") == "pet")
    #expect(LedgerCovers.cover(for: "考研学费") == "study")
    #expect(LedgerCovers.cover(for: "Peter's carpet") == LedgerCovers.fallback)
}

@Test func coverIdsAreUnique() {
    #expect(Set(LedgerCovers.all).count == LedgerCovers.all.count)
}
