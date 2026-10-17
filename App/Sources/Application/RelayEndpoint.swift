import Foundation

enum RelayEndpoint {
    static let production = endpoint("https://\(JoinLink.apiHost)")
    // Port 9 (discard) never answers, so a test host without a relay argument fails fast instead of syncing against production.
    static let unreachable = endpoint("http://127.0.0.1:9")

    static func resolve(override: String?, local: String?, underTests: Bool) -> URL {
        for raw in [override, local] {
            if let raw, let url = URL(string: raw), url.host != nil { return url }
        }
        return underTests ? unreachable : production
    }

    static func changed(from previous: String?, to current: URL) -> Bool {
        guard let previous else { return false }
        return normalized(previous) != normalized(current.absoluteString)
    }

    private static func normalized(_ raw: String) -> String {
        raw.hasSuffix("/") ? String(raw.dropLast()) : raw
    }

    private static func endpoint(_ raw: String) -> URL {
        guard let url = URL(string: raw) else { preconditionFailure("invalid relay URL \(raw)") }
        return url
    }
}
