#if DEBUG
import AVFoundation
import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence
import UIKit

extension PromoScene {
    static let imageScenes: [PromoScene] = [ep1Book, ep2Snap, ep4Share]

    static let ep1Book = PromoScene(id: "ep1-book", stage: .upcoming, beat: 6, screen: .trip(.travel)) { director in
        let chat = PromoChat.begin(director)
        guard let ledger = director.require(director.top as? LedgerViewController, "the trip screen is not on top"),
              let screenshot = director.require(PromoMedia.image(PromoFlight.screenshot), "\(PromoFlight.screenshot) is missing"),
              let day = director.require(PromoSeed.tripDay(0, stage: .upcoming), "no date for Day 1") else { return }
        let composer = ledger.bottomBar
        director.tap(composer.attach, "attach") { composer.addAttachment(screenshot, capturedAt: Date()) }
        await director.wait(0.4)
        chat.photo = composer.agentImages.first?.data
        guard await chat.send("Add our flight", from: composer) != nil,
              let id = await chat.card("propose_booking", payload: PromoFlight.booking(day: day), chunk: 24),
              await chat.shown("Confirm") else { return }
        await director.wait(0.35)
        guard await chat.press("Confirm", "accept") else { return }
        director.mark("accepted")
        guard await chat.accepted(id) else { return }
        director.mark("receipt")
        await director.wait(0.5)
        guard await chat.press("Open", "open") else { return }
        guard await chat.until(seconds: 2, { director.top is LedgerViewController }) else { return director.fail("the Journey did not open") }
        director.mark("journey")
    } setup: { store, cast in
        let (plans, expenses) = try store.writer.read { db in
            let plans = try LedgerStore.fetchPlans(db, ledgerId: cast.trip.id).filter { $0.kind == .flight && $0.title.contains("NRT → KIX") }
            let expenses = try Expense.filter(Column("ledgerId") == cast.trip.id.description && Column("deletedAt") == nil).fetchAll(db)
                .filter { expense in expense.merchant.contains("NRT → KIX") || plans.contains { $0.id == expense.planId } }
            return (plans, expenses)
        }
        for expense in expenses { try store.deleteExpense(id: expense.id) }
        for plan in plans { try store.deletePlan(id: plan.id) }
    }

    static let ep2Snap = PromoScene(id: "ep2-snap", stage: .inProgress, beat: 6, screen: .trip(.travel)) { director in
        guard let ledger = director.require(director.top as? LedgerViewController, "the trip screen is not on top"),
              let photo = director.require(PromoMedia.data(PromoRamen.photo), "\(PromoRamen.photo) is missing"),
              let image = director.require(UIImage(data: photo), "\(PromoRamen.photo) is not an image") else { return }
        PromoMedia.cameraSample = CaptureCameraViewController.Sample(state: .ready(hasFlash: true)) {
            CapturedPhoto(image: image, original: photo, capturedAt: Date())
        }
        PromoMedia.reads(PromoRamen.payload, after: 1.3)
        director.tap(ledger.bottomBar.attach, "camera") { ledger.scanReceipt(source: .camera) }
        guard let camera = director.require(await director.presented(CaptureCameraViewController.self), "the camera did not open") else { return }
        let feed = PromoViewfinder.show(image, in: camera)
        await director.wait(1.4)
        guard let shutter = director.require(camera.view.descendant(UIButton.self, id: "capture.shutter"), "no shutter button") else { return }
        feed?.flash()
        director.tap(shutter, "shutter")
        director.mark("snapped")
        await director.wait(0.45)
        guard let done = director.require(await director.visible(UIButton.self, id: "capture.done", in: camera.view), "no Done button after the shot") else { return }
        director.tap(done, "done")
        await PromoReceiptScreen(director: director).record()
    }

    static let ep4Share = PromoScene(id: "ep4-share", stage: .inProgress, beat: 5, screen: .daily) { director in
        guard let ledger = director.require(director.top as? LedgerViewController, "the Home ledger is not on top"),
              let home = director.require(director.navigation.viewControllers.first as? HomeViewController, "no home screen under the ledger"),
              let inbox = director.require(PromoMedia.share(PromoBill.screenshot, to: director.cast.home), "\(PromoBill.screenshot) is missing") else { return }
        PromoMedia.reads(PromoBill.payload, after: 1.3)
        let imported = await ShareImport.importNext(in: inbox, store: director.store, fallback: director.cast.home, resolver: LiveShareResolver()) { _ in }
        guard let imported = director.require(imported, "the shared bill was not imported") else { return }
        director.mark("shared")
        if case .receipt(let receiptId, _) = imported.landing { PromoMedia.startReading(receiptId) }
        guard home.openShared(imported, from: ledger) else { return director.fail("the shared bill did not open") }
        await PromoReceiptScreen(director: director).record()
    }
}

enum PromoFlight {
    static let screenshot = "flight-confirmation.png"

    static func booking(day: String) -> String {
        #"{"booking":{"kind":"flight","title":"Skyline Air · NRT → KIX","startDate":""# + day + #"","startTime":"09:20","endDate":""# + day
            + #"","endTime":"10:55","timeZone":"Asia/Tokyo","confirmation":"K7QM2D"},"payment":{"merchant":"Skyline Air · NRT → KIX ×3","amount":"18900","currency":"JPY","payer":"Innei","category":"flights"}}"#
    }
}

enum PromoRamen {
    static let photo = "ramen-receipt.jpg"
    static let payload = #"""
        {"merchant":"Menya Kuromame","amount":"3200","currency":"JPY","payer":"Innei","category":"food","items":[{"name":"Shoyu Ramen","amount":"1100","consumers":["Innei"]},{"name":"Gyoza","amount":"700","consumers":["Sam"]},{"name":"Tonkotsu Ramen","amount":"1400","consumers":["Alex"]}]}
        """#
}

enum PromoBill {
    static let screenshot = "electricity-bill.png"
    static let payload = #"{"merchant":"Electricity","amount":"86","currency":"USD","payer":"Innei","category":"utilities","note":"Brightgrid Energy · Sep 1 – Sep 30"}"#
}

@MainActor
struct PromoReceiptScreen {
    let director: PromoDirector

    func record() async {
        guard await director.until(seconds: 4, { director.top is ReceiptResultViewController }), let page = director.top?.view else {
            return director.fail("the receipt screen did not open")
        }
        guard let accept = await director.visible(UIButton.self, id: "receipt-accept", in: page, within: 6) else {
            return director.fail("no Record button on the receipt")
        }
        await director.wait(0.9)
        director.mark("card-shown")
        await director.wait(0.4)
        director.tap(accept, "confirm")
        director.mark("confirmed")
        guard await director.visible(UIButton.self, id: "receipt-open-expense", in: page, within: 3) != nil else {
            return director.fail("the receipt was not recorded")
        }
        director.mark("receipt")
    }
}

@MainActor
final class PromoViewfinder {
    private let image: UIImageView
    private let shine = UIView()

    private init(image: UIImage, in finder: UIView) {
        self.image = UIImageView(image: image)
        self.image.contentMode = .scaleAspectFill
        self.image.frame = finder.bounds
        self.image.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        shine.frame = finder.bounds
        shine.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        shine.backgroundColor = .white
        shine.alpha = 0
        finder.addSubview(self.image)
        finder.addSubview(shine)
        self.image.transform = CGAffineTransform(scaleX: 1.12, y: 1.12).translatedBy(x: 6, y: 14)
        UIView.animate(withDuration: 2.2, delay: 0, options: [.curveEaseOut]) {
            self.image.transform = CGAffineTransform(scaleX: 1.04, y: 1.04)
        }
    }

    static func show(_ image: UIImage, in camera: CaptureCameraViewController) -> PromoViewfinder? {
        camera.loadViewIfNeeded()
        let finder = camera.view.subviews.first { $0.layer.sublayers?.contains { $0 is AVCaptureVideoPreviewLayer } == true }
        return finder.map { PromoViewfinder(image: image, in: $0) }
    }

    func flash() {
        shine.alpha = 0.85
        UIView.animate(withDuration: 0.3, delay: 0.05, options: [.curveEaseOut]) { self.shine.alpha = 0 }
    }
}

extension PromoDirector {
    func until(seconds: TimeInterval, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition() {
            guard Date() < deadline else { return false }
            await wait(0.03)
        }
        return true
    }

    func presented<Controller: UIViewController>(_ type: Controller.Type, within seconds: TimeInterval = 2) async -> Controller? {
        let found = { self.navigation.presentedViewController as? Controller }
        guard await until(seconds: seconds, { found() != nil }) else { return nil }
        return found()
    }

    func visible<View: UIView>(_ type: View.Type, id: String, in root: UIView, within seconds: TimeInterval = 2) async -> View? {
        let found = { root.descendant(type, id: id).flatMap { $0.isOnScreen ? $0 : nil } }
        guard await until(seconds: seconds, { found() != nil }) else { return nil }
        return found()
    }
}

extension UIView {
    func descendant<View: UIView>(_ type: View.Type, id: String) -> View? {
        for subview in subviews {
            if let match = subview as? View, match.accessibilityIdentifier == id { return match }
            if let match = subview.descendant(type, id: id) { return match }
        }
        return nil
    }

    var isOnScreen: Bool {
        window != nil && (self as? UIControl)?.isEnabled != false
            && sequence(first: self as UIView, next: \.superview).allSatisfy { !$0.isHidden && $0.alpha > 0.5 }
    }
}
#endif
