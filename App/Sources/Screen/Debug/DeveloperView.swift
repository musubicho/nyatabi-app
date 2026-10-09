import SwiftUI
import UIKit

enum DeveloperPage {
    case catalog, data, checks, usage, socket, debug, localAI
}

struct DeveloperView: View {
    var onOpen: (DeveloperPage) -> Void
    var onDisable: () -> Void
    @AppStorage(AISource.debugKey) private var storedSource = AISource.cloud
    @State private var server = DeveloperMode.serverOverride ?? ""
    @State private var restartPending = DeveloperMode.restartPending
    @State private var sandbox = DeveloperMode.sandboxRequested
    @State private var enabled = true
    @AppStorage(SocketOverlay.key) private var socketOverlay = false

    private var aiSource: Binding<AISource> {
        Binding(
            get: { AISource.selectable.contains(AISource.current) ? AISource.current : AISource.selectable[0] },
            set: { storedSource = $0 }
        )
    }

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    HStack(spacing: Spacing.s) {
                        Text(Self.version).font(.system(.title3, design: .rounded, weight: .bold)).monospacedDigit()
                        Text(Self.channel)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color.matcha)
                            .padding(.horizontal, Spacing.s)
                            .padding(.vertical, 2)
                            .background(Color.matcha.opacity(0.14), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    Text("actor \(AppServices.actorId.description)").font(.footnote.monospaced()).foregroundStyle(.secondary)
                    Text(AppServices.relayBaseURL.absoluteString).font(.footnote.monospaced()).foregroundStyle(.secondary)
                }
                .textSelection(.enabled)
            }
            .listRowBackground(Color.cardBackground)
            Section("Pages") {
                page("UI Catalog", "Components, screens, chat QA", "square.grid.2x2", .catalog)
                page("Data", "Database, sync, storage", "cylinder", .data)
                page("Checks", "Integrity and sync verification", "checkmark.shield", .checks)
                page("Usage", "Cloud spend, cache hit, speed", "chart.bar", .usage)
                page("Sync Socket", "Frames, HTTP, connection", "dot.radiowaves.left.and.right", .socket)
                Toggle(isOn: $socketOverlay) {
                    TileRow("Socket Overlay", symbol: "pip", color: .accentColor)
                }
                .accessibilityIdentifier("developer-socket-overlay")
                #if DEBUG
                page("Debug Tools", "Seed data, fixture shortcuts", "ladybug", .debug, color: .kin)
                #endif
            }
            .listRowBackground(Color.cardBackground)
            Section {
                Picker(selection: aiSource) {
                    ForEach(AISource.selectable) { Text($0.title).tag($0) }
                } label: {
                    TileRow("AI Source", symbol: "sparkles", color: .accentColor)
                }
                .accessibilityIdentifier("ai-source")
                page("Local AI", nil, "cpu", .localAI)
                Toggle(isOn: $sandbox) {
                    TileRow("Sample Dataset", symbol: "flask", color: .kin)
                }
                .accessibilityIdentifier("developer-sandbox")
                TextField("Server URL (empty = default)", text: $server)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .font(.body.monospaced())
                    .onSubmit {
                        DeveloperMode.setServer(server)
                        server = DeveloperMode.serverOverride ?? ""
                        restartPending = DeveloperMode.restartPending
                    }
                    .disabled(DeveloperMode.isSandbox)
                    .accessibilityIdentifier("developer-server")
            } header: {
                Text("Environment")
            } footer: {
                Text(footer)
            }
            .listRowBackground(Color.cardBackground)
            Section {
                Toggle("Developer Mode", isOn: $enabled)
                    .accessibilityIdentifier("developer-mode")
            } footer: {
                Text("Turning it off resets AI source, server and login backdrop, deletes local usage records and request prompts, then hides this page. Tap the Home wordmark 5 times to turn it on again.")
            }
            .listRowBackground(Color.cardBackground)
        }
        .settingsStyle()
        .onChange(of: sandbox) { _, on in
            DeveloperMode.sandboxRequested = on
            restartPending = DeveloperMode.restartPending
        }
        .onChange(of: socketOverlay) { SocketOverlay.shared.update() }
        .onChange(of: enabled) { _, on in
            if !on { onDisable() }
        }
    }

    private var footer: LocalizedStringKey {
        if DeveloperMode.syncResetPending {
            "Restart the app to switch servers. Shared ledgers become local ledgers on this iPhone; share them again to upload."
        } else if restartPending {
            "Restart the app to apply."
        } else if DeveloperMode.isSandbox {
            "Server URL can't be changed while the sample dataset is on."
        } else {
            "Server and sample dataset changes apply after restarting the app."
        }
    }

    private func page(_ title: String, _ subtitle: String?, _ symbol: String, _ page: DeveloperPage, color: Color = .accentColor) -> some View {
        Button { onOpen(page) } label: {
            TileRow(title, subtitle: subtitle, symbol: symbol, color: color, chevron: true)
        }
        .tint(.primary)
    }

    private static let version: String = {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "") (\(info?["CFBundleVersion"] as? String ?? ""))"
    }()

    private static var channel: String {
        #if DEBUG
        "Debug"
        #else
        DeveloperMode.isAvailable ? "TestFlight" : "App Store"
        #endif
    }
}

final class DeveloperViewController: UIHostingController<DeveloperView> {
    init() {
        super.init(rootView: DeveloperView(onOpen: { _ in }, onDisable: {}))
        title = "Developer"
        navigationItem.largeTitleDisplayMode = .never
        rootView = DeveloperView { [weak self] in
            self?.open($0)
        } onDisable: { [weak self] in
            DeveloperMode.disable()
            self?.navigationController?.popToRootViewController(animated: true)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    private func open(_ page: DeveloperPage) {
        let controller: UIViewController = switch page {
        case .catalog: DeveloperCatalogViewController()
        case .data: DeveloperDataViewController()
        case .checks: DeveloperChecksViewController()
        case .usage: UsageSummaryViewController()
        case .socket: SyncInspectorViewController()
        case .localAI: LocalAISettingsViewController()
        case .debug: Self.debugTools()
        }
        navigationController?.pushViewController(controller, animated: true)
    }

    private static func debugTools() -> UIViewController {
        #if DEBUG
        DebugViewController()
        #else
        UIViewController()
        #endif
    }
}
