import Foundation

public enum NewLedgerForm {
    public static func missing(name: String, isTrip: Bool, hasStart: Bool, hasEnd: Bool, needsMyName: Bool, myName: String) -> [String] {
        var missing: [String] = []
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { missing.append("名称") }
        if isTrip, !hasStart { missing.append("出发日期") }
        if isTrip, !hasEnd { missing.append("回来日期") }
        if needsMyName, myName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { missing.append("你的名字") }
        return missing
    }

    public static func summary(_ missing: [String]) -> String? {
        guard !missing.isEmpty else { return nil }
        var labels: [String] = []
        for item in missing {
            let label = item.hasSuffix("日期") ? "日期" : item
            if !labels.contains(label) { labels.append(label) }
        }
        return "还差：" + labels.joined(separator: "、")
    }

    public static func span(startsOn: String, endsOn: String) -> String? {
        guard let nights = LocalClock.days(from: startsOn, to: endsOn), nights >= 0 else { return nil }
        return nights == 0 ? "1 天" : "\(nights + 1) 天 \(nights) 晚"
    }
}
