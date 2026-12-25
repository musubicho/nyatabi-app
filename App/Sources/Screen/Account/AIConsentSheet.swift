import LedgerSync
import SwiftUI
import UIKit

struct AIConsentSheet: View {
    let disclosure: AIPrivacy.Disclosure
    let offersCloudSync: Bool
    let onFinish: (_ allowed: Bool, _ cloudSync: Bool) -> Void
    @State private var cloudSync = false

    private var isCloud: Bool { disclosure.source == .cloud }
    private var receiver: String {
        disclosure.processors.first { $0.kind == "model" }?.name ?? disclosure.processors.first?.name ?? disclosure.source.title
    }

    private var sentDetail: String {
        guard let keeper = disclosure.photoKeeper else {
            return String(localized: "Your messages, attached photos and related ledger details like amounts, people and itinerary. Your location too, if you share it.")
        }
        return String(localized: "Your messages, attached photos and related ledger details like amounts, people and itinerary. Your location too, if you share it. \(keeper.name) keeps photos for up to 30 days so later replies can see them.")
    }

    var body: some View {
        ScrollView {
            VStack(spacing: Spacing.l) {
                header
                VStack(spacing: 0) {
                    row("bubble.left.fill", .accentColor, String(localized: "Sent to \(receiver) to reply"), sentDetail)
                    if isCloud {
                        Divider().padding(.leading, 60)
                        row("star.fill", .kin, String(localized: "Musubi remembers your preferences"),
                            String(localized: "Things you mention, like food restrictions or mobility needs, are saved through a memory service. Review or delete them in Settings."))
                    }
                    Divider().padding(.leading, 60)
                    row("checkmark.circle", .matcha, String(localized: "AI is optional"),
                        String(localized: "You can keep recording by hand. Turn AI off in Settings → Privacy; data already sent isn't recalled."))
                }
                .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
                if offersCloudSync { syncCard }
                NavigationLink("Who receives this data?") { AIProcessorList(processors: disclosure.processors) }
                    .font(.footnote)
            }
            .padding(.horizontal, Spacing.l)
            .padding(.bottom, Spacing.l)
        }
        .safeAreaInset(edge: .bottom) { buttons }
        .background(Color.pageBackground)
        .toolbarVisibility(.hidden, for: .navigationBar)
    }

    private var header: some View {
        VStack(spacing: Spacing.s) {
            Image(cloudSync ? .onigiriCloud : .onigiriSecret)
                .resizable()
                .scaledToFit()
                .frame(width: 128, height: 128)
                .contentTransition(.opacity)
                .accessibilityHidden(true)
            Text("Before Musubi Helps")
                .font(.system(.title2, design: .rounded, weight: .bold))
            Text("Here's what leaves this iPhone")
                .foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .padding(.top, Spacing.xl)
    }

    private var syncCard: some View {
        HStack(spacing: Spacing.m) {
            tile("icloud", .accentColor)
            VStack(alignment: .leading, spacing: 2) {
                Text("Cloud Sync for Ledgers").font(.body.weight(.medium))
                (cloudSync
                    ? Text("Ledgers are stored on the server so replies can finish in the background and new devices sync automatically.")
                    : Text("Private ledgers stay on this iPhone. Turn on to let replies finish in the background and sync to new devices."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Toggle("Cloud Sync for Ledgers", isOn: $cloudSync.animation())
                .labelsHidden()
                .accessibilityIdentifier("ai-consent-cloud-sync")
        }
        .padding(Spacing.l)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
    }

    private var buttons: some View {
        VStack(spacing: Spacing.xs) {
            Button { onFinish(true, cloudSync) } label: {
                Text("Allow and Start").frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
            .accessibilityIdentifier("ai-consent-allow")
            Button("Not Now") { onFinish(false, false) }
                .foregroundStyle(.secondary)
                .frame(minHeight: 44)
                .accessibilityIdentifier("ai-consent-decline")
        }
        .padding(.horizontal, Spacing.l)
        .padding(.top, Spacing.s)
        .background(Color.pageBackground)
    }

    private func row(_ symbol: String, _ color: Color, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: Spacing.m) {
            tile(symbol, color)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.medium))
                Text(detail).font(.footnote).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(Spacing.l)
    }

    private func tile(_ symbol: String, _ color: Color) -> some View {
        MusubiIcon(symbol: symbol)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(color)
            .frame(width: 32, height: 32)
            .background(color.opacity(0.16), in: RoundedRectangle(cornerRadius: Spacing.s, style: .continuous))
    }

    static func controller(disclosure: AIPrivacy.Disclosure, offersCloudSync: Bool,
                           onFinish: @escaping (_ allowed: Bool, _ cloudSync: Bool) -> Void) -> UIViewController {
        let host = UIHostingController(rootView: NavigationStack {
            AIConsentSheet(disclosure: disclosure, offersCloudSync: offersCloudSync, onFinish: onFinish)
        })
        host.isModalInPresentation = true
        return host
    }
}

private struct AIProcessorList: View {
    let processors: [AIProcessor]

    var body: some View {
        List(processors) { processor in
            VStack(alignment: .leading) {
                Text(processor.name)
                Text(processor.host).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .settingsStyle()
        .navigationTitle("Data Recipients")
    }
}

extension AIPrivacy.Disclosure {
    // The relay hands cloud photos to DeepSeek as stored files so later turns can point at them; DeepSeek deletes them after 30 days.
    var photoKeeper: AIProcessor? {
        guard source == .cloud else { return nil }
        return processors.first { $0.kind == "model" && $0.host.hasSuffix("deepseek.com") }
    }
}
