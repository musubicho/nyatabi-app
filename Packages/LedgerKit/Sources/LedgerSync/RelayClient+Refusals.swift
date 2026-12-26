import AppDiagnostics
import Foundation
import LedgerPersistence

extension RelayClient {
    // The request-level interceptor: sees every refusal that carries a server code, from HTTP and from the agent socket, before
    // the caller does. App-wide reactions (the AI consent sheet, …) hang here; screens only handle what concerns them.
    public func onRefusal(_ handler: @escaping @Sendable (ServerRefusal) -> Void) {
        refused.withLock { $0 = handler }
    }

    // For refusals that arrive outside `load`, such as an agent socket frame.
    public func report(_ refusal: ServerRefusal) {
        refused.withLock { $0 }?(refusal)
    }

    // Every non-2xx answer passes here: diagnostics and the interceptor see its code before the caller gets the typed error.
    func refusal(_ http: HTTPURLResponse, _ data: Data, request: URLRequest, token: String?) async -> Error {
        let refusal = try? JSONDecoder().decode(RelayErrorEnvelope.self, from: data).error
        let code = refusal?.code
        if let code {
            await NetworkDiagnostics.shared.record(.init("relay.refused", request: request), phase: "refused", response: http,
                                                   error: RelayError.rejected(http.statusCode, code))
            report(ServerRefusal(status: http.statusCode, code: code))
        }
        // Business 429s (LOCATE_THROTTLED, LOCATE_LIMIT_REACHED) concern one feature; only a real rate limit, or a proxy's bare 429, pauses sync.
        if http.statusCode == 429, ["RATE_LIMITED", nil].contains(code) {
            rateLimited.withLock { $0 }?(.seconds(http.value(forHTTPHeaderField: "Retry-After").flatMap(Int.init) ?? 10))
        }
        if http.statusCode == 426 {
            return requireUpgrade(minimumVersion: refusal?.details?.minimumVersion ?? http.value(forHTTPHeaderField: "X-Nyatabi-Min-Version"))
        }
        // A lapsed account session, not this device's own token, asks the user to sign in again.
        if http.statusCode == 401 || ["SESSION_STALE", "DEVICE_UNBOUND"].contains(code), let token, token != defaults.string(forKey: Self.tokenKey) {
            sessionRejected.withLock { $0 }?(token)
        }
        return Self.error(status: http.statusCode, code: code)
    }

    private static func error(status: Int, code: String?) -> RelayError {
        switch status {
        case 401: .unauthorized
        case 403:
            switch code {
            case "MEMBERSHIP_REMOVED": .membershipRemoved
            case "CLOUD_SYNC_OFF": .cloudSyncOff
            default: .forbidden(code ?? ServerErrorCode.forbidden.rawValue)
            }
        case 410: .gone
        case 413: code == "STORAGE_FULL" ? .rejected(413, "STORAGE_FULL") : .tooLarge
        case 400..<500: .rejected(status, code ?? "")
        default: .server(status, code ?? "")
        }
    }
}
