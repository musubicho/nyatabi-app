import UIKit

extension GroupChatViewController {
    func configureStatus() {
        jumpButton.configuration?.image = UIImage(systemName: "arrow.down", withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .bold, scale: .medium))
        jumpButton.configuration?.contentInsets = .zero
        jumpButton.accessibilityLabel = String(localized: "Jump to Latest")
        jumpButton.accessibilityIdentifier = "group-jump-latest"
        jumpButton.addAction(UIAction { [weak self] _ in
            self?.scrollToBottom(animated: true)
        }, for: .primaryActionTriggered)
        jumpButton.translatesAutoresizingMaskIntoConstraints = false
        jumpButton.alpha = 0
        jumpButton.isHidden = true

        jumpBadge.font = UIFontMetrics(forTextStyle: .caption1).scaledFont(for: .monospacedDigitSystemFont(ofSize: 11, weight: .semibold))
        jumpBadge.textColor = .onAccent
        jumpBadge.backgroundColor = .accent
        jumpBadge.textAlignment = .center
        jumpBadge.layer.cornerRadius = 9
        jumpBadge.layer.cornerCurve = .continuous
        jumpBadge.clipsToBounds = true
        jumpBadge.isHidden = true
        jumpBadge.translatesAutoresizingMaskIntoConstraints = false
        jumpButton.addSubview(jumpBadge)

        earlierSpinner.hidesWhenStopped = true
        earlierSpinner.translatesAutoresizingMaskIntoConstraints = false
        view.insertSubview(earlierSpinner, aboveSubview: collectionView)
        view.addSubview(jumpButton)

        NSLayoutConstraint.activate([
            jumpButton.widthAnchor.constraint(equalTo: composer.sendVisual.widthAnchor),
            jumpButton.heightAnchor.constraint(equalTo: composer.sendVisual.heightAnchor),
            jumpButton.centerXAnchor.constraint(equalTo: composer.sendVisual.centerXAnchor),
            jumpButton.bottomAnchor.constraint(equalTo: composer.topAnchor, constant: -Spacing.xs),
            jumpBadge.heightAnchor.constraint(equalToConstant: 18),
            jumpBadge.widthAnchor.constraint(greaterThanOrEqualToConstant: 18),
            jumpBadge.topAnchor.constraint(equalTo: jumpButton.topAnchor, constant: -8),
            jumpBadge.trailingAnchor.constraint(equalTo: jumpButton.trailingAnchor, constant: 6),
            earlierSpinner.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            earlierSpinner.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: Spacing.s),
        ])
        updateStatus()
    }

    func updateStatus() {
        offlineGrace?.cancel()
        if AppServices.relay.compatibility.requiresUpgrade {
            navigationItem.attributedSubtitle = nil
            navigationItem.subtitle = String(localized: "Update Nyatabi to resume sharing")
            return
        }
        if isOnline {
            return showSubtitle(offline: false)
        }
        // The socket reconnects on its own in a second or two after launch or a network change; only a lasting drop is news.
        offlineGrace = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            self?.showSubtitle(offline: !(self?.isOnline ?? true))
        }
    }

    private func showSubtitle(offline: Bool) {
        guard offline else {
            navigationItem.attributedSubtitle = nil
            let count = people.participants.count
            navigationItem.subtitle = count > 1 ? String(localized: "\(count) people") : nil
            return
        }
        var dot = AttributedString("● ")
        dot.foregroundColor = UIColor.systemOrange
        navigationItem.attributedSubtitle = dot + AttributedString(String(localized: "Offline · reconnecting"))
    }

    func updateJumpButton() {
        guard collectionView != nil else { return }
        let inset = collectionView.adjustedContentInset
        let bottom = collectionView.contentSize.height - collectionView.bounds.height + inset.bottom
        let away = bottom - collectionView.contentOffset.y > collectionView.bounds.height
        if isNearBottom { unseen = 0 }
        jumpBadge.text = unseen > 99 ? "99+" : "\(unseen)"
        jumpBadge.isHidden = unseen == 0
        jumpButton.accessibilityValue = unseen > 0 ? String(localized: "\(unseen) new") : nil
        guard away == jumpButton.isHidden else { return }
        if away { jumpButton.isHidden = false }
        UIView.animate(withDuration: 0.2) {
            self.jumpButton.alpha = away ? 1 : 0
        } completion: { _ in
            if !away, self.jumpButton.alpha == 0 { self.jumpButton.isHidden = true }
        }
    }
}

extension GroupChatViewController {
    var isOnline: Bool { stage?.online ?? AppServices.group.isConnected }

    func applyStageCompose() {
        guard let compose = stage?.compose else { return }
        stage?.compose = nil
        switch compose {
        case let .text(text):
            composer.text = text
            composer.focusInput(true)
            updateMentions(text)
        case let .reply(id):
            startReply(to: id)
        case let .edit(id):
            guard let message = timeline?.messages.first(where: { $0.id == id }) else { return }
            startEditing(message)
        }
    }
}
