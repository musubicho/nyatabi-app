import LedgerPersistence
import UIKit
import XCTest
@testable import Nyatabi

@MainActor
final class MediaViewerTests: XCTestCase {
    private func image(_ size: CGSize, color: UIColor = .systemRed) -> UIImage {
        UIGraphicsImageRenderer(size: size, format: { let format = UIGraphicsImageRendererFormat(); format.scale = 1; return format }()).image { context in
            color.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
    }

    private func item(_ id: String, load: @escaping MediaImageSource.Loader = { _ in nil }) -> MediaItem {
        MediaItem(id: id, content: .image(MediaImageSource(load: load)))
    }

    func testStartingIndexIsClampedToTheItems() {
        let viewer = MediaViewerController(items: [item("a"), item("b"), item("c")], index: 7)
        XCTAssertEqual(viewer.index, 2)
        XCTAssertEqual(MediaViewerController(items: [item("a")], index: -3).index, 0)
    }

    func testCounterReadsPositionOfTotalAndHidesForOneItem() {
        XCTAssertEqual(MediaViewerController.counterText(index: 2, count: 12), "3 / 12")
        XCTAssertNil(MediaViewerController.counterText(index: 0, count: 1))
    }

    func testSwipeDownFinishesPastAThirdOfTheScreenOrOnAFling() {
        XCTAssertFalse(MediaDismiss.shouldFinish(translation: 120, velocity: 200, height: 800))
        XCTAssertTrue(MediaDismiss.shouldFinish(translation: 300, velocity: 0, height: 800))
        XCTAssertTrue(MediaDismiss.shouldFinish(translation: 60, velocity: 1400, height: 800))
        XCTAssertFalse(MediaDismiss.shouldFinish(translation: -300, velocity: 0, height: 800))
        XCTAssertEqual(MediaDismiss.backgroundAlpha(translation: 0, height: 800), 1, accuracy: 0.001)
        XCTAssertEqual(MediaDismiss.backgroundAlpha(translation: 400, height: 800), 0.2, accuracy: 0.05)
    }

    func testThumbHashBecomesAPlaceholderInTheSameOrientation() throws {
        let original = try XCTUnwrap(image(CGSize(width: 600, height: 1200)).jpegData(compressionQuality: 0.8))
        let hash = try XCTUnwrap(ImageVariants.make(original: original)?.thumbhash)
        let placeholder = try XCTUnwrap(ThumbHashImage.image(hash))
        XCTAssertLessThan(placeholder.size.width, placeholder.size.height)
        XCTAssertNil(ThumbHashImage.image("not base64 !!"))
    }

    func testImagePageShowsThePlaceholderThenTheLoadedImage() async throws {
        let full = image(CGSize(width: 80, height: 60), color: .systemBlue)
        let thumbnail = image(CGSize(width: 40, height: 30))
        let page = MediaImagePage(source: MediaImageSource(thumbnail: thumbnail, load: { progress in
            progress(0.5)
            return full
        }))
        XCTAssertEqual(page.state, .placeholder)
        XCTAssertTrue(page.displayedImage === thumbnail)
        await page.loadFull()
        XCTAssertEqual(page.state, .loaded)
        XCTAssertTrue(page.displayedImage === full)
    }

    func testImagePageOffersRetryWhenTheOriginalCannotBeLoaded() async {
        var attempts = 0
        let page = MediaImagePage(source: MediaImageSource(load: { _ in
            attempts += 1
            return attempts > 1 ? UIImage() : nil
        }))
        await page.loadFull()
        XCTAssertEqual(page.state, .failed)
        await page.loadFull()
        XCTAssertEqual(page.state, .loaded)
        XCTAssertEqual(attempts, 2)
    }

    func testMoreMenuOffersSavingOnceTheOriginalHasLoaded() async throws {
        let full = image(CGSize(width: 80, height: 60))
        let viewer = MediaViewerController(items: [item("a", load: { _ in full })], index: 0)
        viewer.loadViewIfNeeded()
        XCTAssertTrue(viewer.more.isHidden)
        await viewer.currentImagePage?.loadFull()
        XCTAssertFalse(viewer.more.isHidden)
        XCTAssertEqual(viewer.more.menu?.children.first?.title, String(localized: "Save to Photos"))
    }

    func testStripThumbnailsFillTheirTileWhateverTheShape() throws {
        let wide = try XCTUnwrap(image(CGSize(width: 1600, height: 300)).jpegData(compressionQuality: 0.8))
        let hash = try XCTUnwrap(ImageVariants.make(original: wide)?.thumbhash)
        let items = (0..<3).map { MediaItem(id: "\($0)", content: .image(MediaImageSource(thumbhash: hash, load: { _ in nil }))) }
        let viewer = MediaViewerController(items: items, index: 0)
        viewer.view.frame = CGRect(x: 0, y: 0, width: 400, height: 800)
        viewer.view.layoutIfNeeded()
        let tile = try XCTUnwrap(viewer.stripStack.arrangedSubviews.last as? UIButton)
        tile.layoutIfNeeded()
        XCTAssertEqual(try XCTUnwrap(tile.imageView).frame.size, tile.bounds.size)
    }

    func testALongReceiptScrolledDownScrollsBackInsteadOfClosing() {
        let page = MediaImagePage(source: .ready(image(CGSize(width: 100, height: 400))))
        page.frame = CGRect(x: 0, y: 0, width: 400, height: 800)
        page.layoutIfNeeded()
        XCTAssertTrue(page.allowsDismissPan)
        page.contentOffset.y = 400
        XCTAssertFalse(page.allowsDismissPan)
    }

    func testOriginalsFarFromTheCurrentPageAreReleasedAndTheStripIsKept() async throws {
        let thumbnail = image(CGSize(width: 40, height: 30))
        let items = (0..<4).map { offset in
            MediaItem(id: "\(offset)", content: .image(MediaImageSource(thumbnail: thumbnail, load: { [unowned self] _ in image(CGSize(width: 80, height: 60)) })))
        }
        let viewer = MediaViewerController(items: items, index: 0)
        viewer.loadViewIfNeeded()
        let first = try XCTUnwrap(viewer.pages.first as? MediaImagePage)
        await first.loadFull()
        XCTAssertEqual(first.state, .loaded)
        let tiles = viewer.stripStack.arrangedSubviews
        viewer.show(index: 3, animated: false)
        XCTAssertEqual(first.state, .placeholder)
        XCTAssertTrue(first.displayedImage === thumbnail)
        XCTAssertEqual(viewer.stripStack.arrangedSubviews.map(ObjectIdentifier.init), tiles.map(ObjectIdentifier.init))
    }

    func testPDFOffersSharing() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "media-test.pdf")
        try UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 100, height: 100)).writePDF(to: url) { $0.beginPage() }
        let viewer = MediaViewerController(items: [MediaItem(id: "pdf", content: .pdf(url))], index: 0)
        viewer.loadViewIfNeeded()
        XCTAssertEqual(viewer.more.menu?.children.map(\.title), [String(localized: "Share…")])
    }
}
