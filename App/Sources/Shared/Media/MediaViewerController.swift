import SwiftUI
import UIKit

final class MediaViewerController: UIViewController, UIScrollViewDelegate {
    private(set) var items: [MediaItem]
    private(set) var index: Int
    var sourceView: ((MediaItem) -> UIView?)?
    var menu: ((MediaItem, UIImage?) -> [UIMenuElement])?
    var primaryAction: (title: String, handler: (MediaItem) -> Void)?
    var onClose: (() -> Void)?

    let backdrop = UIView()
    let pager = UIScrollView()
    private(set) var pages: [UIView] = []
    let close = UIButton(configuration: .glass())
    let more = UIButton(configuration: .glass())
    let header = UIHostingController(rootView: MediaHeaderView(header: nil))
    let caption = UILabel()
    let strip = UIScrollView()
    let stripStack = UIStackView()
    let counter = UILabel()
    var primary: UIButton?
    var chromeVisible = true
    var didAnimateIn = false
    private var laidOutSize = CGSize.zero

    init(items: [MediaItem], index: Int) {
        self.items = items
        self.index = min(max(index, 0), max(items.count - 1, 0))
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .overFullScreen
        modalPresentationCapturesStatusBarAppearance = true
        overrideUserInterfaceStyle = .dark
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    static func images(_ images: [UIImage], index: Int = 0, label: String = String(localized: "Photo")) -> MediaViewerController {
        MediaViewerController(items: images.enumerated().map { MediaItem(id: "\($0.offset)", label: label, content: .image(.ready($0.element))) }, index: index)
    }

    func present(from presenter: UIViewController) {
        presenter.present(self, animated: false)
    }

    static func counterText(index: Int, count: Int) -> String? {
        count > 1 ? "\(index + 1) / \(count)" : nil
    }

    var currentItem: MediaItem? { items.indices.contains(index) ? items[index] : nil }
    var currentImagePage: MediaImagePage? { pages.indices.contains(index) ? pages[index] as? MediaImagePage : nil }

    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        view.accessibilityViewIsModal = true
        backdrop.backgroundColor = UIColor(white: 0.04, alpha: 1)
        view.addSubview(backdrop)
        pager.isPagingEnabled = true
        pager.showsHorizontalScrollIndicator = false
        pager.contentInsetAdjustmentBehavior = .never
        pager.delegate = self
        pager.accessibilityIdentifier = "media-viewer-pager"
        view.addSubview(pager)
        pages = items.map(makePage)
        pages.forEach(pager.addSubview)
        configureChrome()
        configureDismiss()
        update()
    }

    private func makePage(_ item: MediaItem) -> UIView {
        switch item.content {
        case let .image(source):
            let page = MediaImagePage(source: source)
            page.photo.accessibilityLabel = item.label
            page.onTap = { [weak self] in self?.toggleChrome() }
            page.onLoaded = { [weak self, weak page] in
                guard let self, let page, page === currentImagePage else { return }
                updateMenu()
            }
            return page
        case let .pdf(url):
            return MediaPDFPage(url: url)
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        backdrop.frame = view.bounds
        pager.frame = view.bounds
        layoutChrome()
        guard laidOutSize != pager.bounds.size else { return }
        laidOutSize = pager.bounds.size
        for (offset, page) in pages.enumerated() {
            page.frame = CGRect(x: CGFloat(offset) * pager.bounds.width, y: 0, width: pager.bounds.width, height: pager.bounds.height)
        }
        pager.contentSize = CGSize(width: pager.bounds.width * CGFloat(pages.count), height: pager.bounds.height)
        pager.contentOffset.x = CGFloat(index) * pager.bounds.width
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        didAnimateIn = true
        loadCurrent()
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { settlePage() }
    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) { settlePage() }

    override func accessibilityPerformEscape() -> Bool {
        closeViewer()
        return true
    }

    func show(index next: Int, animated: Bool) {
        guard items.indices.contains(next) else { return }
        index = next
        pager.setContentOffset(CGPoint(x: CGFloat(next) * pager.bounds.width, y: 0), animated: animated && !UIAccessibility.isReduceMotionEnabled)
        update()
        loadCurrent()
    }

    private func settlePage() {
        guard pager.bounds.width > 0 else { return }
        index = min(max(Int((pager.contentOffset.x / pager.bounds.width).rounded()), 0), max(items.count - 1, 0))
        update()
        loadCurrent()
    }

    private func loadCurrent() {
        guard let page = currentImagePage, page.state == .placeholder else { return }
        Task { await page.loadFull() }
    }

    func update() {
        guard isViewLoaded else { return }
        header.rootView = MediaHeaderView(header: currentItem?.header)
        caption.text = currentItem?.caption
        caption.isHidden = currentItem?.caption?.isEmpty ?? true
        counter.text = Self.counterText(index: index, count: items.count)
        counter.isHidden = counter.text == nil
        for (offset, page) in pages.enumerated() {
            page.accessibilityElementsHidden = offset != index
            if abs(offset - index) > 1 { (page as? MediaImagePage)?.release() }
        }
        updateStrip()
        updateMenu()
        view.setNeedsLayout()
    }

    func closeViewer(then completion: (() -> Void)? = nil) {
        animateOut(then: completion)
    }
}

struct MediaHeaderView: View {
    let header: MediaHeader?

    var body: some View {
        if let header {
            HStack(spacing: 10) {
                switch header.leading {
                case let .person(name, avatar):
                    AvatarView(name: name, avatar: avatar, size: 32)
                case let .symbol(symbol, color):
                    MusubiIcon(symbol: symbol)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Color(uiColor: color))
                        .frame(width: 32, height: 32)
                        .background(Color(uiColor: color).opacity(0.2), in: RoundedRectangle(cornerRadius: Spacing.s, style: .continuous))
                }
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: header.title).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                    if let subtitle = header.subtitle {
                        Text(verbatim: subtitle).font(.caption).foregroundStyle(Color(white: 0.71))
                    }
                }
                .lineLimit(1)
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
        }
    }
}
