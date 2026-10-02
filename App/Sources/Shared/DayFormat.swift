import Foundation
import LedgerDomain

enum DayFormat {
    static func date(_ day: String) -> Date? {
        LocalClock.day(day).flatMap { Calendar(identifier: .gregorian).date(from: $0) }
    }

    static func monthDay(_ day: String) -> String? {
        date(day)?.formatted(.dateTime.month().day())
    }

    static func range(_ start: String?, _ end: String?) -> String? {
        switch (start.flatMap(date), end.flatMap(date)) {
        case let (from?, to?) where from == to: from.formatted(.dateTime.month().day())
        case let (from?, to?): (min(from, to)..<max(from, to)).formatted(.interval.month().day())
        case let (from?, nil): String(localized: "From \(from.formatted(.dateTime.month().day()))")
        case let (nil, to?): String(localized: "Until \(to.formatted(.dateTime.month().day()))")
        default: nil
        }
    }
}
