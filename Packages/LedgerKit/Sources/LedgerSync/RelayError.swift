import Foundation

public enum RelayError: Error, Equatable, Sendable, LocalizedError, CustomNSError {
    case network(Int)
    case offline
    case unauthorized
    case identityLost
    case forbidden
    case membershipRemoved
    case cloudSyncOff
    case gone
    case tooLarge
    case rejected(Int, String)
    case server(Int)
    case sandbox
    case notSignedIn
    case recoveryPending
    case stalled
    case barrierRefused
    case missingEnvelope
    case invalidResponse
    case missingCredential
    case upgradeRequired

    public static var errorDomain: String { "LedgerSync.RelayError" }

    // Codes reach exported diagnostics. Append new cases; never renumber.
    public var errorCode: Int {
        switch self {
        case .network(let code): code
        case .offline: 1
        case .unauthorized: 2
        case .identityLost: 3
        case .forbidden: 4
        case .membershipRemoved: 5
        case .cloudSyncOff: 6
        case .gone: 7
        case .tooLarge: 8
        case .sandbox: 9
        case .notSignedIn: 10
        case .recoveryPending: 11
        case .stalled: 12
        case .barrierRefused: 13
        case .missingEnvelope: 14
        case .invalidResponse: 15
        case .missingCredential: 16
        case .upgradeRequired: 17
        case .rejected(let status, _): 4000 + status
        case .server(let status): 5000 + status
        }
    }
}
