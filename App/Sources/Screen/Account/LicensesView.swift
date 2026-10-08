import SwiftUI
import UIKit

struct OpenSourceLicense: Decodable, Hashable, Identifiable {
    var name: String
    var version: String?
    var license: String?
    var url: String?
    var text: String

    var id: String { name }

    static let bundled: [OpenSourceLicense] = Bundle.main.url(forResource: "Licenses", withExtension: "json")
        .flatMap { try? Data(contentsOf: $0) }
        .flatMap { try? JSONDecoder().decode([OpenSourceLicense].self, from: $0) } ?? []
}

struct LicensesView: View {
    var onOpen: (OpenSourceLicense) -> Void

    var body: some View {
        Form {
            Section {
                ForEach(OpenSourceLicense.bundled) { item in
                    Button { onOpen(item) } label: {
                        TileRow(title: item.name, subtitle: [item.version, item.license].compactMap { $0 }.joined(separator: " · "), chevron: true) {
                            EmptyView()
                        } trailing: {
                            EmptyView()
                        }
                    }
                    .tint(.primary)
                }
            } footer: {
                Text("Nyatabi is built with these open source projects. Thank you to everyone who maintains them.")
            }
            .listRowBackground(Color.cardBackground)
        }
        .settingsStyle()
    }
}

struct LicenseDetailView: View {
    var item: OpenSourceLicense

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.m) {
                if let url = item.url.flatMap(URL.init(string:)) {
                    Link(url.absoluteString, destination: url).font(.footnote)
                }
                Text(item.text)
                    .font(.footnote.monospaced())
                    .textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Spacing.l)
            .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
            .padding(Spacing.l)
        }
        .background(Color.pageBackground)
    }
}

final class LicensesViewController: UIHostingController<LicensesView> {
    init() {
        super.init(rootView: LicensesView(onOpen: { _ in }))
        title = String(localized: "Open Source Licenses")
        rootView = LicensesView { [weak self] item in
            let detail = UIHostingController(rootView: LicenseDetailView(item: item))
            detail.title = item.name
            self?.navigationController?.pushViewController(detail, animated: true)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }
}
