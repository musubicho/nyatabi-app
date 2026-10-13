import LedgerDomain
import UIKit

final class JourneyShareViewController: UIViewController {
    private let token: String
    private let baseURL: URL
    private let pager = UIPageViewController(transitionStyle: .scroll, navigationOrientation: .horizontal)
    private let dateScroll = UIScrollView()
    private let dateContainer = UIVisualEffectView()
    private let dateStack = UIStackView()
    private let dateEdge = UIScrollEdgeElementContainerInteraction()
    private let status = UILabel()
    private let retry = UIButton(configuration: .glass())
    private let spinner = UIActivityIndicatorView(style: .medium)
    private var message: UIStackView?
    private var share: JourneyShare?
    private var days: [JourneyMapDay] = []
    private var dates: [String?] = []
    private var pages: [String: JourneySharePageController] = [:]
    private var selected = 0
    private var transitioning = false
    private var loading: Task<Void, Never>?
    private var loaded = false

    init(token: String, baseURL: URL) {
        self.token = token
        self.baseURL = baseURL
        super.init(nibName: nil, bundle: nil)
        title = String(localized: "Shared Itinerary")
        navigationItem.largeTitleDisplayMode = .never
    }

    convenience init(preview: JourneyShare) {
        self.init(token: "", baseURL: JourneyShareLink.url(token: "preview"))
        share = preview
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        configureViews()
        if let share { apply(share); return }
        navigationItem.rightBarButtonItem = UIBarButtonItem(image: MusubiIcon.glyph(for: "square.and.arrow.up", side: 18), primaryAction: UIAction { [weak self] _ in
            guard let self else { return }
            let activity = UIActivityViewController(activityItems: [JourneyShareLink.url(token: token)], applicationActivities: nil)
            activity.popoverPresentationController?.barButtonItem = navigationItem.rightBarButtonItem
            present(activity, animated: true)
        })
        navigationItem.rightBarButtonItem?.accessibilityLabel = String(localized: "Share")
        NotificationCenter.default.addObserver(self, selector: #selector(refresh), name: UIApplication.didBecomeActiveNotification, object: nil)
        refresh()
    }

    private func configureViews() {
        view.backgroundColor = .pageBackground
        dateScroll.accessibilityIdentifier = "shared-journey-dates"
        dateScroll.showsHorizontalScrollIndicator = false
        dateScroll.contentInsetAdjustmentBehavior = .never
        dateEdge.edge = .top
        let glassContainer = UIGlassContainerEffect()
        glassContainer.spacing = 8
        dateContainer.effect = glassContainer
        dateContainer.addInteraction(dateEdge)
        dateContainer.contentView.addSubview(dateScroll)
        dateScroll.translatesAutoresizingMaskIntoConstraints = false
        dateStack.axis = .horizontal
        dateStack.spacing = 8
        dateScroll.addSubview(dateStack)
        pager.dataSource = self
        pager.delegate = self
        addChild(pager)
        let pagerView: UIView = pager.view
        for child in [pagerView, dateContainer] { child.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(child) }
        dateStack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            dateContainer.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 4),
            dateContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            dateContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            dateScroll.topAnchor.constraint(equalTo: dateContainer.contentView.topAnchor),
            dateScroll.bottomAnchor.constraint(equalTo: dateContainer.contentView.bottomAnchor),
            dateScroll.leadingAnchor.constraint(equalTo: dateContainer.contentView.leadingAnchor),
            dateScroll.trailingAnchor.constraint(equalTo: dateContainer.contentView.trailingAnchor),
            dateScroll.heightAnchor.constraint(equalTo: dateStack.heightAnchor, constant: 8),
            dateStack.topAnchor.constraint(equalTo: dateScroll.contentLayoutGuide.topAnchor, constant: 4),
            dateStack.bottomAnchor.constraint(equalTo: dateScroll.contentLayoutGuide.bottomAnchor, constant: -4),
            dateStack.leadingAnchor.constraint(equalTo: dateScroll.contentLayoutGuide.leadingAnchor, constant: 16),
            dateStack.trailingAnchor.constraint(equalTo: dateScroll.contentLayoutGuide.trailingAnchor, constant: -16),
            pager.view.topAnchor.constraint(equalTo: view.topAnchor), pager.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            pager.view.leadingAnchor.constraint(equalTo: view.leadingAnchor), pager.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        pager.didMove(toParent: self)
        status.numberOfLines = 0
        status.font = .preferredFont(forTextStyle: .body)
        status.adjustsFontForContentSizeCategory = true
        status.textColor = .secondaryLabel
        status.textAlignment = .center
        retry.configuration?.title = String(localized: "Retry")
        retry.addAction(UIAction { [weak self] _ in self?.refresh() }, for: .primaryActionTriggered)
        let message = UIStackView(arrangedSubviews: [spinner, status, retry])
        message.axis = .vertical
        message.spacing = 16
        message.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(message)
        NSLayoutConstraint.activate([
            message.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            message.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 32),
            message.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -32),
        ])
        self.message = message
    }

    @objc private func refresh() {
        guard !token.isEmpty, viewIfLoaded?.window != nil || !loaded else { return }
        loaded = true
        loading?.cancel()
        if share == nil {
            status.text = String(localized: "Loading itinerary…")
            retry.isHidden = true
            spinner.startAnimating()
        }
        loading = Task { [weak self, baseURL, token] in
            do {
                var request = URLRequest(url: baseURL.appending(path: "s/\(token)/data"), cachePolicy: .reloadIgnoringLocalCacheData)
                request.timeoutInterval = 20
                let (data, response) = try await URLSession.shared.data(for: request)
                guard !Task.isCancelled else { return }
                guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                    self?.fail(String(localized: "This share is unavailable.")); return
                }
                self?.apply(try JSONDecoder().decode(JourneyShare.self, from: data))
            } catch {
                guard !Task.isCancelled else { return }
                self?.fail(String(localized: "Couldn't load the itinerary. Check your connection and try again."))
            }
        }
    }

    private func fail(_ text: String) {
        share = nil
        pages.values.forEach { $0.stopLoading() }
        setContentScrollView(nil, for: .top)
        dateEdge.scrollView = nil
        pages.removeAll(); dates = []; days = []
        pager.setViewControllers([UIViewController()], direction: .forward, animated: false)
        pager.view.isHidden = true; dateContainer.isHidden = true
        message?.isHidden = false
        spinner.stopAnimating(); retry.isHidden = false; status.text = text
        title = String(localized: "Shared Itinerary")
        navigationItem.rightBarButtonItem?.isEnabled = false
        if presentedViewController != nil { dismiss(animated: false) }
    }

    private func apply(_ share: JourneyShare) {
        let previous = dates.indices.contains(selected) ? dates[selected] : nil
        self.share = share
        days = share.days
        dates = share.date.map { [$0] } ?? [nil] + days.map { Optional($0.date) }
        selected = dates.firstIndex(of: previous) ?? 0
        pages.values.forEach { $0.stopLoading() }
        pages = pages.filter { dates.contains($0.value.date) }
        for page in pages.values { page.update(days: days, range: range(share)) }
        title = share.name
        message?.isHidden = true
        spinner.stopAnimating()
        dateContainer.isHidden = false; pager.view.isHidden = false
        navigationItem.rightBarButtonItem?.isEnabled = true
        pager.setViewControllers([page(at: selected)], direction: .forward, animated: false)
        rebuildDates()
    }

    private func range(_ share: JourneyShare) -> String {
        [share.startsOn, share.endsOn].compactMap { $0 }.map(JourneySharePageController.dateLabel).joined(separator: " – ")
    }

    private func page(at index: Int) -> JourneySharePageController {
        let date = dates[index], key = date ?? "overview"
        if let page = pages[key] { return page }
        let page = JourneySharePageController(date: date, days: days, range: share.map(range) ?? "")
        page.canSelectItem = { [weak self] in self?.transitioning == false }
        page.onDay = { [weak self] date in
            guard let self, let index = dates.firstIndex(of: date) else { return }
            select(index)
        }
        if !token.isEmpty { page.onRefresh = { [weak self] in self?.refresh() } }
        page.topOverlayHeight = dateScroll.bounds.height + 8
        pages[key] = page
        return page
    }

    private func rebuildDates() {
        dateStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (index, date) in dates.enumerated() {
            var config: UIButton.Configuration = index == selected ? .prominentGlass() : .glass()
            config.title = date.flatMap { value in days.firstIndex { $0.date == value }.map { String(localized: "Day \($0 + 1)") } }
                ?? String(localized: "Itinerary Overview")
            config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
                var attributes = attributes
                attributes.font = .preferredFont(forTextStyle: .subheadline)
                return attributes
            }
            config.titleAlignment = .center
            config.baseForegroundColor = index == selected ? .white : .label
            config.baseBackgroundColor = .tintColor
            config.cornerStyle = .capsule
            config.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12)
            let button = UIButton(configuration: config)
            button.accessibilityIdentifier = "shared-journey-tab-\(date ?? "overview")"
            button.accessibilityTraits = index == selected ? [.button, .selected] : .button
            button.addAction(UIAction { [weak self] _ in self?.select(index) }, for: .primaryActionTriggered)
            dateStack.addArrangedSubview(button)
        }
        view.layoutIfNeeded()
        for page in pages.values { page.topOverlayHeight = dateScroll.bounds.height + 8 }
        if dates.indices.contains(selected) {
            let scrollView = page(at: selected).itineraryScrollView
            setContentScrollView(scrollView, for: .top)
            dateEdge.scrollView = scrollView
        }
        if dateStack.arrangedSubviews.indices.contains(selected) {
            dateScroll.scrollRectToVisible(dateStack.convert(dateStack.arrangedSubviews[selected].frame, to: dateScroll).insetBy(dx: -16, dy: 0), animated: true)
        }
    }

    private func select(_ index: Int) {
        guard !transitioning, index != selected else { return }
        let direction: UIPageViewController.NavigationDirection = index > selected ? .forward : .reverse
        transitioning = true
        pager.setViewControllers([page(at: index)], direction: direction, animated: !UIAccessibility.isReduceMotionEnabled) { [weak self] _ in
            self?.transitioning = false
        }
        selected = index
        rebuildDates()
    }
}

extension JourneyShareViewController: UIPageViewControllerDataSource, UIPageViewControllerDelegate {
    func pageViewController(_ pageViewController: UIPageViewController, viewControllerBefore viewController: UIViewController) -> UIViewController? {
        guard let current = viewController as? JourneySharePageController, let index = dates.firstIndex(of: current.date), index > 0 else { return nil }
        return page(at: index - 1)
    }

    func pageViewController(_ pageViewController: UIPageViewController, viewControllerAfter viewController: UIViewController) -> UIViewController? {
        guard let current = viewController as? JourneySharePageController, let index = dates.firstIndex(of: current.date), index + 1 < dates.count else { return nil }
        return page(at: index + 1)
    }

    func pageViewController(_ pageViewController: UIPageViewController, willTransitionTo pendingViewControllers: [UIViewController]) { transitioning = true }

    func pageViewController(_ pageViewController: UIPageViewController, didFinishAnimating finished: Bool, previousViewControllers: [UIViewController], transitionCompleted completed: Bool) {
        DispatchQueue.main.async { [weak self] in self?.transitioning = false }
        guard completed, let page = pageViewController.viewControllers?.first as? JourneySharePageController,
              let index = dates.firstIndex(of: page.date) else { return }
        selected = index
        rebuildDates()
    }
}
