import Foundation

enum JoinLink {
    static let host = "api.nyatabi.app"

    static func url(token: String) -> URL {
        guard let base = URL(string: "https://\(host)/join/") else { preconditionFailure("invalid invite host \(host)") }
        return base.appending(path: token)
    }

    static func token(from url: URL) -> String? {
        if url.scheme == "nyatabi", url.host == "join" {
            return URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "token" }?.value
        }
        guard url.host == host, url.pathComponents.count == 3, url.pathComponents[1] == "join" else { return nil }
        return url.pathComponents[2]
    }
}
