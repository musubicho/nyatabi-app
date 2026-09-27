import LedgerDomain
import Testing

@Test func presetsResolveExactNamesSynonymsAndUnknown() {
    #expect(CategoryPresets.preset(for: "餐饮")?.symbol == "fork.knife")
    #expect(CategoryPresets.preset(for: " 住宿 ")?.name == "住宿")
    #expect(CategoryPresets.preset(for: "奶茶")?.name == "饮品")
    #expect(CategoryPresets.preset(for: "居酒屋")?.name == "餐饮")
    #expect(CategoryPresets.preset(for: "出租车")?.name == "打车")
    #expect(CategoryPresets.preset(for: "uber")?.name == "打车")
    #expect(CategoryPresets.preset(for: "药妆")?.name == "便利店")
    #expect(CategoryPresets.preset(for: "买药")?.name == "医疗")
    #expect(CategoryPresets.preset(for: "eSIM")?.name == "通讯")
    #expect(CategoryPresets.preset(for: "名古屋") == nil)
    #expect(CategoryPresets.preset(for: "") == nil)
    #expect(CategoryPresets.preset(for: nil) == nil)
}

@Test func presetNamesAndSymbolsAreUnique() {
    #expect(CategoryPresets.all.count == 14)
    #expect(Set(CategoryPresets.all.map(\.name)).count == 14)
    #expect(Set(CategoryPresets.all.map(\.symbol)).count == 14)
}
