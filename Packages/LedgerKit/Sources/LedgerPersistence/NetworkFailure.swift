import Foundation

public struct NetworkFailure: LocalizedError, Equatable, Sendable {
    public let code: Int
    public init(code: Int) { self.code = code }

    public var errorDescription: String? {
        switch URLError.Code(rawValue: code) {
        case .notConnectedToInternet, .dataNotAllowed:
            String(localized: "No internet connection. Check your connection and try again.", bundle: .module)
        case .timedOut:
            String(localized: "The connection timed out. Please try again.", bundle: .module)
        case .networkConnectionLost:
            String(localized: "The connection was interrupted. Please try again.", bundle: .module)
        case .cancelled:
            String(localized: "Cancelled", bundle: .module)
        default:
            String(localized: "Couldn't connect to the service. Please try again later.", bundle: .module)
        }
    }

    public static func message(_ error: Error) -> String {
        if let url = error as? URLError { return NetworkFailure(code: url.code.rawValue).localizedDescription }
        if let localized = error as? LocalizedError, let description = localized.errorDescription { return description }
        return String(localized: "Couldn't complete this action. Please try again. If it keeps happening, export diagnostics from Settings.", bundle: .module)
    }
}
