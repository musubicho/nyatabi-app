import Foundation
import LedgerPersistence

extension SharePage {
    static let byteLimit = 512 * 1024

    static func fetch(_ url: URL) async -> SharePage? {
        guard isPublicWeb(url) else { return nil }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 5
        configuration.timeoutIntervalForResource = 5
        let session = URLSession(configuration: configuration, delegate: PublicRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url)
        request.setValue("text/html,application/xhtml+xml", forHTTPHeaderField: "Accept")
        guard let (bytes, response) = try? await session.bytes(for: request), let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              http.mimeType.map({ $0.contains("html") }) != false else { return nil }
        var data = Data()
        do {
            for try await byte in bytes {
                data.append(byte)
                if data.count >= byteLimit { break }
            }
        } catch {
            guard !data.isEmpty else { return nil }
        }
        let page = extract(html: decode(data, charset: http.textEncodingName))
        return page.title.isEmpty && page.text.isEmpty ? nil : page
    }

    static func isPublicWeb(_ url: URL) -> Bool {
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? ""), let host = url.host()?.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]")),
              !host.isEmpty, host != "localhost", !host.hasSuffix(".localhost"), !host.hasSuffix(".local"), !host.hasSuffix(".internal") else { return false }
        if host.contains(":") {
            return !(host == "::" || host == "::1" || host.hasPrefix("fe80") || host.hasPrefix("fc") || host.hasPrefix("fd") || host.hasPrefix("::ffff:"))
        }
        let octets = host.split(separator: ".").map { Int($0) }
        guard octets.count == 4, octets.allSatisfy({ $0 != nil }) else { return true }
        let ip = octets.compactMap { $0 }
        switch (ip[0], ip[1]) {
        case (0, _), (10, _), (127, _), (169, 254), (192, 168): return false
        case (172, 16...31), (100, 64...127): return false
        default: return true
        }
    }

    static func decode(_ data: Data, charset: String?) -> String {
        let head = String(decoding: data.prefix(2048), as: UTF8.self)
        let declared = charset ?? head.firstMatch(of: /(?i)charset\s*=\s*["']?([A-Za-z0-9_\-]{1,40})/).map { String($0.output.1) }
        if let declared {
            let encoding = CFStringConvertIANACharSetNameToEncoding(declared as CFString)
            if encoding != kCFStringEncodingInvalidId,
               let text = String(data: data, encoding: String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(encoding))) {
                return text
            }
        }
        return String(decoding: data, as: UTF8.self)
    }

    static func extract(html: String) -> SharePage {
        var metas: [String: String] = [:]
        var titleTag: String?
        var jsonLD: [String] = []
        var visible: [Substring] = []
        var index = html.startIndex
        scan: while index < html.endIndex {
            guard let open = html[index...].firstIndex(of: "<") else {
                visible.append(html[index...])
                break
            }
            visible.append(html[index..<open])
            guard let close = html[open...].firstIndex(of: ">") else { break }
            let tag = html[html.index(after: open)..<close]
            let name = tag.prefix { $0.isLetter || $0.isNumber || $0 == "!" }.lowercased()
            index = html.index(after: close)
            switch name {
            case "meta":
                guard tag.count <= 2048 else { continue }
                let attributes = attributes(of: tag)
                if let key = attributes["property"] ?? attributes["name"], let content = attributes["content"], metas[key.lowercased()] == nil {
                    metas[key.lowercased()] = decodeEntities(content).trimmingCharacters(in: .whitespacesAndNewlines)
                }
            case "title", "script", "style", "noscript", "svg", "template":
                guard let end = html.range(of: "</\(name)", options: .caseInsensitive, range: index..<html.endIndex) else { break scan }
                let inner = html[index..<end.lowerBound]
                if name == "title", titleTag == nil { titleTag = decodeEntities(String(inner)) }
                if name == "script", tag.range(of: "ld+json", options: .caseInsensitive) != nil {
                    jsonLD.append(String(inner.prefix(4000)).trimmingCharacters(in: .whitespacesAndNewlines))
                }
                index = html[end.upperBound...].firstIndex(of: ">").map { html.index(after: $0) } ?? html.endIndex
            case "body":
                visible.removeAll()
            default:
                visible.append(" ")
            }
        }
        let ldType = jsonLD.lazy.compactMap { $0.firstMatch(of: /"@type"\s*:\s*"([^"]{1,80})"/).map { String($0.output.1) } }.first
        let title = [metas["og:title"], metas["twitter:title"], titleTag].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty } ?? ""
        let description = metas["og:description"] ?? metas["description"]
        let body = decodeEntities(visible.joined()).replacing(/\s+/, with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        let text = [description, jsonLD.joined(separator: "\n"), body].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n")
        return SharePage(title: title, type: ldType ?? metas["og:type"] ?? "", text: String(text.prefix(SharedSource.excerptLimit)))
    }

    private static func attributes(of tag: Substring) -> [String: String] {
        var attributes: [String: String] = [:]
        for match in tag.matches(of: /([\w:-]{1,64})\s*=\s*(?:"([^"]*)"|'([^']*)')/) {
            attributes[String(match.output.1).lowercased()] = String(match.output.2 ?? match.output.3 ?? "")
        }
        return attributes
    }

    private static let entities = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ", "middot": "·", "ndash": "–", "mdash": "—", "yen": "¥"]

    private static func decodeEntities(_ text: String) -> String {
        text.replacing(/&(#x[0-9a-fA-F]{1,6}|#[0-9]{1,7}|[a-zA-Z]{1,32});/) { match in
            let name = String(match.output.1)
            if name.hasPrefix("#x"), let value = UInt32(name.dropFirst(2), radix: 16), let scalar = Unicode.Scalar(value) { return String(Character(scalar)) }
            if name.hasPrefix("#"), let value = UInt32(name.dropFirst()), let scalar = Unicode.Scalar(value) { return String(Character(scalar)) }
            return entities[name.lowercased()] ?? String(match.output.0)
        }
    }
}

private final class PublicRedirects: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        guard let next = request.url, SharePage.isPublicWeb(next),
              !(response.url?.scheme == "https" && next.scheme == "http") else { return completionHandler(nil) }
        completionHandler(request)
    }
}
