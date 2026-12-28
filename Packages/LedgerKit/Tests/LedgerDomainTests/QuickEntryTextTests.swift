import Foundation
import LedgerDomain
import Testing

private let members = ["innei", "小明", "小林", "Alice"]
private typealias Person = QuickEntryText.Person

private func read(_ text: String) -> QuickEntryText.People {
    QuickEntryText.people(in: text, members: members, me: "innei")
}

@Test func nobodyNamedMeansIPaidForEveryone() {
    #expect(read("鳗鱼饭 3800") == .init(payer: .me, consumers: nil))
    #expect(read("coffee 4.5 USD") == .init(payer: .me, consumers: nil))
}

@Test func aNamedPayerIsNotASharer() {
    #expect(read("打车 2400 小林付的") == .init(payer: .member("小林"), consumers: nil))
    #expect(read("酒店 2晚 32000 小明先垫的") == .init(payer: .member("小明"), consumers: nil))
    #expect(read("Alice 买的牛排 9800") == .init(payer: .member("Alice"), consumers: nil))
    #expect(read("Uber 2640 yen, Alice paid") == .init(payer: .member("Alice"), consumers: nil))
    #expect(read("taxi 3100 paid by alice") == .init(payer: .member("Alice"), consumers: nil))
    #expect(read("居酒屋 15000 小明が払った") == .init(payer: .member("小明"), consumers: nil))
}

@Test func sharersIncludeMeOnlyWhenILeadOrJoin() {
    #expect(read("午饭 3800 我和小明") == .init(payer: .me, consumers: [.me, .member("小明")]))
    #expect(read("水族馆 2400 小明和小林") == .init(payer: .me, consumers: [.member("小明"), .member("小林")]))
    #expect(read("ランチ 1200 小林と") == .init(payer: .me, consumers: [.me, .member("小林")]))
    #expect(read("dinner 15000 split with Alice and 小明") == .init(payer: .me, consumers: [.me, .member("Alice"), .member("小明")]))
    #expect(read("kimono 4400 me and Alice") == .init(payer: .me, consumers: [.me, .member("Alice")]))
}

@Test func everyoneAndOnlyMe() {
    #expect(read("居酒屋 18000 大家分") == .init(payer: .me, consumers: nil))
    #expect(read("星巴克 650 我自己") == .init(payer: .me, consumers: [.me]))
    #expect(read("咖啡 32 元 我自己的") == .init(payer: .me, consumers: [.me]))
}

@Test func payerAndSharersTogether() {
    #expect(read("电影票 1900 我和小明 小明付的") == .init(payer: .member("小明"), consumers: [.me, .member("小明")]))
    #expect(read("浮潜 9000 小明付的 我和小明") == .init(payer: .member("小明"), consumers: [.me, .member("小明")]))
}

@Test func myOwnNameIsMe() {
    #expect(read("午饭 1200 innei付的") == .init(payer: .me, consumers: nil))
    #expect(read("午饭 1200 innei和小明") == .init(payer: .me, consumers: [.me, .member("小明")]))
}

@Test func onlyLinesWithAnAmountAndNoQuestionLookLikeExpenses() {
    #expect(QuickEntryText.looksLikeExpense("鳗鱼饭 3800 我和小明"))
    #expect(QuickEntryText.looksLikeExpense("coffee 4.5 USD"))
    #expect(QuickEntryText.looksLikeExpense("门票 2000×3"))
    #expect(!QuickEntryText.looksLikeExpense("明天几点去海遊館？"))
    #expect(!QuickEntryText.looksLikeExpense("鳗鱼饭多少钱"))
    #expect(!QuickEntryText.looksLikeExpense("how much was dinner 3 days ago?"))
    #expect(!QuickEntryText.looksLikeExpense("ランチはいくら"))
    #expect(!QuickEntryText.looksLikeExpense("鳗鱼饭"))
    #expect(!QuickEntryText.looksLikeExpense("3800"))
    #expect(!QuickEntryText.looksLikeExpense("把昨天的午饭改成 3800"))
    #expect(!QuickEntryText.looksLikeExpense(String(repeating: "很长的一句话 ", count: 12) + "3800"))
}

@Test func anAmountMustComeFromTheText() {
    #expect(QuickEntryText.backs(3800, in: "鳗鱼饭 3800"))
    #expect(QuickEntryText.backs(3400, in: "タクシー代 3,400円"))
    #expect(QuickEntryText.backs(4.5, in: "coffee 4.5 USD"))
    #expect(QuickEntryText.backs(6000, in: "门票 2000×3"))
    #expect(QuickEntryText.backs(3000, in: "ferry 2 tickets 1500 each"))
    #expect(!QuickEntryText.backs(3800, in: "鳗鱼饭 380"))
    #expect(!QuickEntryText.backs(5400, in: "面膜 540"))
    #expect(!QuickEntryText.backs(135_000, in: "民宿 3晚 45000"))
    #expect(QuickEntryText.backs(1600, in: "地铁一日券 800x2"))
    #expect(QuickEntryText.backs(3600, in: "门票 每人1200 共3人"))
    #expect(QuickEntryText.amount(135_000, in: "民宿 3晚 45000") == 45000)
    #expect(QuickEntryText.amount(6000, in: "门票 2000×3") == 6000)
    #expect(QuickEntryText.amount(10, in: "午饭") == nil)
    #expect(!QuickEntryText.backs(2600, in: "现金 1000 找零 460"))
}
