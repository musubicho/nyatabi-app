import Foundation
import FoundationModels
import LedgerDomain

// Reads one typed line ("鳗鱼饭 3800 我和小明") into an expense with Apple's on-device model. The model reads the name, amount,
// currency and category; who paid and who shares come from QuickEntryText's rules over the member names, since the model invents people.
enum QuickEntryModel {
    @Generable
    struct Reading {
        @Guide(description: "What the money was for, short, in the user's words, without the amount, people or currency")
        var merchant: String
        @Guide(description: "The total paid; multiply a unit price by a count, such as 2000×3")
        var amount: Double
        @Guide(description: "ISO code of a currency the line names, or none", .anyOf(QuickEntryModel.currencies + ["none"]))
        var currency: String
        @Guide(description: "The category id", .anyOf(CategoryModel.ids))
        var category: String
    }

    struct Entry: Sendable, Equatable {
        var merchant: String
        var amount: Decimal
        // nil: the ledger's currency.
        var currency: String?
        // The model's category; callers rank it after history and keywords (CategoryGuess).
        var category: String
        var people: QuickEntryText.People
        var milliseconds: Double
    }

    // A currency counts only when the line shows one of these for it; otherwise the model guessed.
    static let markers: [String: [String]] = [
        "JPY": ["jpy", "円", "yen", "日元", "¥"], "CNY": ["cny", "rmb", "元", "块", "人民币"], "USD": ["usd", "$", "dollar", "美元", "美金"], // verbatim: matching terms, not UI copy
        "EUR": ["eur", "€", "euro", "欧元"], "KRW": ["krw", "₩", "원", "won", "韩元"], "TWD": ["twd", "ntd", "台币"], "HKD": ["hkd", "港币"], // verbatim: matching terms, not UI copy
        "THB": ["thb", "฿", "baht", "泰铢"], "SGD": ["sgd", "新币"], "GBP": ["gbp", "£", "pound", "英镑"], "AUD": ["aud", "澳元"], // verbatim: matching terms, not UI copy
    ]
    static let currencies = markers.keys.sorted()

    // Sent to the model, so English (AGENTS.md › i18n).
    static let instructions = """
        You read one line the user typed to record an expense in a travel and everyday spending app, in Chinese, Japanese or English. \
        Fill in what the money was for (merchant), the total paid (amount), a currency only when the line names one, and the category of \
        what the money was spent on. Ignore who paid and who shares it. Use only numbers in the line.

        \(CategoryModel.categories)
        """

    static var isReady: Bool {
        #if DEBUG
        if stubbed { return true }
        #endif
        return CategoryModel.isReady
    }

    static func prewarm() {
        LanguageModelSession(model: .default, instructions: instructions).prewarm()
    }

    static func read(_ text: String, members: [String], me: String, model: SystemLanguageModel = .default) async throws -> Entry? {
        let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard QuickEntryText.looksLikeExpense(line) else { return nil }
        #if DEBUG
        if stubbed { return stub(line, members: members, me: me) }
        #endif
        let session = LanguageModelSession(model: model, instructions: instructions)
        let clock = ContinuousClock()
        let start = clock.now
        let reading = try await session.respond(to: line, generating: Reading.self, options: GenerationOptions(samplingMode: .greedy)).content
        let elapsed = start.duration(to: clock.now)
        let read = Decimal(string: String(reading.amount), locale: Locale(identifier: "en_US_POSIX")) ?? 0
        guard let amount = QuickEntryText.amount(read, in: line), amount > 0 else { return nil }
        let lower = line.lowercased()
        let currency = markers[reading.currency].flatMap { words in words.contains(where: lower.contains) ? reading.currency : nil }
        let merchant = reading.merchant.trimmingCharacters(in: .whitespacesAndNewlines)
        return Entry(merchant: merchant.isEmpty ? line : merchant, amount: amount, currency: currency, category: reading.category,
                     people: QuickEntryText.people(in: line, members: members, me: me),
                     milliseconds: Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15)
    }

    #if DEBUG
    // -debug-quick-entry-stub YES: Simulators have no on-device model, so UI checks read the line with rules alone.
    static var stubbed: Bool { UserDefaults.standard.bool(forKey: "debug-quick-entry-stub") }

    private static func stub(_ line: String, members: [String], me: String) -> Entry? {
        guard let amount = QuickEntryText.numbers(in: line).max() else { return nil }
        let merchant = line.split(separator: " ").first { word in !word.contains(where: \.isNumber) && !members.contains { word.contains($0) } }
        return Entry(merchant: merchant.map(String.init) ?? line, amount: amount, currency: nil,
                     category: CategoryPresets.preset(for: merchant.map(String.init) ?? line)?.id ?? "other",
                     people: QuickEntryText.people(in: line, members: members, me: me), milliseconds: 0)
    }
    #endif
}
