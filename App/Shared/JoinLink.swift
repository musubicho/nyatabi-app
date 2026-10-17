import Foundation

enum JoinLink {
    // Invite and share links are minted with this host.
    static let host = "nyatabi.app"
    // The relay origin, and where every invite or share link minted before the move to `host` still lives. Only reachable in Release; Debug uses a local relay URL.
    static let apiHost = "api.nyatabi.app"
    #if DEV
    static let scheme = "nyatabi-dev"
    #else
    static let scheme = "nyatabi"
    #endif

    // The one place that decides which hosts a link may carry. Both link parsers call it.
    static func isLinkHost(_ host: String?) -> Bool {
        host == JoinLink.host || host == apiHost
    }

    static func url(token: String) -> URL {
        #if DEV
        var components = URLComponents()
        components.scheme = scheme
        components.host = "join"
        components.queryItems = [URLQueryItem(name: "token", value: token)]
        guard let url = components.url else { preconditionFailure("invalid invite token \(token)") }
        return url
        #else
        guard let base = URL(string: "https://\(host)/join/") else { preconditionFailure("invalid invite host \(host)") }
        return base.appending(path: token)
        #endif
    }

    static func token(from url: URL) -> String? {
        if url.scheme == scheme, url.host == "join" {
            return URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "token" }?.value
        }
        guard isLinkHost(url.host), url.pathComponents.count == 3, url.pathComponents[1] == "join" else { return nil }
        return url.pathComponents[2]
    }
}
