#if DEBUG
import Foundation
import LedgerPersistence
import UIKit

@MainActor
final class PromoDirector {
    static let timelineURL = URL.documentsDirectory.appending(path: "promo-timeline.json")
    private static var current: PromoDirector?

    let scene: PromoScene
    let cast: PromoCast
    let navigation: UINavigationController
    private var startedAt = Date()
    private var events: [PromoTimeline.Event] = []

    var store: LedgerStore { AppServices.store }
    var top: UIViewController? { navigation.topViewController }

    static func start(in navigation: UINavigationController) {
        guard let scene = PromoScene.launched else { return }
        try? FileManager.default.removeItem(at: timelineURL)
        let store = AppServices.store
        if let message = PromoSeed.failure.withLock({ $0 }) { return abort(scene, message) }
        guard let cast = try? PromoSeed.cast(store) else { return abort(scene, "the seed has no trip or home cast") }
        let director = PromoDirector(scene: scene, cast: cast, navigation: navigation)
        current = director
        Task { await director.run() }
    }

    private static func abort(_ scene: PromoScene, _ message: String) {
        print("promo: \(scene.id) failed: \(message)")
        PromoTimeline(scene: scene.id, startedAt: Date().timeIntervalSince1970, duration: 0,
                      events: [PromoTimeline.Event(t: 0, kind: .mark, x: 0, y: 0, label: "error: \(message)")]).write(to: timelineURL)
    }

    private init(scene: PromoScene, cast: PromoCast, navigation: UINavigationController) {
        self.scene = scene
        self.cast = cast
        self.navigation = navigation
    }

    private func run() async {
        if let window = navigation.view.window { PromoHeartbeat.shared.attach(to: window) }
        await scene.prepare?(self)
        if let controller = controller(for: scene.screen) { navigation.pushViewController(controller, animated: false) }
        await scene.warm?(self)
        let syncedAt = await flashSync()
        await wait(1.5)
        startedAt = Date()
        events.insert(PromoTimeline.Event(t: syncedAt.timeIntervalSince(startedAt), kind: .mark, x: 0, y: 0, label: "sync"), at: 0)
        await wait(1)
        await scene.script(self)
        let elapsed = Date().timeIntervalSince(startedAt)
        if elapsed < scene.duration { await wait(scene.duration - elapsed) }
        PromoTimeline(scene: scene.id, startedAt: startedAt.timeIntervalSince1970, duration: Date().timeIntervalSince(startedAt), events: events)
            .write(to: Self.timelineURL)
        Self.current = nil
    }

    private func flashSync() async -> Date {
        guard let window = navigation.view.window else { return Date() }
        let flash = UIView(frame: window.bounds)
        flash.backgroundColor = UIColor(red: 1, green: 0, blue: 1, alpha: 1)
        window.addSubview(flash)
        CATransaction.flush()
        let shownAt = Date()
        await wait(0.05)
        flash.removeFromSuperview()
        return shownAt
    }

    private func controller(for screen: PromoScreen) -> UIViewController? {
        switch screen {
        case .home:
            return nil
        case .trip(let view):
            TripView.remember(view, ledgerId: cast.trip.id)
            return LedgerViewController(ledger: cast.trip)
        case .daily:
            return LedgerViewController(ledger: cast.home)
        case .custom(let make):
            return make(self)
        }
    }

    func wait(_ seconds: TimeInterval) async {
        try? await Task.sleep(for: .seconds(seconds))
    }

    func push(_ controller: UIViewController, animated: Bool = true) {
        navigation.pushViewController(controller, animated: animated)
    }

    func mark(_ label: String) {
        log(.mark, at: .zero, label)
    }

    func fail(_ message: String) {
        print("promo: \(scene.id) failed: \(message)")
        log(.mark, at: .zero, "error: \(message)")
    }

    func require<Value>(_ value: Value?, _ message: String) -> Value? {
        if value == nil { fail(message) }
        return value
    }

    func tap(_ control: UIControl, _ label: String) {
        tap(control, label) { control.sendActions(for: .primaryActionTriggered) }
    }

    func tap(_ view: UIView, _ label: String, perform action: () -> Void) {
        tap(at: center(of: view), label, perform: action)
    }

    func tap(at point: CGPoint, _ label: String, perform action: () -> Void) {
        log(.tap, at: point, label)
        action()
    }

    func type(_ text: String, into composer: ChatComposerView) async {
        await type(text, into: composer.input)
    }

    func type(_ text: String, into input: UIView & UIKeyInput) async {
        if !input.isFirstResponder {
            tap(input, "focus") { _ = input.becomeFirstResponder() }
            await wait(0.6)
        }
        for character in text {
            log(.type, at: center(of: input), String(character))
            input.insertText(String(character))
            await wait(0.035)
        }
    }

    func center(of view: UIView) -> CGPoint {
        view.convert(CGPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
    }

    private func log(_ kind: PromoTimeline.Kind, at point: CGPoint, _ label: String) {
        events.append(PromoTimeline.Event(t: Date().timeIntervalSince(startedAt), kind: kind, x: point.x, y: point.y, label: label))
    }
}

// simctl recordVideo writes a frame only when the screen changes and drops a still final frame; a pixel that changes every frame keeps the video continuous.
@MainActor
private final class PromoHeartbeat: NSObject {
    static let shared = PromoHeartbeat()
    private let pixel = UIView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
    private var link: CADisplayLink?

    func attach(to window: UIWindow) {
        pixel.backgroundColor = .white
        pixel.alpha = 0.01
        pixel.isUserInteractionEnabled = false
        window.addSubview(pixel)
        guard link == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func tick() {
        pixel.alpha = pixel.alpha > 0.015 ? 0.01 : 0.02
        pixel.superview?.bringSubviewToFront(pixel)
    }
}

private struct PromoTimeline: Encodable {
    enum Kind: String, Encodable {
        case tap, type, mark
    }

    struct Event: Encodable {
        var t: Double
        var kind: Kind
        var x: Double
        var y: Double
        var label: String
    }

    var scene: String
    var startedAt: Double
    var duration: Double
    var events: [Event]

    func write(to url: URL) {
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(self).write(to: url, options: .atomic)
        } catch {
            print("promo: timeline write failed: \(error)")
        }
    }
}
#endif
