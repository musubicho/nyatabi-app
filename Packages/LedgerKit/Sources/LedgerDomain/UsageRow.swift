import Foundation

public struct UsageRow: Hashable, Sendable, Codable {
    public var runId: String?
    public var kind: String
    public var input: Int
    public var cacheRead: Int
    public var cacheWrite: Int
    public var output: Int
    public var requestInput: Int
    public var requestCacheRead: Int
    public var requestCacheWrite: Int
    public var searches: Int
    public var cold: Bool
    public var costMicros: Int?
    public var ttftMs: Int?
    public var durationMs: Int?
    public var createdAt: Date
    public var prompt: String?
    public var response: String?

    public init(runId: String?, kind: String, input: Int, cacheRead: Int, cacheWrite: Int, output: Int,
                requestInput: Int, requestCacheRead: Int, requestCacheWrite: Int, searches: Int, cold: Bool,
                costMicros: Int?, ttftMs: Int?, durationMs: Int?, createdAt: Date, prompt: String? = nil, response: String? = nil) {
        self.runId = runId
        self.kind = kind
        self.input = input
        self.cacheRead = cacheRead
        self.cacheWrite = cacheWrite
        self.output = output
        self.requestInput = requestInput
        self.requestCacheRead = requestCacheRead
        self.requestCacheWrite = requestCacheWrite
        self.searches = searches
        self.cold = cold
        self.costMicros = costMicros
        self.ttftMs = ttftMs
        self.durationMs = durationMs
        self.createdAt = createdAt
        self.prompt = prompt
        self.response = response
    }

    public var requestTokens: Int { requestInput + requestCacheRead + requestCacheWrite }
    public var hitRate: Double? { UsageMath.ratio(requestCacheRead, requestTokens) }
    public var startedAt: Date { createdAt.addingTimeInterval(-Double(durationMs ?? 0) / 1000) }
    public var outputSpeed: Double? { UsageMath.speed([self]) }
    public var isModelRequest: Bool { kind != "jev" && kind != "memory" }
}

public struct UsageReply: Hashable, Sendable {
    public let rows: [UsageRow]

    public init(rows: [UsageRow]) { self.rows = rows }

    public var runId: String? { rows.first?.runId }
    public var requests: [UsageRow] { rows.filter(\.isModelRequest) }
    public var startedAt: Date { requests.map(\.startedAt).min() ?? .distantPast }
    public var endedAt: Date { requests.map(\.createdAt).max() ?? .distantPast }
    public var elapsed: TimeInterval? { requests.contains { $0.durationMs != nil } ? endedAt.timeIntervalSince(startedAt) : nil }
    public var ttftMs: Int? { requests.first?.ttftMs }
    public var cold: Bool { requests.first?.cold ?? false }
    public var output: Int { requests.reduce(0) { $0 + $1.output } }
    public var requestTokens: Int { requests.reduce(0) { $0 + $1.requestTokens } }
    public var costMicros: Int? { UsageMath.cost(rows) }
    public var hitRate: Double? { UsageMath.hitRate(requests) }
    public var outputSpeed: Double? { UsageMath.speed(requests) }

    public static func group(_ rows: [UsageRow]) -> [UsageReply] {
        var order: [String] = []
        var groups: [String: [UsageRow]] = [:]
        for (index, row) in rows.enumerated() {
            let key = row.runId ?? "row-\(index)"
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(row)
        }
        return order.compactMap { key in groups[key].map { UsageReply(rows: $0) } }
    }
}

public struct UsageStats: Sendable, Equatable {
    public let costMicros: Int?
    public let hitRate: Double?
    public let steadyHitRate: Double?
    public let coldCount: Int
    public let speedP50: Double?
    public let speedP90: Double?
    public let ttftP50: Double?
    public let ttftP90: Double?

    public init(rows: [UsageRow]) {
        let replies = UsageReply.group(rows)
        costMicros = UsageMath.cost(rows)
        let requests = rows.filter(\.isModelRequest)
        hitRate = UsageMath.hitRate(requests)
        steadyHitRate = UsageMath.hitRate(requests.filter { !$0.cold })
        coldCount = replies.filter(\.cold).count
        let speeds = replies.compactMap(\.outputSpeed)
        let ttfts = replies.compactMap { $0.ttftMs.map(Double.init) }
        speedP50 = UsageMath.percentile(speeds, 0.5)
        speedP90 = UsageMath.percentile(speeds, 0.9)
        ttftP50 = UsageMath.percentile(ttfts, 0.5)
        ttftP90 = UsageMath.percentile(ttfts, 0.9)
    }
}

public enum UsageMath {
    static func ratio(_ part: Int, _ whole: Int) -> Double? {
        whole > 0 ? Double(part) / Double(whole) : nil
    }

    static func hitRate(_ rows: [UsageRow]) -> Double? {
        ratio(rows.reduce(0) { $0 + $1.requestCacheRead }, rows.reduce(0) { $0 + $1.requestTokens })
    }

    static func cost(_ rows: [UsageRow]) -> Int? {
        let known = rows.compactMap(\.costMicros)
        return known.isEmpty ? nil : known.reduce(0, +)
    }

    static func speed(_ rows: [UsageRow]) -> Double? {
        var tokens = 0
        var seconds = 0.0
        for row in rows {
            guard let ttft = row.ttftMs, let duration = row.durationMs, duration > ttft else { continue }
            tokens += row.output
            seconds += Double(duration - ttft) / 1000
        }
        return seconds > 0 ? Double(tokens) / seconds : nil
    }

    public static func percentile(_ values: [Double], _ p: Double) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let position = p * Double(sorted.count - 1)
        let lower = Int(position.rounded(.down))
        let upper = Int(position.rounded(.up))
        return sorted[lower] + (sorted[upper] - sorted[lower]) * (position - Double(lower))
    }
}
