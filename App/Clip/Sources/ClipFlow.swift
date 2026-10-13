import GRDB
import LedgerDomain
import LedgerPersistence
import LedgerSync
import UIKit

@MainActor
final class ClipFlow {
    private let navigation: UINavigationController
    private var joining: Task<Void, Never>?

    init(navigation: UINavigationController) {
        self.navigation = navigation
    }

    func start(url: URL?) {
        joining?.cancel()
        if let url, let token = JourneyShareLink.token(from: url) {
            navigation.setViewControllers([JourneyShareViewController(token: token, baseURL: ClipServices.relayBaseURL)], animated: false)
            return
        }
        ClipServices.startSync()
        if let url, let token = JoinLink.token(from: url) {
            if let ledger = ClipServices.ledgerId(forInvite: token).flatMap(Self.ledger) { return route(ledger) }
            return join(token)
        }
        if let ledger = ClipServices.lastLedgerId.flatMap(Self.ledger) { return route(ledger) }
        navigation.setViewControllers([ClipMessageViewController(state: .noInvite)], animated: false)
    }

    private func join(_ token: String) {
        let screen = ClipMessageViewController(state: .joining)
        navigation.setViewControllers([screen], animated: false)
        joining?.cancel()
        joining = Task { [weak self] in
            do {
                let ledgerId = try await ClipServices.sync.join(token: token)
                ClipServices.remember(invite: token, ledgerId: ledgerId)
                guard !Task.isCancelled else { return }
                guard let ledger = Self.ledger(ledgerId) else { throw RelayError.gone }
                self?.route(ledger)
            } catch {
                guard !Task.isCancelled else { return }
                screen.state = .failed(ClipServices.message(for: error)) { self?.join(token) }
            }
        }
    }

    private func route(_ ledger: Ledger) {
        ClipServices.lastLedgerId = ledger.id
        guard (try? ClipServices.store.hasClaimed(ledgerId: ledger.id)) == true else {
            navigation.setViewControllers([ClipClaimViewController(ledger: ledger) { [weak self] in self?.route(ledger) }], animated: true)
            return
        }
        navigation.setViewControllers([ClipHomeViewController(ledger: ledger)], animated: true)
    }

    private static func ledger(_ id: EntityID) -> Ledger? {
        try? ClipServices.store.writer.read { try Ledger.filter(Column("id") == id.description && Column("deletedAt") == nil).fetchOne($0) }
    }
}
