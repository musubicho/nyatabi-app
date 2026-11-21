import AppIntents
import Foundation
import WidgetKit

enum OutingRoute: Equatable, Sendable { case start, stop, paywall, permission }

enum OutingIntentRoute {
    static func decide(turnOn: Bool, pro: Bool, alwaysAuthorized: Bool) -> OutingRoute {
        guard turnOn else { return .stop }
        guard pro else { return .paywall }
        return alwaysAuthorized ? .start : .permission
    }
}

enum OutingControlState {
    static let kind = "dev.innei.musubicho.widget.control.outing"
    static let startedAtKey = "footprint.outing.startedAt"
    static let cap: TimeInterval = 4 * 3_600

    static func isOn(in defaults: UserDefaults = WidgetStore.defaults, now: Date = Date()) -> Bool {
        guard let started = defaults.object(forKey: startedAtKey) as? Date else { return false }
        return now < started.addingTimeInterval(cap)
    }

    static func write(startedAt: Date?, in defaults: UserDefaults = WidgetStore.defaults) {
        if let startedAt { defaults.set(startedAt, forKey: startedAtKey) } else { defaults.removeObject(forKey: startedAtKey) }
    }
}

struct RecordOutingIntent: SetValueIntent, LiveActivityIntent {
    static let title: LocalizedStringResource = "Record This Outing"
    static let isDiscoverable = false
    static let supportedModes: IntentModes = [.background, .foreground(.dynamic)]
    @MainActor static var handler: ((Bool) -> OutingRoute)?

    @Parameter(title: "Recording") var value: Bool

    init() {}

    init(value: Bool) {
        self.value = value
    }

    func perform() async throws -> some IntentResult {
        let turnOn = value
        let route = await MainActor.run { Self.handler?(turnOn) }
        switch route {
        case .start, .stop:
            ControlCenter.shared.reloadControls(ofKind: OutingControlState.kind)
        case .paywall, .permission, nil:
            WidgetStore.post(WidgetLink(turnOn ? .outing : .outingStop))
            try await continueInForeground(nil, alwaysConfirm: false)
            await MainActor.run { NotificationCenter.default.post(name: WidgetStore.pendingPosted, object: nil) }
        }
        return .result()
    }
}
