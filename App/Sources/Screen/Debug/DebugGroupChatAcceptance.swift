import GRDB
import LedgerDomain
import LedgerPersistence
import SwiftUI
import UIKit

// Every group chat state on the real GroupChatViewController. The chat screen reads AppServices directly, so scenarios are
// written into the sample dataset only; `-developer.sandbox YES -debug-open group-ui:<id>` opens one straight away.
@MainActor
enum GroupChatAcceptance {
    enum Scenario: String, CaseIterable, Identifiable {
        case thread, history, empty, offline
        case pending
        case photos, location
        case musubi, cards
        case reply, edit, mention
        case ended, left

        var id: String { "group-ui:\(rawValue)" }

        var title: String {
            switch self {
            case .thread: "Conversation"
            case .history: "Long History"
            case .empty: "New Chat"
            case .offline: "Offline"
            case .pending: "Sending & Failed"
            case .photos: "Photos"
            case .location: "Location"
            case .musubi: "Musubi Replies & Suggestions"
            case .cards: "Musubi Cards"
            case .reply: "Replying"
            case .edit: "Editing"
            case .mention: "@ Mention"
            case .ended: "Trip Ended"
            case .left: "Left the Trip"
            }
        }

        var checks: String {
            switch self {
            case .thread: "Runs and corners, time separators (yesterday, 15-min gap), @mentions, reply quote inside the bubble, reactions (mine tinted), Edited inline, compact recalls, long text. Long-press: reaction bar above or below, system menu."
            case .history: "Opens mid-history: glass jump button bottom-right; scroll to the bottom and it fades out."
            case .empty: "Nav subtitle \"4 people\"; empty list; composer ready."
            case .offline: "Orange dot + \"Offline · reconnecting\" after 2 s; reactions disabled; long-press shows no reaction bar."
            case .pending: "Sending at 55%; clock after 2 s; uploading tiles with spinners; red ! + \"Not sent\"; tap ! for Try Again / Manage Storage / Delete by code."
            case .photos: "1 portrait, 1 + caption, 2, 3 (tall + 2), 4, 6 (+2), one and two deleted as a single row, thumbhash placeholders."
            case .location: "Live banner on top; place card, accuracy-only card, live active / stale / waiting / ended, sending place."
            case .musubi: "Invocation run with \"Mika invoked\" footer, one-row suggestion under my message, asking spinner on the second, \"Musubi is thinking…\" row."
            case .cards: "Expense pending (mine, interactive), Mika's pending (read-only), dismissed, repayment with \"Record\", plans, booking."
            case .reply: "Composer reply notice for Mika's message; keyboard up."
            case .edit: "Composer editing notice with my message text."
            case .mention: "@ menu above the composer: Musubi first with \"Assistant\", avatars, filters as you type, tap inserts."
            case .ended: "Composer replaced by \"This trip has ended\"; cards read-only."
            case .left: "\"You're no longer on this trip\"; failed draft offers Delete only."
            }
        }

        static let sections: [(String, [Scenario])] = [
            ("Conversation", [.thread, .history, .empty, .offline]),
            ("Sending", [.pending]),
            ("Media", [.photos, .location]),
            ("Musubi", [.musubi, .cards]),
            ("Composer", [.reply, .edit, .mention]),
            ("Access", [.ended, .left]),
        ]
    }

    static func open(_ id: String, from controller: UIViewController) -> Bool {
        if id == "open-group-ui" {
            controller.navigationController?.pushViewController(GroupChatAcceptanceController(), animated: true)
            return true
        }
        guard id.hasPrefix("group-ui:"), let scenario = Scenario(rawValue: String(id.dropFirst("group-ui:".count))) else { return false }
        guard DeveloperMode.isSandbox else {
            let alert = UIAlertController(title: "Sample dataset only",
                                          message: "Group chat scenarios write chats into the database. Relaunch with the sample dataset (Developer › Data) to open them.",
                                          preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "OK", style: .default))
            controller.present(alert, animated: true)
            return true
        }
        Task { @MainActor [weak controller] in
            do {
                let chat = try await make(scenario)
                controller?.navigationController?.pushViewController(chat, animated: true)
            } catch {
                Toast.show("Couldn't build \(scenario.title)", detail: error.localizedDescription, style: .failure)
            }
        }
        return true
    }

    static func make(_ scenario: Scenario) async throws -> GroupChatViewController {
        let signedIn = await AppServices.group.me
        let me = GroupIdentity(deviceId: signedIn.deviceId, userId: signedIn.userId ?? "ui-innei")
        let cast = try Cast(title: scenario.title, me: me)
        var (stage, focus) = try stage(scenario, cast)
        stage.me = me
        let ledger = try await AppServices.store.writer.read { try Ledger.fetchOne($0, key: cast.ledger.id) } ?? cast.ledger
        let chat = GroupChatViewController(ledger: ledger, focus: focus)
        chat.stage = stage
        return chat
    }
}

final class GroupChatAcceptanceController: UIHostingController<GroupChatAcceptanceView> {
    init() {
        super.init(rootView: GroupChatAcceptanceView())
        rootView.onOpen = { [weak self] id in
            guard let self, !GroupChatAcceptance.open(id, from: self) else { return }
            _ = DeveloperCatalog.open(id, from: self)
        }
        title = "Group Chat · UI Acceptance"
        navigationItem.largeTitleDisplayMode = .never
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }
}

struct GroupChatAcceptanceView: View {
    var onOpen: (String) -> Void = { _ in }

    var body: some View {
        Form {
            if !DeveloperMode.isSandbox {
                Section {
                    Text(verbatim: "These scenarios write chats into the database, so they open only in the sample dataset. Relaunch with it from Developer › Data.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .listRowBackground(Color.cardBackground)
            }
            ForEach(GroupChatAcceptance.Scenario.sections, id: \.0) { section in
                Section(section.0) {
                    ForEach(section.1) { scenario in
                        Button { onOpen(scenario.id) } label: {
                            VStack(alignment: .leading, spacing: Spacing.xs) {
                                Text(verbatim: scenario.title).font(.body.weight(.medium)).foregroundStyle(.primary)
                                Text(verbatim: scenario.checks).font(.footnote).foregroundStyle(.secondary)
                                Text(verbatim: scenario.id).font(.caption2.monospaced()).foregroundStyle(.tertiary)
                            }
                            .padding(.vertical, 2)
                        }
                        .accessibilityIdentifier(scenario.id)
                    }
                }
                .listRowBackground(Color.cardBackground)
            }
            Section {
                Button { onOpen(DebugGallery.groupChat.rawValue) } label: {
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        Text(verbatim: "Trip Row & Island Banners").font(.body.weight(.medium)).foregroundStyle(.primary)
                        Text(verbatim: "Trip page entry row (empty, unread, 99+), static banners, and Drop a Banner for the real island drop.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text(verbatim: "Entry")
            } footer: {
                Text(verbatim: "Each scenario rebuilds its own \"UI · …\" trip in the sample dataset when opened.")
            }
            .listRowBackground(Color.cardBackground)
        }
        .settingsStyle()
    }
}
