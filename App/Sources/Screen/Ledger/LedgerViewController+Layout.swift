import CoreLocation
import GRDB
import LedgerDomain
import LedgerPersistence
import SwiftUI
import UIKit

extension LedgerViewController {
    func configureCollectionView() {
        var config = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
        config.headerMode = .supplementary
        config.headerTopPadding = 0
        config.backgroundColor = .pageBackground
        config.trailingSwipeActionsConfigurationProvider = { [weak self] indexPath in
            guard let self, !isReadOnly else { return nil }
            switch dataSource.itemIdentifier(for: indexPath) {
            case .expense(let id), .linked(let id): return expenseSwipeActions(id: id)
            case .plan(let id), .idea(let id): return planSwipeActions(id: id)
            case .transfer(let id):
                return UISwipeActionsConfiguration(actions: [UIContextualAction(style: .destructive, title: String(localized: "Delete")) { _, _, done in
                    do { try AppServices.store.deleteTransfer(id: id); done(true) } catch { done(false) }
                }])
            default: return nil
            }
        }
        let layout = UICollectionViewCompositionalLayout { [weak self] index, environment in
            var sectionConfig = config
            let kind = self?.dataSource?.sectionIdentifier(for: index)
            let blank = if case .journeyBlank = kind { true } else { kind == .pastDays }
            if blank || [.summary, .receipts, .status].contains(kind) { sectionConfig.headerMode = .none }
            let section = NSCollectionLayoutSection.list(using: sectionConfig, layoutEnvironment: environment)
            section.contentInsets.top = kind == .summary ? Spacing.s : blank ? Spacing.m : 0
            section.contentInsets.bottom = kind == .summary || kind == .status ? 0 : Spacing.xs
            section.capWidth(in: environment)
            return kind == .summary || kind == .status ? .unclippedList(placedLike: section, environment: environment) : section
        }
        collectionView = UICollectionView(frame: view.bounds, collectionViewLayout: layout)
        collectionView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        collectionView.backgroundColor = .pageBackground
        collectionView.topEdgeEffect.style = .soft
        collectionView.delegate = self
        collectionView.keyboardDismissMode = .interactive
        view.addSubview(collectionView)
        addMonthSwipe()

        filterBar.onChange = { [weak self] filter in
            self?.filter = filter
            self?.applyFilter(animated: false)
        }
        filterBar.onLayersChange = { [weak self] layers in
            guard let self else { return }
            self.layers = layers
            UserDefaults.standard.set(layers.rawValue, forKey: layersKey)
            captureJourneyAnchor()
            applyFilter(animated: false)
        }
        if !pastOnly { collectionView.addSubview(filterBar) }

        configureBottomBar()
        collectionView.contentInset.bottom = 72
        collectionView.verticalScrollIndicatorInsets.bottom = 72
    }

    func positionFilterBar() {
        let visibleTop = collectionView.contentOffset.y + collectionView.adjustedContentInset.top
        guard let indexPath = dataSource.indexPath(for: .filterSpacer),
              let spacer = collectionView.layoutAttributesForItem(at: indexPath)?.frame else { return }
        let width = min(collectionView.bounds.width, UIView.readableBarWidth)
        filterBar.frame = CGRect(x: ((collectionView.bounds.width - width) / 2).rounded(), y: max(spacer.minY, visibleTop), width: width, height: ExpenseFilterBar.height)
        collectionView.bringSubviewToFront(filterBar)
        let pinned = spacer.minY < visibleTop - 0.5
        guard pinned != filterBar.interactions.contains(where: { $0 is UIScrollEdgeElementContainerInteraction }) else { return }
        if pinned {
            let edge = UIScrollEdgeElementContainerInteraction()
            edge.scrollView = collectionView
            edge.edge = .top
            collectionView.topEdgeEffect.style = .hard
            filterBar.addInteraction(edge)
        } else {
            collectionView.topEdgeEffect.style = .automatic
            filterBar.interactions.filter { $0 is UIScrollEdgeElementContainerInteraction }.forEach(filterBar.removeInteraction)
        }
    }

    private func configureSignInBar() {
        guard signInBar.superview !== view else { return }
        signInBar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(signInBar)
        NSLayoutConstraint.activate(signInBar.readableWidth(in: view.safeAreaLayoutGuide))
        NSLayoutConstraint.activate([
            signInBar.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
        ])
        signInBar.onSignIn = { [weak self] in self?.presentSignIn(style: .full) }
        signInBar.onTurnOff = { [weak self] in self?.confirmTurningOffAI() }
    }

    func configureBottomBar() {
        bottomBar.translatesAutoresizingMaskIntoConstraints = false
        if recentChats.superview !== view {
            recentChats.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(recentChats)
            let fallback = recentChats.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor)
            fallback.priority = .defaultLow
            NSLayoutConstraint.activate(recentChats.readableWidth(in: view.safeAreaLayoutGuide))
            NSLayoutConstraint.activate([
                fallback,
            ])
            recentChats.onOpen = { [weak self] _ in
                self?.openChat()
            }
        }
        if bottomBar.superview !== view {
            view.addSubview(bottomBar)
            NSLayoutConstraint.activate(bottomBar.readableWidth(in: view.safeAreaLayoutGuide))
            NSLayoutConstraint.activate([
                bottomBar.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
                recentChats.bottomAnchor.constraint(equalTo: bottomBar.topAnchor),
            ])
        }
        configureSignInBar()
        recentChats.composerFocused = false
        recentChats.composerEmpty = bottomBar.text.isEmpty && bottomBar.attachments.isEmpty
        bottomBar.onFocusChange = { [weak self] in self?.recentChats.composerFocused = $0 }
        bottomBar.onTextChange = { [weak self] _ in self?.updateRecentChatsDraft() }
        bottomBar.dictationLedgerId = { [weak self] in self?.ledger.id }
        bottomBar.onAttachmentsChange = { [weak self] in self?.updateRecentChatsDraft() }
        bottomBar.attachScrollEdge(to: collectionView)
        bottomBar.placeholder = ChatScope.ledger(ledger).placeholder
        setNeedsUpdateProperties()
        bottomBar.isEnabled = true
        bottomBar.isStreaming = false
        bottomBar.onHeightChange = { [weak self] in self?.view.setNeedsLayout() }
        bottomBar.onNoticeTap = nil
        bottomBar.attachmentLabel = String(localized: "Add Receipt")
        bottomBar.allowsFullScreen = true
        bottomBar.attachmentActions = { [weak self] in
            guard let self else { return [] }
            return [
                UIAction(title: String(localized: "Receipt"), musubi: "doc.viewfinder") { [weak self] _ in self?.scanReceipt(source: .camera) },
            ] + bottomBar.photoActions() + [
                bottomBar.fileAction,
                UIAction(title: String(localized: "Chat History"), musubi: "bubble.left.and.bubble.right") { [weak self] _ in self?.openChat() },
            ]
        }
        bottomBar.onSend = { [weak self] text in
            guard let self, let navigationController else { return }
            if AISource.needsSignIn { return askSignIn(text) }
            let origin = bottomBar.sendOrigin()
            // Until AI consent is known the message still flies out; the chat runs the check once it is on screen.
            let held = !AIPrivacy.shared.isAuthorized
            do {
                let chat = try ChatViewController(ledger: ledger, composer: bottomBar)
                if let window = view.window {
                    let frame = bottomBar.convert(bottomBar.bounds, to: window)
                    window.addSubview(bottomBar)
                    bottomBar.translatesAutoresizingMaskIntoConstraints = true
                    bottomBar.frame = frame
                }
                let images = bottomBar.agentImages
                let files = bottomBar.agentFiles
                let id = try chat.startMessage(text, images: images, files: files, origin: images.isEmpty && files.isEmpty ? origin : nil, held: held)
                if held { chat.confirmHeldOnAppear = id }
                bottomBar.clear()
                // The composer stays in place; the text flight is the page transition.
                navigationController.pushViewController(chat, animated: false)
            } catch {
                configureBottomBar()
                let alert = UIAlertController(title: String(localized: "Couldn't send"), message: NetworkFailure.message(error), preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .cancel))
                alert.addLocalAISettings(from: self)
                present(alert, animated: true)
            }
        }
    }
}
