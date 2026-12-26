import LedgerDomain
import LedgerPersistence
import UIKit

extension HomeViewController {
    func configureComposer() {
        bottomBar.axis = .vertical
        bottomBar.translatesAutoresizingMaskIntoConstraints = false
        bottomBar.addArrangedSubview(composer)
        bottomBar.addArrangedSubview(signInBar)
        signInBar.onSignIn = { [weak self] in
            self?.composer.focusInput(false)
            self?.presentSignIn(style: .full)
        }
        signInBar.onTurnOff = { [weak self] in self?.confirmTurningOffAI() }
        recentChats.onOpen = { [weak self] recent in
            self?.composer.focusInput(false)
            guard let chat = try? ChatViewController(scope: recent.scope) else { return }
            self?.navigationController?.pushViewController(chat, animated: true)
        }
        recentChats.onShowAll = { [weak self] in
            self?.composer.focusInput(false)
            self?.navigationController?.pushViewController(ChatsViewController(), animated: true)
        }
        var configuration = UIButton.Configuration.glass()
        configuration.buttonSize = .small
        configuration.imagePadding = 6
        // Puts the 20 pt icon on the same vertical line as the sign-in notice's sparkle below it.
        configuration.contentInsets.leading = 11
        targetButton.configuration = configuration
        targetButton.showsMenuAsPrimaryAction = true
        view.addSubview(bottomBar)
        let edge = UIScrollEdgeElementContainerInteraction()
        edge.scrollView = collectionView
        edge.edge = .bottom
        bottomBar.addInteraction(edge)
        NSLayoutConstraint.activate(bottomBar.readableWidth(in: view.safeAreaLayoutGuide))
        NSLayoutConstraint.activate([
            bottomBar.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
        ])
        bindComposer()
        updateComposer()
    }

    func bindComposer() {
        composer.isEnabled = true
        composer.isStreaming = false
        composer.attachScrollEdge(to: collectionView)
        collectionView.bottomEdgeEffect.isHidden = false
        collectionView.bottomEdgeEffect.style = .soft
        composer.onStop = nil
        composer.onNoticeTap = nil
        composer.onModelTap = nil
        composer.trailingAccessory = recentChats.accessory
        composer.onFocusChange = { [weak self] in self?.recentChats.composerFocused = $0 }
        recentChats.composerFocused = false
        updateRecentChatsDraft()
        composer.leadingChip = targetButton
        composer.attachmentActions = composer.attachmentMenuActions
        composer.attachmentLabel = String(localized: "Add Attachment")
        composer.allowsFullScreen = true
        composer.placeLedgerId = { [weak self] in self?.target?.ledger.id }
        composer.placeRegion = { [weak self] in
            guard let ledger = self?.target?.ledger, !LedgerAccess.shared.isLocked(ledger.id) else { return nil }
            return await PlaceSearch.destinationRegion(ledgerId: ledger.id, date: .now)
        }
        composer.showsLocation = true
        composer.sharesLocation = ChatLocationProvider.shared.isEnabled
        composer.onLocationChange = { ChatLocationProvider.shared.isEnabled = $0 }
        composer.onAttachmentsChange = { [weak self] in
            if self?.composer.attachments.isEmpty == false { self?.holdTarget() }
            self?.updateRecentChatsDraft()
        }
        composer.onTextChange = { [weak self] text in
            if !text.isEmpty { self?.holdTarget() }
            self?.updateRecentChatsDraft()
        }
        composer.onHeightChange = { [weak self] in self?.view.setNeedsLayout() }
        composer.onSend = { [weak self] text in
            guard let self, let navigationController else { return }
            if AISource.needsSignIn { return askSignIn(text) }
            Task { @MainActor in
                let ids = target.map { Set([$0.id]) } ?? LedgerAccess.shared.protectedIds
                guard await LedgerAccess.shared.require(ids) else { return }
                let origin = composer.sendOrigin()
                // Until AI consent is known the message still flies out; the chat runs the check once it is on screen.
                let held = !AIPrivacy.shared.isAuthorized
                composer.trailingAccessory = nil
                do {
                    let chat = try target.map { try ChatViewController(ledger: $0.ledger, composer: composer) }
                        ?? ChatViewController(scope: .home, composer: composer)
                    if let window = view.window {
                        let frame = composer.convert(composer.bounds, to: window)
                        window.addSubview(composer)
                        composer.translatesAutoresizingMaskIntoConstraints = true
                        composer.frame = frame
                    }
                    let images = composer.agentImages
                    let files = composer.agentFiles
                    let places = composer.agentPlaces
                    let id = try chat.startMessage(text.trimmingCharacters(in: .whitespacesAndNewlines), images: images, files: files, places: places,
                                                   origin: images.isEmpty && files.isEmpty && places.isEmpty ? origin : nil, held: held)
                    if held { chat.confirmHeldOnAppear = id }
                    composer.clear()
                    if !targetChosenExplicitly || targetChoice == .newTrip {
                        targetChoice = nil
                        targetChosenExplicitly = false
                    }
                    navigationController.pushViewController(chat, animated: false)
                } catch {
                    reclaimComposer()
                    composer.trailingAccessory = recentChats.accessory
                    showError(error, offersAISettings: true)
                }
            }
        }
    }

    func askSignIn(_ text: String) {
        composer.focusInput(false)
        let ledger = target?.ledger
        presentSignIn(.compose(text), onSignedIn: { [weak self] in
            self?.composer.onSend?(text)
        }, onManual: { [weak self] in
            guard let self else { return }
            if let ledger { ExpenseForm.present(from: self, ledger: ledger) } else { create(.trip) }
        })
    }

    func updateAIEntry() {
        let needsSignIn = AISource.needsSignIn
        signInBar.isHidden = !needsSignIn
        view.setNeedsLayout()
        guard composer.superview === bottomBar else { return }
        composer.isHidden = !AISource.isEnabled || needsSignIn
        composer.notice = nil
        composer.noticeAction = nil
    }

    func updateBottomBar() {
        bottomBar.isHidden = emptyMode != .start || part == .lists || besideChat
    }

    func askWhereTo() {
        targetChoice = .newTrip
        targetChosenExplicitly = true
        updateComposer()
        composer.focusInput(true)
    }

    func reclaimComposerUnlessBeside() {
        let beside = (navigationController as? NavigationController)?.spread?.right.topViewController
        if beside.map({ composer.isDescendant(of: $0.view) }) != true { reclaimComposer() }
    }

    func reclaimComposer() {
        guard composer.superview !== bottomBar else { return }
        bottomBar.addArrangedSubview(composer)
        bindComposer()
        updateComposer()
    }

    func updateComposer() {
        guard isViewLoaded else { return }
        setNeedsUpdateProperties()
        let target = target
        let newTrip = MusubiIcon.uiImage(for: "airplane").map { $0.imageAsset?.image(with: traitCollection) ?? $0 }
        targetButton.configuration?.image = (target.flatMap { UIImage(named: "cover-" + LedgerCovers.cover(type: $0.ledger.type, name: $0.ledger.name)) } ?? newTrip)
            .map { Self.chipImage($0) }
        var name = AttributedString((target?.ledger.name ?? String(localized: "New Trip")) + " ")
        name.font = .systemFont(ofSize: 13, weight: .medium)
        name.foregroundColor = .label
        let chevron = UIImage(systemName: "chevron.down", withConfiguration: UIImage.SymbolConfiguration(pointSize: 9, weight: .semibold))?
            .withTintColor(.secondaryLabel, renderingMode: .alwaysOriginal)
        targetButton.configuration?.attributedTitle = name + AttributedString(NSAttributedString(attachment: NSTextAttachment(image: chevron ?? UIImage())))
        targetButton.accessibilityLabel = target.map { String(localized: "Send to the \($0.ledger.name) chat") } ?? String(localized: "New Trip")
        let actions = choosable.map { row in
            (row.ledger.isTrip, UIAction(title: row.ledger.name, state: row.id == target?.id ? .on : .off) { [weak self] _ in
                self?.targetChoice = .ledger(row.id)
                self?.targetChosenExplicitly = true
                self?.updateComposer()
            })
        }
        let newTripAction = UIAction(title: String(localized: "New Trip"), musubi: "airplane", state: target == nil ? .on : .off) { [weak self] _ in
            self?.targetChoice = .newTrip
            self?.targetChosenExplicitly = true
            self?.updateComposer()
        }
        let menu = UIMenu(children: [actions.filter(\.0).map(\.1), actions.filter { !$0.0 }.map(\.1), [newTripAction]]
            .filter { !$0.isEmpty }.map { UIMenu(options: .displayInline, children: $0) })
        targetButton.menu = menu
        guard composer.superview === bottomBar else { return }
        composer.targetMenu = nil
        composer.modelTitle = ""
        composer.placeholder = (target.map { ChatScope.ledger($0.ledger) } ?? .home).placeholder
        composer.showsAttachments = true
    }

    func updateRecentChatsDraft() {
        recentChats.composerEmpty = composer.text.isEmpty && composer.attachments.isEmpty
    }

    func holdTarget() {
        guard targetChoice == nil else { return }
        targetChoice = target.map { .ledger($0.id) } ?? .newTrip
        targetChosenExplicitly = false
    }

    static func chipImage(_ image: UIImage) -> UIImage {
        let side: CGFloat = 20
        let scale = min(side / image.size.width, side / image.size.height)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { _ in
            image.draw(in: CGRect(x: (side - size.width) / 2, y: (side - size.height) / 2, width: size.width, height: size.height))
        }.withRenderingMode(.alwaysOriginal)
    }

    func writeManually(in ledger: Ledger) {
        if LedgerAccess.shared.isLocked(ledger.id) {
            withLedgerAccess(ledger.id) { [weak self] in self?.writeManually(in: ledger) }
            return
        }
        composer.focusInput(false)
        ExpenseForm.present(from: self, ledger: ledger)
    }

    func scan(_ ledger: Ledger, source: ReceiptSource) {
        composer.focusInput(false)
        UserDefaults.standard.set(ledger.id.description, forKey: "lastOpenedLedger")
        navigationController?.pushViewController(LedgerViewController(ledger: ledger, receiptSource: source), animated: true)
    }

    func directions(to plan: Plan) -> MapsDirections? {
        guard let placeId = plan.placeId,
              let place = try? AppServices.store.writer.read({ try Place.fetchOne($0, key: placeId.description) }) else { return nil }
        return MapsDirections(destination: place)
    }
}
