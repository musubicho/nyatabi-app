import LedgerPersistence
import LedgerSync
import StoreKit
import UIKit

extension AgentSettingsViewController {
    func makeHero() -> AgentSettingsHeroCell.Content {
        var content = AgentSettingsHeroCell.Content()
        content.name = profile.flatMap { $0.displayName.isEmpty ? nil : $0.displayName } ?? String(localized: "Me")
        content.avatar = AvatarArtwork.image(name: content.name, avatar: profile?.avatar, side: 108)
        content.signedIn = account.isSignedIn
        content.enabled = !account.isBusy
        content.status = content.signedIn ? account.providerTitle : String(localized: "Not signed in · ledgers are only on this iPhone")
        content.showsSignIn = !content.signedIn && !DeveloperMode.isSandbox
        content.plan = .init(caption: String(localized: "App Features"),
                             value: billing.isPro ? billing.ownsApp && !billing.hasSubscription ? String(localized: "One-time Pro") : String(localized: "PRO") : String(localized: "Free"),
                             action: billing.hasSubscription ? String(localized: "Manage Subscription") : billing.isPro ? String(localized: "View Benefits") : String(localized: "Upgrade"),
                             identifier: "settings-pro")
        content.service = serviceSummary()
        if billing.refreshFailed, AISource.current != .local {
            content.error = String(localized: "Couldn't update subscription information")
            var notes = [billing.message].compactMap(\.self)
            if billing.status != nil {
                notes.append(String(localized: "Showing previously updated information."))
                if let date = billing.lastUpdated { notes.append(String(localized: "Last updated \(date.formatted(date: .abbreviated, time: .shortened))")) }
            }
            content.errorDetail = notes.joined(separator: "\n")
            content.retrying = billing.refreshing
        }
        return content
    }

    private func serviceSummary() -> SettingsHeroSummaryButton.Content {
        let source = AISource.current
        showsCloudUsage = source == .cloud
        if source == .local {
            return .init(caption: String(localized: "AI Source"), value: AIPreference.shared.isEnabled ? String(localized: "Local") : String(localized: "AI Off"),
                         action: String(localized: "Settings"), identifier: "settings-local-ai")
        }
        if source == .lobehub {
            return .init(caption: String(localized: "AI Source"), value: String(localized: "LobeHub"),
                         action: String(localized: "Model & Connection"), identifier: "settings-lobehub")
        }
        guard account.isSignedIn else {
            return .init(caption: String(localized: "AI & Cloud Sync"), value: String(localized: "Not signed in"),
                         action: String(localized: "Sign in to enable"), identifier: "ai-login", enabled: !account.isBusy)
        }
        let loading = billing.status == nil && !billing.refreshFailed
        let value = billing.status.map { status in
            status.points.available >= UsageOverview.unlimited ? String(localized: "Unlimited") : String(localized: "\(UsageOverview.label(status.points.available)) points")
        }
            ?? (loading ? String(localized: "Loading…") : String(localized: "Unavailable"))
        return .init(caption: String(localized: "AI & Cloud Sync"), value: AIPreference.shared.isEnabled ? value : String(localized: "AI Off"),
                     action: String(localized: "View Usage"), identifier: "settings-usage", loading: loading && AIPreference.shared.isEnabled)
    }

    func addAssistant(to snapshot: inout NSDiffableDataSourceSnapshot<Section, Item>) {
        var entries: [(Item, Row)] = [(.ai, Row(title: String(localized: "AI Features"), symbol: "sparkles", disclosure: false))]
        var notes = [String(localized: "Turning this off hides recording with AI, receipt reading and chat. Manual entry isn't affected.")]
        if AISource.current == .local {
            entries.append((.memory, Row(title: String(localized: "Saved Memories"), symbol: "bookmark")))
            notes.append(String(localized: "After each chat, local AI picks out clear long-term preferences in the background. You can review and delete them anytime."))
        } else if account.provider == .lobehub {
            addLobeHub(to: &entries, notes: &notes)
        } else if account.isSignedIn {
            entries.append((.memory, Row(title: String(localized: "Saved Memories"), symbol: "bookmark")))
        }
        append(.ai, rows: entries, footer: notes.joined(separator: "\n"), to: &snapshot)
    }

    private func addLobeHub(to entries: inout [(Item, Row)], notes: inout [String]) {
        guard lobehub.isSignedIn else {
            entries.append((.memory, Row(title: String(localized: "Saved Memories"), symbol: "bookmark")))
            entries.append((.reconnect, Row(title: String(localized: "LobeHub"), subtitle: DeveloperMode.isSandbox ? String(localized: "Not connected")
                : String(localized: "Not connected · AI uses Nyatabi Cloud for now"), image: UIImage(named: "LobeHub"), value: String(localized: "Reconnect"),
                identifier: "lobehub-reconnect", enabled: !account.isBusy)))
            if let message = account.message ?? lobehub.message { notes.append(message) }
            return
        }
        let choice = UserDefaults.standard.string(forKey: AISource.choiceKey) ?? AISource.cloud.rawValue
        if !DeveloperMode.isSandbox {
            let menu = UIMenu(children: [AISource.cloud, .lobehub].map { source in
                UIAction(title: source == .cloud ? String(localized: "Nyatabi Cloud") : String(localized: "LobeHub"), state: choice == source.rawValue ? .on : .off) { [weak self] _ in
                    UserDefaults.standard.set(source.rawValue, forKey: AISource.choiceKey)
                    self?.setNeedsUpdateProperties()
                }
            })
            entries.append((.source, Row(title: String(localized: "AI Source"), symbol: "sparkles", value: choice == AISource.lobehub.rawValue ? "LobeHub" : Brand.cloud,
                                        identifier: "ai-source", menu: menu)))
        }
        if DeveloperMode.isSandbox || choice == AISource.lobehub.rawValue {
            let models = lobehub.models
            let selected = lobehub.selectedId
            let menu = UIMenu(children: models.map { model in
                UIAction(title: model.name, state: selected == model.id ? .on : .off) { [weak self] _ in self?.lobehub.select(model) }
            })
            entries.append((.model, Row(title: String(localized: "Model"), symbol: "cpu", value: models.first { $0.id == selected }?.name ?? LobeHub.storedModel?.name ?? "",
                                       identifier: "settings-model", enabled: !models.isEmpty, menu: menu)))
            notes.append(String(localized: "Chats are saved on this iPhone; usage counts toward your LobeHub quota."))
        } else {
            entries.append((.memory, Row(title: String(localized: "Saved Memories"), symbol: "bookmark")))
        }
    }

    func openPro() {
        guard billing.hasSubscription else {
            present(PaywallViewController(context: .settings(.pro)), animated: true)
            return
        }
        guard let scene = view.window?.windowScene else { return }
        Task {
            do { try await AppStore.showManageSubscriptions(in: scene) }
            catch { billing.message = NetworkFailure.message(error) }
            await billing.refresh()
        }
    }
}
