import Foundation
import LedgerSync

struct CompanionFixHistory {
    static let capacity = 64
    static let spacing: TimeInterval = 60

    private(set) var fixes: [CompanionFix] = []

    mutating func record(_ fix: CompanionFix) {
        if let last = fixes.last, fix.at < last.at { return }
        if fixes.count >= 2, fix.at.timeIntervalSince(fixes[fixes.count - 2].at) < Self.spacing {
            fixes[fixes.count - 1] = fix
        } else {
            fixes.append(fix)
        }
        if fixes.count > Self.capacity { fixes.removeFirst(fixes.count - Self.capacity) }
    }

    func last(atOrBefore date: Date) -> CompanionFix? {
        fixes.last { $0.at <= date }
    }
}
