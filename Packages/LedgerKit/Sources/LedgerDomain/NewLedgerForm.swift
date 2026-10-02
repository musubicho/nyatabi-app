import Foundation

public enum NewLedgerForm {
    public enum Field: Hashable, Sendable {
        case name, start, end, myName
    }

    public static func missing(name: String, isTrip: Bool, hasStart: Bool, hasEnd: Bool, needsMyName: Bool, myName: String) -> [Field] {
        var missing: [Field] = []
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { missing.append(.name) }
        if isTrip, !hasStart { missing.append(.start) }
        if isTrip, !hasEnd { missing.append(.end) }
        if needsMyName, myName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { missing.append(.myName) }
        return missing
    }

    public static func summary(_ missing: [Field]) -> String? {
        guard !missing.isEmpty else { return nil }
        var labels: [String] = []
        for field in missing {
            let label = switch field {
            case .name: String(localized: "Name", bundle: .module)
            case .start, .end: String(localized: "Dates", bundle: .module)
            case .myName: String(localized: "Your name", bundle: .module)
            }
            if !labels.contains(label) { labels.append(label) }
        }
        return String(localized: "Still needed: \(labels.formatted(.list(type: .and)))", bundle: .module)
    }

    public static func span(startsOn: String, endsOn: String) -> String? {
        guard let nights = LocalClock.days(from: startsOn, to: endsOn), nights >= 0 else { return nil }
        let days = String(localized: "\(nights + 1) days", bundle: .module)
        return nights == 0 ? days : "\(days) \(String(localized: "\(nights) nights", bundle: .module))"
    }
}
