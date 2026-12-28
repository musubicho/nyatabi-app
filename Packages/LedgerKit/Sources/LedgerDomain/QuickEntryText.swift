import Foundation

// One line typed into the chat composer or the merchant field, read without a model: whether it looks like an expense,
// who paid and who shares it by the ledger's member names, and whether an amount a model read is backed by the numbers in it.
public enum QuickEntryText {
    public enum Person: Hashable, Sendable {
        case me
        case member(String)
    }

    public struct People: Equatable, Sendable {
        public var payer: Person
        // nil when the line names nobody: split as the form would by default.
        public var consumers: [Person]?

        public init(payer: Person, consumers: [Person]?) {
            self.payer = payer
            self.consumers = consumers
        }
    }

    static let maxLength = 60
    static let questionWords = ["?", "？", "吗", "多少", "几", "怎么", "什么", "哪", "为什么", "how ", "what", "when", "where", "why", "which", // verbatim: matching terms, not UI copy
                                "いくら", "何", "どこ", "いつ", "ですか"] // verbatim: matching terms, not UI copy
    // Asking the assistant to change what is already there; the line goes to it, not to a new expense.
    static let editWords = ["改", "删", "撤销", "change ", "delete", "edit ", "undo", "変更", "削除", "取り消"] // verbatim: matching terms, not UI copy
    static let payerAfter = ["付的", "付了", "付", "先垫的", "先垫了", "先垫", "垫的", "垫了", "垫付", "买的", "买单", "请客", "请的", "出的", "掏的", // verbatim: matching terms, not UI copy
                             "paid", "が払った", "が払", "がおごった", "のおごり"] // verbatim: matching terms, not UI copy
    static let payerBefore = ["paid by "]
    static let everyoneWords = ["大家", "全员", "所有人", "everyone", "all of us", "みんな", "全員"] // verbatim: matching terms, not UI copy
    static let onlyMeWords = ["我自己", "只有我", "就我", "我一个人", "myself", "just me", "only me", "自分だけ", "自分の", "私だけ"] // verbatim: matching terms, not UI copy
    static let joinWords = ["和", "跟", "与"] // verbatim: matching terms, not UI copy

    public static func looksLikeExpense(_ text: String) -> Bool {
        let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard line.count <= maxLength, !line.contains("\n"), line.contains(where: \.isLetter), !numbers(in: line).isEmpty else { return false }
        let lower = line.lowercased()
        return !(questionWords + editWords).contains { lower.contains($0) }
    }

    public static func numbers(in text: String) -> [Decimal] {
        let pattern = /\d[\d,]*(?:\.\d+)?/
        return text.matches(of: pattern).compactMap { Decimal(string: String($0.output).replacingOccurrences(of: ",", with: ""), locale: Locale(identifier: "en_US_POSIX")) }
    }

    // A model can invent an amount: keep it only when the line shows it, or the line says to multiply (2000×3, 1500 each) and two of
    // its numbers give it. 民宿 3晚 45000 is 45000, not 3 × 45000.
    public static func backs(_ amount: Decimal, in text: String) -> Bool {
        let all = numbers(in: text)
        if all.contains(amount) { return true }
        guard text.contains(/\d\s*[×xX*＊]\s*\d|[×xX*＊]\s*\d|(?i)\beach\b|(?i)\bper\b|每|各|ずつ|@/) else { return false } // verbatim: matching terms, not UI copy
        for (i, a) in all.enumerated() { for (j, b) in all.enumerated() where i != j && a * b == amount { return true } }
        return false
    }

    // The amount to record: the model's when the line backs it, else the largest number in the line (counts and nights are small).
    public static func amount(_ model: Decimal, in text: String) -> Decimal? {
        backs(model, in: text) ? model : numbers(in: text).max()
    }

    public static func people(in text: String, members: [String], me: String) -> People {
        var mentions = mentions(in: text, members: members)
        var payer = Person.me
        if let index = mentions.firstIndex(where: { paid(text, after: $0.range) || paid(text, before: $0.range) }) {
            payer = mentions[index].person == .member(me) ? .me : mentions[index].person
            mentions.remove(at: index)
        }
        let lower = text.lowercased()
        if everyoneWords.contains(where: lower.contains) { return People(payer: payer, consumers: nil) }
        if onlyMeWords.contains(where: lower.contains) { return People(payer: payer, consumers: [.me]) }
        var named: [Person] = []
        var withMe = false
        for (index, mention) in mentions.enumerated() {
            if mention.person == .member(me) { withMe = true; continue }
            if !named.contains(mention.person) { named.append(mention.person) }
            if joined(text, before: mention.range, previous: index > 0 ? mentions[index - 1].range : nil) { withMe = true }
            if trailingWith(text, after: mention.range, next: index + 1 < mentions.count ? mentions[index + 1].range : nil) { withMe = true }
        }
        guard !named.isEmpty else { return People(payer: payer, consumers: nil) }
        if selfWord(in: text, outside: mentions.map(\.range)) { withMe = true }
        return People(payer: payer, consumers: (withMe ? [.me] : []) + named)
    }

    struct Mention {
        var person: Person
        var range: Range<String.Index>
    }

    static func mentions(in text: String, members: [String]) -> [Mention] {
        var found: [Mention] = []
        for name in members.filter({ !$0.isEmpty }).sorted(by: { $0.count > $1.count }) {
            var start = text.startIndex
            while let range = text.range(of: name, options: .caseInsensitive, range: start..<text.endIndex) {
                start = range.upperBound
                if found.contains(where: { $0.range.overlaps(range) }) || !standsAlone(text, range) { continue }
                found.append(Mention(person: .member(name), range: range))
            }
        }
        return found.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }

    // A Latin name inside a longer word (Al in Alice, Ken in Kenji) is not a mention.
    static func standsAlone(_ text: String, _ range: Range<String.Index>) -> Bool {
        let latin = { (c: Character) in c.isASCII && c.isLetter }
        if range.lowerBound > text.startIndex, latin(text[text.index(before: range.lowerBound)]), latin(text[range.lowerBound]) { return false }
        if range.upperBound < text.endIndex, latin(text[range.upperBound]), latin(text[text.index(before: range.upperBound)]) { return false }
        return true
    }

    static func paid(_ text: String, after range: Range<String.Index>) -> Bool {
        let rest = text[range.upperBound...].drop(while: \.isWhitespace).lowercased()
        return payerAfter.contains { rest.hasPrefix($0) }
    }

    static func paid(_ text: String, before range: Range<String.Index>) -> Bool {
        let head = text[..<range.lowerBound].lowercased()
        return payerBefore.contains { head.hasSuffix($0) }
    }

    // 和小明 / 跟小明 with no name right before the 和: the writer is the other side.
    static func joined(_ text: String, before range: Range<String.Index>, previous: Range<String.Index>?) -> Bool {
        let word = skippingSpace(text, back: range.lowerBound)
        guard word > text.startIndex, joinWords.contains(String(text[text.index(before: word)])) else { return false }
        return previous?.upperBound != skippingSpace(text, back: text.index(before: word))
    }

    static func skippingSpace(_ text: String, back index: String.Index) -> String.Index {
        var index = index
        while index > text.startIndex, text[text.index(before: index)].isWhitespace { index = text.index(before: index) }
        return index
    }

    // 小林と at the end of the people (not 小林と小明): with me.
    static func trailingWith(_ text: String, after range: Range<String.Index>, next: Range<String.Index>?) -> Bool {
        let rest = text[range.upperBound...]
        guard rest.first == "と" else { return false } // verbatim: matching terms, not UI copy
        guard let next else { return true }
        return !text[text.index(after: range.upperBound)..<next.lowerBound].allSatisfy(\.isWhitespace)
    }

    static func selfWord(in text: String, outside names: [Range<String.Index>]) -> Bool {
        var stripped = text
        for range in names.reversed() { stripped.replaceSubrange(range, with: " ") }
        let lower = stripped.lowercased()
        if lower.contains("我") || ["私", "自分", "僕", "俺"].contains(where: lower.contains) { return true } // verbatim: matching terms, not UI copy
        return lower.split { !$0.isLetter }.contains { ["me", "i", "with"].contains(String($0)) }
    }
}
