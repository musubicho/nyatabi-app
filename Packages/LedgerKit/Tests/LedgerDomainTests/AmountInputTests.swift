import Foundation
import LedgerDomain
import Testing

@Test func amountInputGroupsTheIntegerPartOnly() {
    #expect(AmountInput.display("") == "")
    #expect(AmountInput.display("960") == "960")
    #expect(AmountInput.display("9600") == "9,600")
    #expect(AmountInput.display("1234567.5") == "1,234,567.5")
    #expect(AmountInput.display("12.") == "12.")
    #expect(AmountInput.display(".5") == ".5")
}

@Test func amountInputStripsGroupingAndStrayCharacters() {
    #expect(AmountInput.raw("9,600") == "9600")
    #expect(AmountInput.raw("1,234,567.50") == "1234567.50")
    #expect(AmountInput.raw("¥ 12a3") == "123")
}

@Test func currencySymbolFollowsTheLocaleAndHidesWhenItIsJustTheCode() {
    let zh = Locale(identifier: "zh-Hans")
    #expect(AmountInput.symbol(for: "CNY", locale: zh) == "¥")
    #expect(AmountInput.symbol(for: "JPY", locale: zh) == "JP¥")
    #expect(AmountInput.symbol(for: "JPY", locale: Locale(identifier: "ja")) == "¥")
    #expect(AmountInput.symbol(for: "XTS", locale: zh) == nil)
}

@Test func currencySymbolFallsBackToTheNarrowSymbol() {
    let zh = Locale(identifier: "zh-Hans")
    #expect(AmountInput.symbol(for: "THB", locale: zh) == "฿")
    #expect(AmountInput.symbol(for: "MYR", locale: zh) == "RM")
    #expect(AmountInput.symbol(for: "PHP", locale: zh) == "₱")
    #expect(AmountInput.symbol(for: "CHF", locale: zh) == nil)
}
