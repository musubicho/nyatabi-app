import SwiftUI
import UIKit

struct DictationSettingsView: View {
    @State private var choice = DictationEnginePreference.load() ?? .system
    @State private var installed: [(model: DictationAsset, bytes: Int64)] = []
    @State private var downloading: DictationAsset?
    @State private var progress = 0.0
    @State private var download: Task<Void, Never>?
    let store: DictationModelStore

    var body: some View {
        Form {
            Section {
                Picker("Dictation", selection: $choice) {
                    Text("System Dictation").tag(DictationEngineChoice.system)
                    Text("On-Device Model").tag(DictationEngineChoice.onDevice)
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } footer: {
                Text("The on-device model covers more languages. Each language is a one-time download of about 30–38 MB, asked for the first time you dictate in it.")
            }
            .listRowBackground(Color.cardBackground)
            Section {
                if installed.isEmpty {
                    Text("No models downloaded").foregroundStyle(.secondary)
                }
                ForEach(installed, id: \.model) { item in
                    HStack {
                        Text(DictationModelCatalog.displayName(item.model))
                        Spacer()
                        Text(ByteCountFormatter.string(fromByteCount: item.bytes, countStyle: .file)).foregroundStyle(.secondary)
                    }
                    .swipeActions {
                        Button("Delete", role: .destructive) { delete(item.model) }
                    }
                }
            } header: {
                Text("Downloaded Models")
            } footer: {
                if !installed.isEmpty { Text("Swipe left on a model to delete it. It downloads again the next time you need it.") }
            }
            .listRowBackground(Color.cardBackground)
            Section {
                ForEach(DictationModelCatalog.available(excluding: Set(installed.map(\.model))), id: \.self) { model in
                    availableRow(model)
                }
            } header: {
                Text("Available Languages")
            } footer: {
                Text("Download a language ahead of time, for example before a trip without signal.")
            }
            .listRowBackground(Color.cardBackground)
        }
        .settingsStyle()
        .onAppear { installed = store.installed }
        .onDisappear { download?.cancel() }
        .onChange(of: choice) { _, next in DictationEnginePreference.save(next) }
    }

    private func availableRow(_ model: DictationAsset) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(DictationModelCatalog.displayName(model))
                Text(DictationAlert.size(model)).font(.footnote).foregroundStyle(.secondary)
            }
            Spacer()
            if downloading == model {
                Button { download?.cancel() } label: {
                    ZStack {
                        Circle().stroke(Color.secondary.opacity(0.25), lineWidth: 2.5)
                        Circle().trim(from: 0, to: max(0.03, progress))
                            .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .animation(.linear(duration: 0.2), value: progress)
                    }
                    .frame(width: 22, height: 22)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(String(localized: "Cancel Download"))
            } else {
                Button("Download") { start(model) }
                    .buttonStyle(.borderless)
                    .disabled(downloading != nil)
            }
        }
    }

    // One at a time: two downloads would both fetch the shared VAD file.
    private func start(_ model: DictationAsset) {
        guard downloading == nil else { return }
        downloading = model
        progress = 0
        download = Task {
            do {
                try await store.download(model) { progress = $0 }
            } catch is CancellationError {
            } catch let error as URLError where error.code == .cancelled {
            } catch {
                DictationAlert().downloadFailed()
            }
            downloading = nil
            download = nil
            installed = store.installed
        }
    }

    private func delete(_ model: DictationAsset) {
        store.delete(model)
        installed = store.installed
    }
}

final class DictationSettingsViewController: UIHostingController<DictationSettingsView> {
    init(store: DictationModelStore = .shared) {
        super.init(rootView: DictationSettingsView(store: store))
        title = String(localized: "Dictation")
        navigationItem.largeTitleDisplayMode = .never
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }
}
