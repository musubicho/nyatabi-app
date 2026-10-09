import LedgerDomain
import MapKit
import XCTest
@testable import Nyatabi

@MainActor
final class ComposerPlacesTests: XCTestCase {
    private let link = "https://maps.apple.com/place?name=Tokyo%20Station&coordinate=35.6812,139.7671"

    private func waitForImports(_ composer: ChatComposerView) async throws {
        for _ in 0..<100 {
            if !composer.isLoadingPlaces { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Place import did not finish")
    }

    func testPastingMapsLinkCreatesAnAttachmentAndKeepsOtherText() async throws {
        let composer = ChatComposerView()
        composer.text = "Start: "
        composer.input.selectedRange = NSRange(location: 7, length: 0)
        XCTAssertTrue(composer.placesPicker.paste([], text: "🌸 \(link) end"))
        XCTAssertTrue(composer.isLoadingPlaces)
        try await waitForImports(composer)
        XCTAssertEqual(composer.text, "Start: 🌸 end")
        XCTAssertEqual(composer.agentPlaces.map(\.name), ["Tokyo Station"])
        XCTAssertEqual(composer.agentPlaces.first?.latitude, 35.6812)
    }

    func testRemovedLinkTakesOneNeighbouringSpaceWithIt() {
        func strip(_ text: String, _ link: String) -> String {
            let ns = text as NSString
            return ns.replacingCharacters(in: ComposerPlaces.absorbingOneSpace(ns.range(of: link), in: ns), with: "")
        }
        XCTAssertEqual(strip("Compare L and M tomorrow.", "L"), "Compare and M tomorrow.")
        XCTAssertEqual(strip("L first", "L"), "first")
        XCTAssertEqual(strip("see L.", "L"), "see.")
        XCTAssertEqual(strip("a\nL\nb", "L"), "a\n\nb")
        XCTAssertEqual(strip("xLy", "L"), "xy")
    }

    func testCancellingAnImportKeepsThePastedLink() async throws {
        let composer = ChatComposerView()
        XCTAssertTrue(composer.placesPicker.paste([], text: link))
        composer.removeAttachment(try XCTUnwrap(composer.attachments.first?.id))
        try await waitForImports(composer)
        await Task.yield()
        XCTAssertTrue(composer.attachments.isEmpty)
        XCTAssertEqual(composer.text, link)
    }

    func testEditingPastedTextBeforeResolutionCannotDeleteTheEditOrAddAGhostPlace() async throws {
        let composer = ChatComposerView()
        XCTAssertTrue(composer.placesPicker.paste([], text: link))
        composer.text = "Changed my mind"
        try await waitForImports(composer)
        XCTAssertTrue(composer.attachments.isEmpty)
        XCTAssertEqual(composer.text, "Changed my mind")
    }

    func testMultipleLinksKeepTheirOrderAndDeduplicateAgainstExistingPlaces() async throws {
        let composer = ChatComposerView()
        composer.addAttachment(ComposerAttachment(content: .place(Candidate(name: "Tokyo Station", latitude: 35.6812, longitude: 139.7671))))
        let park = "https://maps.apple.com/place?name=Ueno%20Park&coordinate=35.7148,139.7730"
        XCTAssertTrue(composer.placesPicker.paste([], text: "\(link)\n\(park)"))
        try await waitForImports(composer)
        XCTAssertEqual(composer.agentPlaces.map(\.name), ["Tokyo Station", "Ueno Park"])
        XCTAssertEqual(composer.text, "\n")
    }

    func testFullComposerKeepsTheLinkAsText() {
        let composer = ChatComposerView()
        for index in 0..<ChatComposerView.attachmentLimit {
            composer.addAttachment(ComposerAttachment(content: .place(Candidate(name: "\(index)", latitude: Double(index), longitude: 139))))
        }
        XCTAssertTrue(composer.placesPicker.paste([], text: link))
        XCTAssertEqual(composer.text, link)
        XCTAssertFalse(composer.isLoadingPlaces)
        XCTAssertEqual(composer.agentPlaces.count, ChatComposerView.attachmentLimit)
    }

    func testNativeMapItemProviderImportsNameAndCoordinates() async throws {
        let composer = ChatComposerView()
        let item = MKMapItem(location: CLLocation(latitude: -33.86, longitude: 151.2), address: nil)
        item.name = "Synthetic Sydney point"
        XCTAssertTrue(composer.placesPicker.paste([NSItemProvider(object: item)], text: nil))
        try await waitForImports(composer)
        XCTAssertEqual(composer.agentPlaces.first?.name, item.name)
        XCTAssertEqual(composer.agentPlaces.first?.latitude, -33.86)
        XCTAssertEqual(composer.agentPlaces.first?.longitude, 151.2)
    }

    func testURLProvidersImportMapsAndKeepOrdinaryLinksAsText() async throws {
        let maps = ChatComposerView()
        XCTAssertTrue(maps.placesPicker.paste([NSItemProvider(object: try XCTUnwrap(NSURL(string: link)))], text: nil))
        try await waitForImports(maps)
        XCTAssertEqual(maps.agentPlaces.first?.name, "Tokyo Station")
        let ordinary = ChatComposerView()
        XCTAssertTrue(ordinary.placesPicker.paste([NSItemProvider(object: try XCTUnwrap(NSURL(string: "https://example.com/trip")))], text: nil))
        try await waitForImports(ordinary)
        XCTAssertEqual(ordinary.text, "https://example.com/trip")
        XCTAssertTrue(ordinary.attachments.isEmpty)
    }

    func testEditingAPhotoOnlyTurnCanSendTheRetainedPhotoWithoutText() throws {
        let composer = ChatComposerView()
        composer.retainedPhotoCount = 1
        var sent: String?
        composer.onSend = { sent = $0 }
        func buttons(in view: UIView) -> [UIButton] {
            (view as? UIButton).map { [$0] } ?? view.subviews.flatMap(buttons)
        }
        let send = try XCTUnwrap(buttons(in: composer).first { $0.accessibilityLabel == "Send to Musubi" })
        XCTAssertTrue(send.isEnabled)
        send.sendActions(for: .primaryActionTriggered)
        XCTAssertEqual(sent, "")
    }

    func testConversionParticipatesInSystemUndoAndRedo() async throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let controller = UIViewController()
        window.rootViewController = controller
        let composer = ChatComposerView(frame: CGRect(x: 0, y: 500, width: 390, height: 100))
        controller.view.addSubview(composer)
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        composer.focusInput(true)
        XCTAssertTrue(composer.placesPicker.paste([], text: link))
        try await waitForImports(composer)
        let undo = try XCTUnwrap(composer.input.undoManager)
        XCTAssertTrue(undo.canUndo)
        undo.undo()
        XCTAssertTrue(composer.agentPlaces.isEmpty)
        XCTAssertEqual(composer.text, link)
        undo.redo()
        XCTAssertEqual(composer.agentPlaces.map(\.name), ["Tokyo Station"])
        XCTAssertTrue(composer.text.isEmpty)
    }
}
