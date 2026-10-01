import LedgerDomain
import LedgerPersistence
import MapKit
import UIKit

extension HomeViewController {
    func configureComposer() {
        bottomBar.axis = .vertical
        bottomBar.translatesAutoresizingMaskIntoConstraints = false
        bottomBar.addArrangedSubview(targetRow)
        bottomBar.addArrangedSubview(composer)
        targetRow.addSubview(targetButton)
        targetButton.translatesAutoresizingMaskIntoConstraints = false
        var configuration = UIButton.Configuration.glass()
        configuration.buttonSize = .small
        configuration.imagePadding = 6
        configuration.contentInsets.leading = 8
        targetButton.configuration = configuration
        targetButton.showsMenuAsPrimaryAction = true
        view.addSubview(bottomBar)
        let edge = UIScrollEdgeElementContainerInteraction()
        edge.scrollView = collectionView
        edge.edge = .bottom
        bottomBar.addInteraction(edge)
        NSLayoutConstraint.activate([
            targetRow.heightAnchor.constraint(equalToConstant: 44),
            targetButton.leadingAnchor.constraint(equalTo: targetRow.leadingAnchor, constant: Spacing.l),
            targetButton.centerYAnchor.constraint(equalTo: targetRow.centerYAnchor),
            targetButton.trailingAnchor.constraint(lessThanOrEqualTo: targetRow.trailingAnchor, constant: -Spacing.l),
            bottomBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bottomBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bottomBar.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor),
        ])
        bindComposer()
        updateComposer()
    }

    func bindComposer() {
        composing = false
        targetRow.isHidden = false
        composer.isEnabled = true
        composer.isStreaming = false
        composer.attachScrollEdge(to: collectionView)
        collectionView.bottomEdgeEffect.isHidden = false
        composer.onStop = nil
        composer.onNoticeTap = { [weak self] in self?.askSignIn(nil) }
        composer.onModelTap = nil
        composer.onFocusChange = { [weak self] focused in
            guard let self else { return }
            composing = focused
            targetRow.isHidden = focused
            view.setNeedsLayout()
        }
        composer.onTextChange = { [weak self] text in
            guard let self, !text.isEmpty, targetChoice == nil else { return }
            targetChoice = target.map { .ledger($0.id) } ?? .newTrip
            targetChosenExplicitly = false
        }
        composer.onHeightChange = { [weak self] in self?.view.setNeedsLayout() }
        composer.onSend = { [weak self] text in
            guard let self, let navigationController else { return }
            if AISource.needsSignIn { return askSignIn(text) }
            let origin = composer.sendOrigin()
            do {
                let chat = try target.map { try ChatViewController(ledger: $0.ledger, composer: composer) }
                    ?? ChatViewController(scope: .home, composer: composer)
                if let window = view.window {
                    let frame = composer.convert(composer.bounds, to: window)
                    window.addSubview(composer)
                    composer.translatesAutoresizingMaskIntoConstraints = true
                    composer.frame = frame
                }
                try chat.startMessage(text.trimmingCharacters(in: .whitespacesAndNewlines), origin: origin)
                composer.clear()
                if !targetChosenExplicitly || targetChoice == .newTrip {
                    targetChoice = nil
                    targetChosenExplicitly = false
                }
                navigationController.pushViewController(chat, animated: false)
            } catch {
                reclaimComposer()
                showError(error, offersAISettings: true)
            }
        }
    }

    func askSignIn(_ text: String?) {
        composer.focusInput(false)
        let ledger = target?.ledger
        presentSignIn(.compose(text), onManual: { [weak self] in
            guard let self else { return }
            if let ledger { ExpenseForm.present(from: self, ledger: ledger) } else { createLedger() }
        }, onSignedIn: { [weak self] in
            guard let self, let text else { return }
            composer.onSend?(text)
        })
    }

    func updateSignInNotice() {
        guard composer.superview === bottomBar else { return }
        let needsSignIn = AISource.needsSignIn
        composer.notice = needsSignIn ? AISignInPanel.notice(trip: target?.ledger.isTrip ?? true) : nil
        composer.noticeAction = needsSignIn ? "登录" : nil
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
        targetButton.configuration?.image = target.flatMap { Self.chipCover(for: $0.ledger) }
            ?? UIImage(systemName: "star.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold))?
                .withTintColor(.tintColor, renderingMode: .alwaysOriginal)
        var name = AttributedString((target?.ledger.name ?? "新旅行") + " ")
        name.font = .systemFont(ofSize: 15, weight: .medium)
        name.foregroundColor = .label
        let chevron = UIImage(systemName: "chevron.down", withConfiguration: UIImage.SymbolConfiguration(pointSize: 10, weight: .semibold))?
            .withTintColor(.secondaryLabel, renderingMode: .alwaysOriginal)
        targetButton.configuration?.attributedTitle = name + AttributedString(NSAttributedString(attachment: NSTextAttachment(image: chevron ?? UIImage())))
        targetButton.accessibilityLabel = target.map { "发到 \($0.ledger.name) 的对话" } ?? "新旅行"
        let rows = choosable.map { row in
            UIAction(title: row.ledger.name, state: row.id == target?.id ? .on : .off) { [weak self] _ in
                self?.targetChoice = .ledger(row.id)
                self?.targetChosenExplicitly = true
                self?.updateComposer()
            }
        }
        let newTrip = UIAction(title: "新旅行", image: UIImage(systemName: "star"), state: target == nil ? .on : .off) { [weak self] _ in
            self?.targetChoice = .newTrip
            self?.targetChosenExplicitly = true
            self?.updateComposer()
        }
        let menu = UIMenu(children: rows + [UIMenu(options: .displayInline, children: [newTrip])])
        targetButton.menu = menu
        composer.targetMenu = menu
        composer.modelTitle = target?.ledger.name ?? "新旅行"
        composer.placeholder = (target.map { ChatScope.ledger($0.ledger) } ?? .home).placeholder
        composer.showsAttachments = target != nil
        if !composing { targetRow.isHidden = false }
        composer.attachmentMenu = target.map { row in
            UIMenu(children: [
                UIAction(title: "拍照", image: UIImage(systemName: "camera")) { [weak self] _ in self?.scan(row.ledger, source: .camera) },
                UIAction(title: "照片图库", image: UIImage(systemName: "photo.on.rectangle")) { [weak self] _ in self?.scan(row.ledger, source: .library) },
            ])
        }
    }

    static func chipCover(for ledger: Ledger) -> UIImage? {
        guard let cover = UIImage(named: "cover-" + LedgerCovers.cover(type: ledger.type, name: ledger.name)) else { return nil }
        let side: CGFloat = 22
        let scale = min(side / cover.size.width, side / cover.size.height)
        let size = CGSize(width: cover.size.width * scale, height: cover.size.height * scale)
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { _ in
            cover.draw(in: CGRect(x: (side - size.width) / 2, y: (side - size.height) / 2, width: size.width, height: size.height))
        }.withRenderingMode(.alwaysOriginal)
    }

    func compose(in row: HomeRow) {
        targetChoice = .ledger(row.id)
        targetChosenExplicitly = true
        updateComposer()
        composer.focusInput(true)
    }

    func writeManually(in ledger: Ledger) {
        composer.focusInput(false)
        ExpenseForm.present(from: self, ledger: ledger)
    }

    func scan(_ ledger: Ledger, source: ReceiptSource) {
        composer.focusInput(false)
        UserDefaults.standard.set(ledger.id.description, forKey: "lastOpenedLedger")
        navigationController?.pushViewController(LedgerViewController(ledger: ledger, receiptSource: source), animated: true)
    }

    func navigate(to plan: Plan) {
        guard let placeId = plan.placeId,
              let place = try? AppServices.store.writer.read({ try Place.fetchOne($0, key: placeId.description) }) else { return }
        let item = MKMapItem(location: CLLocation(latitude: place.latitude, longitude: place.longitude), address: nil)
        item.name = place.name
        item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDriving])
    }
}
