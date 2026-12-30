import Foundation

public enum AgentFailure {
    public static let serverPrefix = "server:"

    public static func server(_ code: String) -> String { serverPrefix + code }

    // The stored failure was the server refusing for AI consent: the chat asks for consent and retries instead of showing it.
    public static func needsConsent(_ error: String?) -> Bool {
        ["aiConsentRequired", "aiConsentChanged"].contains(error ?? "")
            || [ServerErrorCode.aiConsentRequired.rawValue, ServerErrorCode.aiConsentChanged.rawValue].contains(serverCode(in: error))
    }

    // "server:<CODE>", or a relay refusal as the harness stores it on the failed message: "<status> {"error":{"code":…}}".
    public static func serverCode(in error: String?) -> String? {
        guard let error else { return nil }
        if error.hasPrefix(serverPrefix) { return String(error.dropFirst(serverPrefix.count)) }
        guard let start = error.firstIndex(of: "{"),
              let object = try? JSONSerialization.jsonObject(with: Data(error[start...].utf8)) as? [String: Any] else { return nil }
        return (object["error"] as? [String: Any])?["code"] as? String
    }

    public static func text(_ error: String?) -> String {
        let code = (error ?? "").lowercased()
        if code == "interrupted" { return String(localized: "The reply was interrupted", bundle: .module) }
        if code == "aborted" || code.contains("cancel") { return String(localized: "Stopped", bundle: .module) }
        return known(error) ?? String(localized: "Couldn't finish. Please try again.", bundle: .module)
    }

    static func known(_ error: String?) -> String? {
        // A server refusal reads from the catalog, with its code shown for diagnosis.
        if let code = serverCode(in: error) {
            return ServerErrorCode.message(for: code) + "\n" + ServerErrorCode.codeLine(code)
        }
        if let error, let range = error.range(of: "transportError:"),
           let code = Int(error[range.upperBound...].prefix(while: { $0 == "-" || $0.isNumber })) {
            return NetworkFailure(code: code).localizedDescription
        }
        switch error {
        case "aiConsentRequired": return String(localized: "Allow AI data sharing in Settings → Privacy before using AI. You can still record expenses manually.", bundle: .module)
        case "aiConsentChanged": return String(localized: "The AI service changed. Review its data sharing details and try again.", bundle: .module)
        case "executionExpired": return String(localized: "It waited too long to continue.", bundle: .module)
        case "busy": return AgentStoreError.busy(.conversationRunning).errorDescription
        // backgroundStoppedLocal: written by older builds when Cloud Sync was off.
        case "backgroundStopped", "backgroundStoppedLocal":
            return String(localized: "The reply stopped when Nyatabi went to the background. Keep the app open and tap Retry.", bundle: .module)
        case "chatBusy": return String(localized: "This chat is replying on another device. Try again when it finishes.", bundle: .module)
        case "localDataUnavailable": return String(localized: "Couldn't read the data on this device. Please reopen the app and try again.", bundle: .module)
        case "ledgerReadOnly": return SyncWriteError.ledgerReadOnly.errorDescription
        // LobeHub codes: no longer produced, but chats from versions that ran AI through LobeHub still hold them.
        case "lobehubAuth": return String(localized: "Your LobeHub sign-in expired. Please sign in again.", bundle: .module)
        case "lobehubQuota": return String(localized: "Your LobeHub quota is used up", bundle: .module)
        case "lobehubModel": return String(localized: "This LobeHub model isn't available", bundle: .module)
        case "lobehubRateLimit": return String(localized: "Too many LobeHub requests. Try again shortly.", bundle: .module)
        case "lobehubUnavailable", "lobehubFailed": return String(localized: "LobeHub is unavailable. Please try again later.", bundle: .module)
        case "quotaExceeded": return String(localized: "Not enough AI points", bundle: .module)
        case "quotaExceededPro": return String(localized: "This month's AI points are used up", bundle: .module)
        case "ledgerUnavailable": return String(localized: "The target ledger was deleted or marked done", bundle: .module)
        case "storageQuotaExceeded": return String(localized: "The temporary photo relay is full. Your photo is saved on this device. Please try again later.", bundle: .module)
        default: break
        }
        let code = (error ?? "").lowercased()
        if ["servernoresponse", "connection error", "could not connect"].contains(where: code.contains) { return String(localized: "Can't reach the server. Try again later.", bundle: .module) }
        if code.contains("timed out") || code.contains("-1001") { return NetworkFailure(code: -1001).localizedDescription }
        if code.contains("offline") || code.contains("-1009") { return NetworkFailure(code: -1009).localizedDescription }
        if code.contains("network") || code.contains("internet") { return NetworkFailure(code: -1005).localizedDescription }
        if ["unauthorized", "401", "expired"].contains(where: code.contains) { return String(localized: "Sign-in expired. Please sign in again.", bundle: .module) }
        if code.contains("quota") { return String(localized: "The AI quota is used up", bundle: .module) }
        if ["relay", "forbidden", "disabled", "unavailable", "server", "503", "502", "500"].contains(where: code.contains) { return String(localized: "AI is temporarily unavailable", bundle: .module) }
        return nil
    }
}
