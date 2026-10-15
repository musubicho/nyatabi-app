import LedgerDomain
import LedgerPersistence
import UIKit

extension GroupChatViewController {
    var liveBannerInset: CGFloat {
        liveBanner.isHidden ? 0 : Spacing.xs + GroupLiveBanner.height + Spacing.s
    }

    func configureLiveBanner() {
        liveBanner.isHidden = true
        liveBanner.translatesAutoresizingMaskIntoConstraints = false
        liveBanner.onOpen = { [weak self] in
            guard let self, let state = liveBanner.state else { return }
            openLiveMap(focus: state.devices)
        }
        liveBanner.onStop = { [weak self] in
            guard let self else { return }
            liveBanner.isStopping = true
            stopLiveSharing { [weak self] in self?.liveBanner.isStopping = false }
        }
        view.addSubview(liveBanner)
        NSLayoutConstraint.activate([
            liveBanner.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: Spacing.xs),
            liveBanner.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: Spacing.m),
            liveBanner.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -Spacing.m),
        ])
    }

    func observeLiveLocations() {
        liveObserving?.cancel()
        let values = AppServices.groupStore.liveLocations(ledgerId: ledger.id)
        liveObserving = Task { [weak self] in
            do {
                for try await rows in values {
                    self?.liveRows = rows
                    self?.updateLiveBanner()
                }
            } catch {}
        }
    }

    func updateLiveBanner() {
        liveRefresh?.cancel()
        guard let me else { return }
        let now = Date()
        let state = GroupLiveBannerState(messages: liveRows, people: people, me: me, now: now)
        if let state { liveBanner.configure(state, online: AppServices.group.isConnected) }
        let shown = state != nil
        if liveBanner.isHidden == shown {
            liveBanner.isHidden = !shown
            liveBanner.alpha = shown ? 0 : 1
            UIView.animate(withDuration: 0.2) { self.liveBanner.alpha = 1 }
            view.setNeedsLayout()
            view.layoutIfNeeded()
        }
        guard let state, liveTicking else { return }
        let wait = max(1, state.nextUpdate.timeIntervalSince(now))
        liveRefresh = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled else { return }
            self?.updateLiveBanner()
        }
    }
}
