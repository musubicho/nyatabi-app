import AppIntents
import SwiftUI
import WidgetKit

struct OutingControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: OutingControlState.kind, provider: OutingValueProvider()) { isOn in
            ControlWidgetToggle("Record This Outing", isOn: isOn, action: RecordOutingIntent()) { on in
                Label(on ? "Recording" : "Off", systemImage: on ? "record.circle" : "figure.walk")
            }
        }
        .displayName("Record This Outing")
        .description("Record your route precisely until you get home, for up to 4 hours.")
    }
}

struct OutingValueProvider: ControlValueProvider {
    var previewValue: Bool { false }

    func currentValue() async throws -> Bool { OutingControlState.isOn() }
}
