import PDFKit
import UIKit

final class MediaPDFPage: UIView {
    let document = PDFView()
    private let pageLabel = UILabel()
    private var observer: NSObjectProtocol?

    init(url: URL) {
        super.init(frame: .zero)
        document.document = PDFDocument(url: url)
        document.displayMode = .singlePageContinuous
        document.displayDirection = .vertical
        document.autoScales = true
        document.backgroundColor = UIColor(white: 0.1, alpha: 1)
        document.pageShadowsEnabled = false
        addSubview(document)
        pageLabel.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        pageLabel.textColor = .white
        pageLabel.textAlignment = .center
        pageLabel.backgroundColor = UIColor(white: 0, alpha: 0.55)
        pageLabel.layer.cornerRadius = 14
        pageLabel.clipsToBounds = true
        addSubview(pageLabel)
        observer = NotificationCenter.default.addObserver(forName: .PDFViewPageChanged, object: document, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.updatePage() }
        }
        updatePage()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    isolated deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let top = safeAreaInsets.top + 60
        document.frame = CGRect(x: 0, y: top, width: bounds.width, height: bounds.height - top)
        pageLabel.sizeToFit()
        let width = pageLabel.bounds.width + 24
        pageLabel.frame = CGRect(x: bounds.width - width - Spacing.l, y: top + Spacing.l, width: width, height: 28)
    }

    private func updatePage() {
        guard let pdf = document.document, let page = document.currentPage else { return pageLabel.isHidden = true }
        pageLabel.text = MediaViewerController.counterText(index: pdf.index(for: page), count: pdf.pageCount)
        pageLabel.isHidden = pageLabel.text == nil
        setNeedsLayout()
    }
}
