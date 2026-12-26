import Foundation
import LedgerDomain
import LedgerPersistence
import LedgerSync
import UIKit

// Turns a feedback card into the report POST /feedback takes: the assistant's description, the cards it named, the environment
// and the newest diagnostics. Nothing from the conversation's text or photos goes in.
enum FeedbackReportBuilder {
    static let diagnosticsWindow: TimeInterval = 2 * 60 * 60
    static let diagnosticsLimit = 65_536
    // Per card, in UTF-16 units as the server counts them.
    static let payloadLimit = 20_000
    // UTF-8 bytes for all card payloads together, so five large cards plus the diagnostics stay under the server's 256 KB body limit.
    static let cardsBudget = 100_000

    struct Draft: Decodable, Equatable {
        var title: String
        var happened: String
        var expected: String
        var actual: String
        var cards: [String]?

        static func decode(_ payload: String?) throws -> Draft {
            try JSONDecoder().decode(Draft.self, from: Data((payload ?? "").utf8))
        }
    }

    static func card(_ message: Message) -> FeedbackReport.Card {
        FeedbackReport.Card(id: message.id.description, kind: message.kind.rawValue, state: message.proposalState?.rawValue,
                            createdAt: message.createdAt.ISO8601Format(), payload: message.payload)
    }

    // found: the cards the store has for the draft's ids in this conversation. They go in the draft's order, at most five,
    // each payload cut to what the server takes.
    static func report(id: EntityID, payload: String?, found: [FeedbackReport.Card], env: [String: String?], diagnostics: String?) throws -> FeedbackReport {
        let draft = try Draft.decode(payload)
        let byId = Dictionary(found.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let picked = (draft.cards ?? []).compactMap { byId[$0] }.prefix(5)
        let share = cardsBudget / max(picked.count, 1)
        let named = picked.map { card in
            var card = card
            card.payload = card.payload.map { cut($0, utf16: payloadLimit, utf8: share) }
            return card
        }
        return FeedbackReport(clientId: id.description, title: draft.title,
                              report: .init(happened: draft.happened, expected: draft.expected, actual: draft.actual),
                              cards: Array(named), env: env, diagnostics: diagnostics.map { trim($0) })
    }

    // What the report says about where it came from. The model is known on the device only for local and LobeHub runs.
    @MainActor static func environment(scope: ChatScope) -> [String: String?] {
        let info = Bundle.main.infoDictionary ?? [:]
        var machine = utsname()
        uname(&machine)
        let hardware = withUnsafeBytes(of: machine.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        let device: String = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] ?? hardware
        let source = AISource.current
        let model: String? = switch source {
        case .local: AgentSettings.load().model
        case .lobehub: LobeHub.storedModel?.id
        case .cloud: nil
        }
        let scene = switch scope {
        case .home: "home"
        case .ledger(let ledger): ledger.isTrip ? "trip" : "ledger"
        }
        let env: [String: String?] = [
            "appVersion": info["CFBundleShortVersionString"] as? String, "build": info["CFBundleVersion"] as? String,
            "os": "iOS \(UIDevice.current.systemVersion)", "device": device,
            "language": Locale.preferredLanguages.first, "region": Locale.current.region?.identifier,
            "aiSource": source.rawValue, "mode": CodeMode.enabled ? "code" : "classic", "scene": scene,
            "archived": scope.ledger?.archivedAt == nil ? nil : "true",
            "model": model,
        ]
        return env
    }

    // The longest prefix within both counts, never splitting a character.
    static func cut(_ text: String, utf16: Int, utf8: Int) -> String {
        guard text.utf16.count > utf16 || text.utf8.count > utf8 else { return text }
        var units = 0, bytes = 0
        var end = text.startIndex
        for character in text {
            let nextUnits = units + character.utf16.count, nextBytes = bytes + character.utf8.count
            guard nextUnits <= utf16, nextBytes <= utf8 else { break }
            units = nextUnits
            bytes = nextBytes
            end = text.index(after: end)
        }
        return String(text[..<end])
    }

    // Keeps the export's header and the newest records that fit, cut at line ends.
    static func trim(_ text: String, limit: Int = diagnosticsLimit) -> String {
        guard text.utf8.count > limit else { return text }
        let marker = "\n…older records left out…\n"
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        let header = lines.prefix { !$0.isEmpty }.joined(separator: "\n")
        var budget = limit - header.utf8.count - marker.utf8.count
        var kept: [Substring] = []
        for line in lines.reversed() {
            let cost = line.utf8.count + 1
            guard cost <= budget else { break }
            budget -= cost
            kept.append(line)
        }
        return header + marker + kept.reversed().joined(separator: "\n")
    }
}
