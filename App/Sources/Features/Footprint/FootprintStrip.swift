import CoreLocation
import LedgerDomain
import SwiftUI

struct FootprintStrip: View {
    let ledger: Ledger
    let stage: TripStage?
    var sharingOnly = false
    @State private var recorder = FootprintRecorder.shared
    @State private var showingIntro = false
    @State private var showingStore = false

    var body: some View {
        if let content {
            HStack(spacing: Spacing.m) {
                IconTile(symbol: content.symbol, color: content.color)
                VStack(alignment: .leading, spacing: 2) {
                    Text(content.title).font(.subheadline.weight(.medium))
                    if let detail = content.detail { Text(detail).font(.footnote).foregroundStyle(.secondary) }
                }
                Spacer(minLength: Spacing.s)
                Button(content.action, action: perform)
                    .buttonStyle(.capsule(content.stops ? .neutral : .tint))
                    .controlSize(.small)
                    .accessibilityIdentifier("footprint-strip-action")
            }
            .padding(.horizontal, Spacing.m).padding(.vertical, 10)
            .background(Color.pageBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .sheet(isPresented: $showingStore) { PaywallSheet(context: .settings(.pro)) }
            .sheet(isPresented: $showingIntro) {
                FootprintPermissionView(ledger: ledger) { showingIntro = false }
                    .presentationBackground(Color.pageBackground)
            }
        }
    }

    private struct Content {
        var title: String
        var detail: String?
        var action: String
        var symbol = "point.bottomleft.forward.to.point.topright.scurvepath"
        var color: Color = .kin
        var stops = false
    }

    private var inTrip: Bool { if case .inProgress = stage { true } else { false } }

    private var needsSharingPermission: Bool {
        guard inTrip, recorder.authorization == .notDetermined else { return false }
        let companions = CompanionLocations.shared
        return companions.isSharing(ledger.id) && !companions.companions(in: ledger.id).isEmpty
    }

    private var content: Content? {
        if sharingOnly || !BillingModel.shared.isPro {
            if needsSharingPermission {
                return Content(title: String(localized: "Share your location"), detail: String(localized: "So companions can find you"),
                               action: String(localized: "Turn On"), symbol: "location", color: .accentColor)
            }
            if sharingOnly { return nil }
            if case .finished = stage { return nil }
            return Content(title: String(localized: "Footprint comes with Pro"), detail: String(localized: "Record the cities and routes of this trip"), action: String(localized: "Learn More"))
        }
        let manual = recorder.isRecordingManually(ledgerId: ledger.id)
        switch recorder.authorization {
        case .notDetermined where inTrip || manual:
            return Content(title: String(localized: "Record this trip's footprint"), detail: String(localized: "Cities you reach and the route you take"), action: String(localized: "Turn On"))
        case .denied where inTrip || manual, .restricted where inTrip || manual:
            return Content(title: String(localized: "Footprint is off"), detail: String(localized: "Allow location access in Settings"), action: String(localized: "Settings"), symbol: "location.slash", color: .secondary)
        default:
            break
        }
        if manual {
            return Content(title: String(localized: "Recording footprint"), detail: String(localized: "Counts toward this trip"), action: String(localized: "Stop"),
                           symbol: "record.circle", color: .accentColor, stops: true)
        }
        if case .upcoming = stage, let start = ledger.startsOn, let day = LocalClock.instant(start, "12:00", "UTC") {
            return Content(title: String(localized: "Records automatically from \(day.formatted(.dateTime.month(.abbreviated).day()))"), detail: String(localized: "Leaving early? Start now"), action: String(localized: "Start"))
        }
        return nil
    }

    private func perform() {
        guard BillingModel.shared.isPro, !sharingOnly else { return needsSharingPermission ? recorder.requestPermission() : (showingStore = true) }
        if recorder.isRecordingManually(ledgerId: ledger.id), recorder.authorization != .notDetermined { return recorder.stopManual(ledgerId: ledger.id) }
        switch recorder.authorization {
        case .notDetermined:
            if !inTrip { recorder.startManual(ledgerId: ledger.id) }
            showingIntro = true
        case .denied, .restricted:
            recorder.requestPermission()
        default:
            recorder.startManual(ledgerId: ledger.id)
        }
    }
}
