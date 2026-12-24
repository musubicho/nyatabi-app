import ImageIO
import UIKit
import UniformTypeIdentifiers
import XCTest
@testable import Nyatabi

@MainActor
final class ComposerPhotoPasteTests: XCTestCase {
    private var pasteboard: UIPasteboard!
    private let paste = #selector(UIResponderStandardEditActions.paste(_:))

    override func setUp() {
        super.setUp()
        pasteboard = UIPasteboard.withUniqueName()
    }

    override func tearDown() {
        UIPasteboard.remove(withName: pasteboard.name)
        super.tearDown()
    }

    private func composer(_ actions: ((ChatComposerView) -> () -> [UIAction])? = nil) -> ChatComposerView {
        let composer = ChatComposerView()
        composer.attachmentActions = actions?(composer) ?? composer.attachmentMenuActions
        composer.input.pasteboard = pasteboard
        return composer
    }

    private func image(_ color: UIColor = .systemOrange) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 40, height: 60)).image { context in
            color.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 40, height: 60))
        }
    }

    private func photoDates(_ composer: ChatComposerView) -> [Date] {
        composer.attachments.compactMap { if case .photo(_, _, let date) = $0.content { date } else { nil } }
    }

    func testPastingAnImageAttachesItAsAPhoto() {
        let composer = composer()
        pasteboard.image = image()
        XCTAssertTrue(composer.input.canPerformAction(paste, withSender: nil))
        composer.input.paste(nil)
        XCTAssertEqual(composer.agentImages.count, 1)
        XCTAssertEqual(composer.text, "")
    }

    func testPastingSeveralImagesAttachesEachOne() {
        let composer = composer()
        pasteboard.images = [image(), image(.systemBlue)]
        composer.input.paste(nil)
        XCTAssertEqual(composer.agentImages.count, 2)
    }

    func testPastedPhotoKeepsItsCaptureDate() throws {
        let composer = composer()
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil))
        let exif = [kCGImagePropertyExifDateTimeOriginal as String: "2026:03:14 09:26:53"]
        CGImageDestinationAddImage(destination, try XCTUnwrap(image().cgImage), [kCGImagePropertyExifDictionary: exif] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        pasteboard.setData(data as Data, forPasteboardType: UTType.jpeg.identifier)
        composer.input.paste(nil)
        let expected = try XCTUnwrap(ReceiptPhotoMetadata.captureDate([kCGImagePropertyExifDictionary as String: exif]))
        XCTAssertEqual(photoDates(composer), [expected])
    }

    func testPastingStopsAtTheAttachmentLimit() {
        let composer = composer()
        composer.attachmentLimit = 2
        pasteboard.images = [image(), image(.systemBlue), image(.systemGreen)]
        composer.input.paste(nil)
        XCTAssertEqual(composer.agentImages.count, 2)
    }

    func testComposerWithoutPhotoAttachmentsIgnoresPastedImages() {
        let composer = composer { composer in { [composer.placesPicker.action] } }
        pasteboard.image = image()
        XCTAssertFalse(composer.input.canPerformAction(paste, withSender: nil))
        composer.input.paste(nil)
        XCTAssertTrue(composer.attachments.isEmpty)
    }

    func testReadOnlyComposerIgnoresPastedImages() {
        let composer = composer()
        composer.showsAttachments = false
        pasteboard.image = image()
        composer.input.paste(nil)
        XCTAssertTrue(composer.attachments.isEmpty)
    }

    func testPastedMapsLinkStillBecomesAPlace() {
        let composer = composer()
        pasteboard.string = "https://maps.apple.com/place?name=Tokyo%20Station&coordinate=35.6812,139.7671"
        composer.input.paste(nil)
        XCTAssertTrue(composer.isLoadingPlaces || !composer.agentPlaces.isEmpty)
        XCTAssertTrue(composer.agentImages.isEmpty)
    }
}
