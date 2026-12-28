import Foundation
import LedgerAgent
import LedgerDomain
import LedgerPersistence

struct LiveShareResolver: ShareResolving {
    func place(from url: URL, ledger: Ledger) async throws -> Candidate {
        switch ShareInbox.mapProvider(url) {
        case .apple:
            guard let first = try await AppleMapsLink.resolve(url).first else { throw AppleMapsLink.Failure.unavailable }
            return first
        case .google:
            return try await GoogleMapsLink.resolve(url, ledgerId: ledger.id)
        case nil:
            throw AppleMapsLink.Failure.unsupported
        }
    }

    func page(at url: URL) async -> SharePage? {
        await SharePage.fetch(url)
    }

    // On this iPhone first (Apple's on-device model, nothing sent); the relay's router when the model is missing or fails.
    func intent(of page: SharePage, url: URL, note: String, ledger: Ledger) async -> SharedSource.Hint? {
        if ShareIntentModel.isReady {
            let dates = ledger.isTrip ? ledger.startsOn.flatMap { start in ledger.endsOn.map { "\(start) – \($0)" } } : nil
            let prompt = ShareIntentModel.prompt(url: url.absoluteString, title: page.title, type: page.type, text: page.text, note: note,
                                                 target: .init(isTrip: ledger.isTrip, name: ledger.name, dates: dates))
            if let intent = try? await ShareIntentModel.classify(prompt), let hint = SharedSource.Hint(rawValue: intent) { return hint }
        }
        guard AISource.isCloud, let token = AISource.sessionToken else { return nil }
        var target: [String: Any] = ["kind": ledger.isTrip ? "trip" : "ledger", "name": ledger.name]
        if ledger.isTrip, let start = ledger.startsOn, let end = ledger.endsOn { target["dates"] = "\(start) – \(end)" }
        let body: [String: Any] = ["url": url.absoluteString, "title": page.title, "type": page.type, "text": String(page.text.prefix(1500)),
                                   "note": note, "target": target]
        guard let data = try? JSONSerialization.data(withJSONObject: body),
              let intent = try? await AppServices.relay.routeShare(sessionToken: token, page: data) else { return nil }
        return SharedSource.Hint(rawValue: intent)
    }

    func geocode(_ name: String, near ledger: Ledger) async -> Candidate? {
        await PlaceSearch.search(hint: PlaceHint(name: name), ledgerId: ledger.id, occurredAt: Date()).first
    }
}
