import Foundation
import LedgerPersistence

extension RelayError {
    public var errorDescription: String? {
        switch self {
        case .network(let code): NetworkFailure(code: code).errorDescription
        case .offline: NetworkFailure(code: URLError.notConnectedToInternet.rawValue).errorDescription
        case .unauthorized, .notSignedIn, .recoveryPending, .missingCredential: String(localized: "Sign-in expired. Please sign in again.", bundle: .module)
        case .identityLost: String(localized: "This device's sync identity is no longer valid. Please sign in again.", bundle: .module)
        case .upgradeRequired: String(localized: "Update Nyatabi to keep using online features.", bundle: .module)
        case .forbidden(let code): ServerErrorCode.message(for: code)
        case .membershipRemoved: String(localized: "You're no longer a member of this ledger.", bundle: .module)
        case .cloudSyncOff: String(localized: "Turn on Cloud Sync in Settings to continue.", bundle: .module)
        case .gone: String(localized: "This item is no longer available. Refresh and try again.", bundle: .module)
        case .tooLarge: String(localized: "This upload is too large. Please choose a smaller file.", bundle: .module)
        case .rejected(_, let code) where ServerErrorCode(rawValue: code) != nil: ServerErrorCode.message(for: code)
        case .server(_, let code) where ServerErrorCode(rawValue: code) != nil: ServerErrorCode.message(for: code)
        case .rejected(429, _): String(localized: "Too many requests. Please wait a moment and try again.", bundle: .module)
        case .rejected(409, _): String(localized: "This item changed. Refresh and try again.", bundle: .module)
        case .rejected: String(localized: "Couldn't complete this request. Please refresh and try again.", bundle: .module)
        case .server, .stalled, .barrierRefused, .missingEnvelope, .invalidResponse: String(localized: "The service is temporarily unavailable. Please try again later.", bundle: .module)
        case .sandbox: String(localized: "Not available with sample data.", bundle: .module)
        }
    }
}
