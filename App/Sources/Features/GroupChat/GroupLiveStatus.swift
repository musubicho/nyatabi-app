import Foundation
import LedgerPersistence
import LedgerSync

struct GroupLiveStatus: Equatable {
    static let staleAfter: TimeInterval = 120

    var ended: Bool
    var endedAt: Date
    var remaining: TimeInterval
    var progress: Double
    var updatedAgo: TimeInterval?

    init(live: GroupLive, fixAt: Date?, now: Date) {
        endedAt = min(live.stoppedAt ?? live.expiresAt, live.expiresAt)
        ended = now >= endedAt
        remaining = ended ? 0 : live.expiresAt.timeIntervalSince(now)
        progress = min(1, max(0, remaining / max(1, live.expiresAt.timeIntervalSince(live.startedAt))))
        updatedAgo = fixAt.map { max(0, now.timeIntervalSince($0)) }
    }

    static func displayFix(current: CompanionFix?, remembered: CompanionFix?, live: GroupLive, now: Date) -> CompanionFix? {
        let status = GroupLiveStatus(live: live, fixAt: nil, now: now)
        guard status.ended else { return current ?? remembered }
        if let current, current.at <= status.endedAt.addingTimeInterval(60) { return current }
        return remembered
    }

    var subtitle: String {
        if ended {
            let format: Date.FormatStyle = Calendar.current.isDateInToday(endedAt) ? .dateTime.hour().minute() : .dateTime.month().day().hour().minute()
            return String(localized: "Ended at \(endedAt.formatted(format))")
        }
        guard let updatedAgo else { return String(localized: "Waiting for location") }
        return updatedAgo < Self.staleAfter
            ? String(localized: "Updated just now")
            : String(localized: "Updated \(Self.duration(minutes: Int(updatedAgo / 60), units: 1)) ago")
    }

    var remainingText: String? {
        ended ? nil : Self.duration(minutes: Int((remaining / 60).rounded(.up)), units: 2)
    }

    var remainingLabel: String? {
        remainingText.map { String(localized: "\($0) remaining") }
    }

    private static func duration(minutes: Int, units: Int) -> String {
        Duration.seconds(max(1, minutes) * 60).formatted(.units(allowed: [.hours, .minutes], width: .narrow, maximumUnitCount: units))
    }
}

enum GroupLocationText {
    static func accuracy(_ meters: Double) -> String {
        let distance = Measurement(value: max(1, meters.rounded()), unit: UnitLength.meters)
            .formatted(.measurement(width: .abbreviated, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(0))))
        return String(localized: "Accurate to \(distance)")
    }
}
