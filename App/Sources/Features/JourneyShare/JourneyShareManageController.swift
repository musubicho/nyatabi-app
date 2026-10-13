import LedgerDomain
import UIKit

final class JourneyShareManageController: UIViewController {
    private let ledger: Ledger
    private let date: String?
    private let shareButton = UIButton(configuration: .prominentGlass())
    private let stopButton = UIButton(configuration: .glass())
    private let status = UILabel()
    private var working = false

    init(ledger: Ledger, date: String?) {
        self.ledger = ledger
        self.date = date
        super.init(nibName: nil, bundle: nil)
        title = date == nil ? String(localized: "Share Itinerary") : String(localized: "Share Day Route")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .pageBackground
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        let heading = UILabel()
        heading.text = [ledger.name, date].compactMap { $0 }.joined(separator: " · ")
        heading.font = .preferredFont(forTextStyle: .title2)
        let explanation = UILabel()
        explanation.text = String(localized: "Anyone with the link can view the selected itinerary and places, including later changes. Expenses, chat, notes, confirmation codes and live locations are not shared. Your itinerary will sync to the server to keep the link updated.")
        explanation.font = .preferredFont(forTextStyle: .body)
        status.font = .preferredFont(forTextStyle: .footnote)
        status.textColor = .secondaryLabel
        for label in [heading, explanation, status] { label.numberOfLines = 0; label.adjustsFontForContentSizeCategory = true }
        shareButton.configuration?.title = String(localized: "Create Share Link")
        shareButton.accessibilityIdentifier = "create-journey-share"
        shareButton.addAction(UIAction { [weak self] _ in self?.create() }, for: .primaryActionTriggered)
        stopButton.configuration?.title = String(localized: "Stop All Itinerary Shares")
        stopButton.accessibilityIdentifier = "stop-journey-shares"
        stopButton.addAction(UIAction { [weak self] _ in self?.confirmStop() }, for: .primaryActionTriggered)
        let preview = UIButton(configuration: .glass())
        preview.configuration?.title = String(localized: "Preview Shared Itinerary")
        preview.addAction(UIAction { [weak self] _ in self?.preview() }, for: .primaryActionTriggered)
        let stack = UIStackView(arrangedSubviews: [heading, explanation, preview, shareButton, stopButton, status])
        stack.axis = .vertical
        stack.spacing = 20
        stack.translatesAutoresizingMaskIntoConstraints = false
        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor), scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor), scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 24),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -24),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -24),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -48),
        ])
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
        navigationController?.pushViewController(JourneyShareViewController(preview: share), animated: true)
    }

    private func create() {
        guard !working else { return }
        setWorking(true)
        Task {
            defer { setWorking(false) }
            do {
                AppServices.startSync()
                try await AppServices.sync.share(ledgerId: ledger.id)
                let token = try await AppServices.relay.createJourneyShare(ledgerId: ledger.id, date: date)
                let activity = UIActivityViewController(activityItems: [JourneyShareLink.url(token: token)], applicationActivities: nil)
                activity.popoverPresentationController?.sourceView = shareButton
                present(activity, animated: true)
                status.text = String(localized: "Link created. Later itinerary changes will appear at the same link.")
            } catch { status.text = AppServices.syncMessage(for: error) }
        }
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
                status.text = String(localized: "All itinerary share links have been stopped.")
            } catch { status.text = AppServices.syncMessage(for: error) }
        }
    }

    private func setWorking(_ value: Bool) {
        working = value
        shareButton.isEnabled = !value
        stopButton.isEnabled = !value
        isModalInPresentation = value
        navigationItem.leftBarButtonItem?.isEnabled = !value
        if value { status.text = String(localized: "Please wait…") }
    }
}
