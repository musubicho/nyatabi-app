import Foundation

enum KanjiNumber {
    static func string(_ number: Int) -> String {
        let digits = ["〇", "一", "二", "三", "四", "五", "六", "七", "八", "九"]
        switch number {
        case 0..<10: return digits[number]
        case 10: return "十"
        case 11..<20: return "十" + digits[number % 10]
        case 20..<100: return digits[number / 10] + "十" + (number % 10 == 0 ? "" : digits[number % 10])
        default: return "\(number)"
        }
    }

    static func day(_ day: String, withMonth: Bool) -> String {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return day }
        return (withMonth ? "\(string(parts[1]))月" : "") + "\(string(parts[2]))日"
    }
}

enum TripDayText {
    static var usesKanji: Bool {
        let language = Bundle.main.preferredLocalizations.first.map { Locale.Language(identifier: $0).languageCode } ?? nil
        return language == .chinese || language == .japanese
    }

    static func number(_ value: Int) -> String {
        usesKanji ? KanjiNumber.string(value) : "\(value)"
    }

    static func day(_ index: Int) -> String {
        String(localized: "Day \(number(index))")
    }

    static func length(_ count: Int) -> String {
        String(localized: "\(number(count))-day trip")
    }
}
