import LedgerDomain
import UIKit

final class JourneyShareManageController: UIViewController {
    private let ledger: Ledger
    private let date: String?
    private let shareButton = UIButton(configuration: .prominentGlass())
    private let settingsButton = UIButton(configuration: .plain())
    private let previewCard = UIButton(type: .custom)
    private let status = UILabel()
    private var working = false

    init(ledger: Ledger, date: String?) {
        self.ledger = ledger
        self.date = date
        super.init(nibName: nil, bundle: nil)
        navigationItem.largeTitleDisplayMode = .never
        title = date == nil ? String(localized: "Share Itinerary") : String(localized: "Share Day Route")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if let sheet = navigationController?.sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.prefersGrabberVisible = true
            sheet.animateChanges { sheet.selectedDetentIdentifier = .medium }
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pageBackground
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        configurePreview()
        let explanation = UILabel()
        explanation.text = String(localized: "Anyone with the link can view your itinerary. No app needed.")
            + "\n" + String(localized: "Expenses, chats and private notes stay private.")
        explanation.font = .appPreferredFont(forTextStyle: .footnote)
        explanation.textColor = .secondaryLabel
        status.font = .appPreferredFont(forTextStyle: .footnote)
        status.textColor = .secondaryLabel
        status.isHidden = true
        for label in [explanation, status] { label.numberOfLines = 0; label.adjustsFontForContentSizeCategory = true }
        shareButton.configuration?.title = String(localized: "Share Link")
        shareButton.configuration?.image = MusubiIcon.glyph(for: "square.and.arrow.up", side: 18)
        shareButton.configuration?.imagePadding = 8
        shareButton.configuration?.contentInsets = NSDirectionalEdgeInsets(top: 14, leading: 20, bottom: 14, trailing: 20)
        shareButton.accessibilityIdentifier = "create-journey-share"
        shareButton.addAction(UIAction { [weak self] _ in self?.create() }, for: .primaryActionTriggered)
        settingsButton.configuration?.title = String(localized: "Sharing Settings")
        settingsButton.configuration?.baseForegroundColor = .secondaryLabel
        settingsButton.configuration?.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = .appPreferredFont(forTextStyle: .footnote)
            return attributes
        }
        settingsButton.accessibilityIdentifier = "journey-sharing-settings"
        settingsButton.addAction(UIAction { [weak self] _ in self?.settings() }, for: .primaryActionTriggered)
        let stack = UIStackView(arrangedSubviews: [previewCard, explanation, shareButton, settingsButton, status])
        stack.axis = .vertical
        stack.spacing = 16
        stack.setCustomSpacing(8, after: shareButton)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.topAnchor), scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor), scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 16),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -20),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -20),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -40),
        ])
        setContentScrollView(scroll, for: .top)
    }

    private func configurePreview() {
        previewCard.backgroundColor = .cardBackground
        previewCard.layer.cornerRadius = 16
        previewCard.accessibilityIdentifier = "preview-journey-share"
        previewCard.accessibilityTraits = .button
        previewCard.addAction(UIAction { [weak self] _ in self?.preview() }, for: .primaryActionTriggered)
        let icon = UIImageView(image: MusubiIcon.uiImage(for: "map"))
        icon.contentMode = .scaleAspectFit
        icon.widthAnchor.constraint(equalToConstant: 36).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 36).isActive = true
        let heading = UILabel()
        heading.text = ledger.name
        heading.font = .preferredFont(.subheadline, weight: .semibold)
        heading.numberOfLines = 0
        let subtitle = UILabel()
        subtitle.text = date.map(JourneySharePageController.dateLabel)
            ?? [ledger.startsOn, ledger.endsOn].compactMap { $0 }.map(JourneySharePageController.dateLabel).joined(separator: " – ")
        subtitle.font = .appPreferredFont(forTextStyle: .caption1)
        subtitle.textColor = .secondaryLabel
        subtitle.numberOfLines = 0
        let caption = UILabel()
        caption.text = String(localized: "Preview") + " ›"
        caption.font = .appPreferredFont(forTextStyle: .footnote)
        caption.textColor = .tintColor
        caption.setContentCompressionResistancePriority(.required, for: .horizontal)
        caption.setContentHuggingPriority(.required, for: .horizontal)
        for label in [heading, subtitle, caption] { label.adjustsFontForContentSizeCategory = true }
        let text = UIStackView(arrangedSubviews: [heading, subtitle])
        text.axis = .vertical
        text.spacing = 4
        let row = UIStackView(arrangedSubviews: [icon, text, caption])
        row.alignment = .center
        row.spacing = 12
        row.isUserInteractionEnabled = false
        row.translatesAutoresizingMaskIntoConstraints = false
        previewCard.addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: previewCard.topAnchor, constant: 16),
            row.bottomAnchor.constraint(equalTo: previewCard.bottomAnchor, constant: -16),
            row.leadingAnchor.constraint(equalTo: previewCard.leadingAnchor, constant: 16),
            row.trailingAnchor.constraint(equalTo: previewCard.trailingAnchor, constant: -16),
        ])
        previewCard.isAccessibilityElement = true
        previewCard.accessibilityLabel = [heading.text, subtitle.text, caption.text].compactMap { $0 }.joined(separator: ", ")
    }

    private func settings() {
        let sheet = UIAlertController(title: String(localized: "Sharing Settings"),
                                      message: String(localized: "Anyone with the link can view the selected itinerary and places, including later changes. Expenses, chat, notes, confirmation codes and live locations are not shared. Your itinerary will sync to the server to keep the link updated."), preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: String(localized: "Stop All Itinerary Shares"), style: .destructive) { [weak self] _ in self?.confirmStop() })
        sheet.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        sheet.popoverPresentationController?.sourceView = settingsButton
        present(sheet, animated: true)
    }

    private func showStatus(_ text: String) {
        status.text = text
        status.isHidden = false
    }

    private func preview() {
        let model = JourneyMapModel(ledger: ledger)
        let plans = model.plans.filter { $0.deletedAt == nil && $0.canceledAt == nil && $0.startDate != nil }.map {
            JourneyShare.Item(id: $0.id, kind: $0.kind, title: $0.title, placeId: $0.placeId, endPlaceId: $0.endPlaceId,
                              startDate: $0.startDate, startTime: $0.startTime, endDate: $0.endDate, endTime: $0.endTime,
                              timeZone: $0.timeZone, endTimeZone: $0.endTimeZone)
        }
        let places = model.places.values.map { JourneyShare.Stop(id: $0.id, name: $0.name, address: $0.address, latitude: $0.latitude, longitude: $0.longitude) }
        let share = JourneyShare(name: ledger.name, timeZone: ledger.timeZone ?? "UTC", startsOn: ledger.startsOn, endsOn: ledger.endsOn,
                                 date: date, plans: plans, places: places)
        let preview = JourneyShareViewController(preview: share)
        preview.navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak preview] _ in
            preview?.dismiss(animated: true)
        })
        preview.navigationItem.rightBarButtonItem?.accessibilityIdentifier = "close-journey-preview"
        let navigation = UINavigationController(rootViewController: preview)
        navigation.sheetPresentationController?.detents = [.large()]
        navigation.sheetPresentationController?.prefersGrabberVisible = true
        present(navigation, animated: true)
    }

    private func create() {
        guard !working else { return }
        setWorking(true)
        Task {
            defer { setWorking(false) }
            do {
                let activity = UIActivityViewController(activityItems: [try await Self.makeLink(ledgerId: ledger.id, date: date)], applicationActivities: nil)
                activity.popoverPresentationController?.sourceView = shareButton
                present(activity, animated: true)
                showStatus(String(localized: "Link created. Later itinerary changes will appear at the same link."))
            } catch { showStatus(AppServices.syncMessage(for: error)) }
        }
    }

    // A web link to the trip's itinerary, or to one day's route when date is set; the ledger is shared to the relay first.
    static func makeLink(ledgerId: EntityID, date: String?) async throws -> URL {
        AppServices.startSync()
        try await AppServices.sync.share(ledgerId: ledgerId)
        return JourneyShareLink.url(token: try await AppServices.relay.createJourneyShare(ledgerId: ledgerId, date: date))
    }

    private func confirmStop() {
        let alert = UIAlertController(title: String(localized: "Stop All Itinerary Shares?"),
                                      message: String(localized: "All existing itinerary and day-route links for this trip will stop working. Companion invitations are unaffected."), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        alert.addAction(UIAlertAction(title: String(localized: "Stop Sharing"), style: .destructive) { [weak self] _ in self?.stop() })
        present(alert, animated: true)
    }

    private func stop() {
        guard !working else { return }
        setWorking(true)
        Task {
            defer { setWorking(false) }
            do {
                try await AppServices.relay.revokeJourneyShares(ledgerId: ledger.id)
                showStatus(String(localized: "All itinerary share links have been stopped."))
            } catch { showStatus(AppServices.syncMessage(for: error)) }
        }
    }

    private func setWorking(_ value: Bool) {
        working = value
        shareButton.isEnabled = !value
        settingsButton.isEnabled = !value
        previewCard.isEnabled = !value
        shareButton.configuration?.showsActivityIndicator = value
        isModalInPresentation = value
        navigationItem.rightBarButtonItem?.isEnabled = !value
        if value { status.isHidden = true }
    }
}
