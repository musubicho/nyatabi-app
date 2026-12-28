import LedgerDomain
import Testing

@Test func guessTakesTheStrongestSignal() {
    #expect(CategoryGuess.pick(history: "drinks", plan: "food", keyword: "food", model: "food") == CategoryGuess.Pick("drinks", .history))
    #expect(CategoryGuess.pick(history: nil, plan: "activities", keyword: "food", model: "food") == CategoryGuess.Pick("activities", .plan))
    #expect(CategoryGuess.pick(history: nil, plan: nil, keyword: "transit", model: "food") == CategoryGuess.Pick("transit", .keyword))
    #expect(CategoryGuess.pick(history: nil, plan: nil, keyword: nil, model: "food") == CategoryGuess.Pick("food", .model))
    #expect(CategoryGuess.pick(history: nil, plan: nil, keyword: nil, model: nil) == nil)
}

@Test func guessSkipsUnknownIdsAndAModelThatFoundNothing() {
    #expect(CategoryGuess.pick(history: "猫粮", plan: nil, keyword: nil, model: "food") == CategoryGuess.Pick("food", .model))
    #expect(CategoryGuess.pick(history: nil, plan: nil, keyword: nil, model: "other") == nil)
    #expect(CategoryGuess.pick(history: "other", plan: nil, keyword: nil, model: nil) == CategoryGuess.Pick("other", .history))
}

@Test func planKindsMapToCategories() {
    #expect(CategoryGuess.category(for: .meal) == "food")
    #expect(CategoryGuess.category(for: .lodging) == "lodging")
    #expect(CategoryGuess.category(for: .train) == "transit")
    #expect(CategoryGuess.category(for: .other) == nil)
}
