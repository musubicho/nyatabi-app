import LedgerDomain
import SwiftUI
import UIKit

struct FootprintPermissionView: View {
    let ledger: Ledger?
    var onDone: () -> Void

    var body: some View {
        VStack(spacing: Spacing.l) {
            ScrollView {
                VStack(spacing: Spacing.xl) {
                    VStack(spacing: Spacing.m) {
                        Image("state-footprint")
                            .resizable()
                            .scaledToFit()
                            .frame(width: 160, height: 160)
                            .accessibilityHidden(true)
                        Text(ledger == nil ? String(localized: "Keep your everyday footprint") : String(localized: "Keep this trip's footprint"))
                            .font(.system(.title2, design: .rounded, weight: .bold))
                            .multilineTextAlignment(.center)
                        Text(ledger.map { String(localized: "Nyatabi records the cities you reach during \($0.name) and draws the route you take each day.") }
                             ?? String(localized: "Nyatabi records the places you go on ordinary days and adds them to your lifetime map."))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    VStack(alignment: .leading, spacing: Spacing.m) {
                        if ledger == nil {
                            reason(String(localized: "Skips your frequent places"), String(localized: "Nothing is recorded at home or other places you add. Tracks stay on this iPhone."), symbol: "house")
                            reason(String(localized: "Pauses while you stay still"), String(localized: "Recording rests while you sleep or sit for a while, and picks up when you move."), symbol: "battery.75percent")
                        } else {
                            reason(String(localized: "Only during the trip"), String(localized: "Recording stops when the trip ends. Tracks stay on this iPhone."), symbol: "calendar")
                            reason(String(localized: "Battery Saver by default"), BillingModel.shared.isPro
                                   ? String(localized: "A point is kept only after you move a long way. For the streets you walk, choose Fine in Settings › Footprint.")
                                   : String(localized: "A point is kept only after you move a long way. Pro adds Fine, which draws the streets you walk."), symbol: "battery.75percent")
                        }
                    }
                    .padding(Spacing.l)
                    .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
                }
                .padding(.horizontal, Spacing.xl)
                .padding(.top, Spacing.xl)
            }
            Text("iOS asks twice: choose Allow While Using App, then Change to Always Allow.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, Spacing.xl)
            VStack(spacing: Spacing.s) {
                Button {
                    FootprintRecorder.shared.requestPermission()
                    onDone()
                } label: {
                    Text("Continue").frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
                .accessibilityIdentifier("footprint-permission-continue")
                Button("Not Now", action: onDone)
            }
            .padding(.horizontal, Spacing.xl)
            .padding(.bottom, Spacing.l)
        }
        .background(Color.pageBackground)
    }

    private func reason(_ title: String, _ detail: String, symbol: String) -> some View {
        HStack(alignment: .top, spacing: Spacing.m) {
            IconTile(symbol: symbol, color: .accentColor)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

@MainActor enum FootprintIntro {
    private static let shownKey = "footprint.introShown"

    static func presentIfNeeded(for ledger: Ledger, from presenter: UIViewController) {
        let recorder = FootprintRecorder.shared
        guard recorder.authorization == .notDetermined, recorder.windows.contains(where: { $0.ledgerId == ledger.id }),
              !UserDefaults.standard.bool(forKey: shownKey), presenter.presentedViewController == nil else { return }
        UserDefaults.standard.set(true, forKey: shownKey)
        present(for: ledger, from: presenter)
    }

    static func present(for ledger: Ledger?, from presenter: UIViewController) {
        weak var sheet: UIViewController?
        let controller = UIHostingController(rootView: FootprintPermissionView(ledger: ledger) { sheet?.dismiss(animated: true) })
        controller.view.backgroundColor = .pageBackground
        sheet = controller
        presenter.present(controller, animated: true)
    }
}
