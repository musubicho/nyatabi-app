import LedgerDomain
import Testing

@Test func presetsResolveIdsAndMerchantSynonyms() {
    #expect(CategoryPresets.preset(for: "food")?.symbol == "fork.knife")
    #expect(CategoryPresets.preset(for: " lodging ")?.id == "lodging")
    #expect(CategoryPresets.preset(for: "住宿")?.id == "lodging")
    #expect(CategoryPresets.preset(for: "奶茶")?.id == "drinks")
    #expect(CategoryPresets.preset(for: "居酒屋")?.id == "food")
    #expect(CategoryPresets.preset(for: "出租车")?.id == "taxi")
    #expect(CategoryPresets.preset(for: "uber")?.id == "taxi")
    #expect(CategoryPresets.preset(for: "药妆")?.id == "convenience")
    #expect(CategoryPresets.preset(for: "买药")?.id == "medical")
    #expect(CategoryPresets.preset(for: "eSIM")?.id == "telecom")
    #expect(CategoryPresets.preset(for: "酒店")?.id == "lodging")
    #expect(CategoryPresets.preset(for: "Uber Eats")?.id == "takeout")
    #expect(CategoryPresets.preset(for: "租车")?.id == "driving")
    #expect(CategoryPresets.preset(for: "超市")?.id == "groceries")
    #expect(CategoryPresets.preset(for: "电费")?.id == "utilities")
    #expect(CategoryPresets.preset(for: "ホテル")?.id == "lodging")
    #expect(CategoryPresets.preset(for: "冲浪体验课")?.id == "activities")
    #expect(CategoryPresets.preset(for: "和服租赁")?.id == "activities")
    #expect(CategoryPresets.preset(for: "サーフィン")?.id == "activities")
    #expect(CategoryPresets.preset(for: "snorkeling tour")?.id == "activities")
    #expect(CategoryPresets.preset(for: "ウイスキー")?.id != "activities")
    #expect(CategoryPresets.preset(for: "Surface Pro")?.id != "activities")
    #expect(CategoryPresets.preset(for: "摩天轮")?.id == "tickets")
    #expect(CategoryPresets.preset(for: "観覧車")?.id == "tickets")
    #expect(CategoryPresets.preset(for: "午饭")?.id == "food")
    #expect(CategoryPresets.preset(for: "牛丼")?.id == "food")
    #expect(CategoryPresets.preset(for: "焼肉ライク")?.id == "food")
    #expect(CategoryPresets.preset(for: "KFC")?.id == "food")
    #expect(CategoryPresets.preset(for: "北京饭店")?.id != "food")
    #expect(CategoryPresets.preset(for: "名古屋") == nil)
    #expect(CategoryPresets.preset(for: "モスバーガー")?.id != "alcohol")
    #expect(CategoryPresets.preset(for: "ジャパンレールパス")?.id != "desserts")
    #expect(CategoryPresets.preset(for: "バスタオル") == nil)
    #expect(CategoryPresets.preset(for: "服务费") == nil)
    #expect(CategoryPresets.preset(for: "") == nil)
    #expect(CategoryPresets.preset(for: nil) == nil)
}

@Test func presetIdsNamesAndSymbolsAreUnique() {
    #expect(CategoryPresets.all.count == 25)
    #expect(Set(CategoryPresets.all.map(\.id)).count == 25)
    #expect(Set(CategoryPresets.all.map(\.name)).count == 25)
    #expect(Set(CategoryPresets.all.map(\.symbol)).count == 25)
}

@Test func displayNamesLocalizeIdsAndPassOtherTextThrough() {
    #expect(CategoryPresets.displayName(for: "lodging") == "Lodging")
    #expect(CategoryPresets.displayName(for: "visa_insurance") == "Visa & Insurance")
    #expect(CategoryPresets.displayName(for: "activities") == "Activities")
    #expect(CategoryPresets.displayName(for: "猫粮") == "猫粮")
    #expect(CategoryPresets.displayName(for: nil) == nil)
}
