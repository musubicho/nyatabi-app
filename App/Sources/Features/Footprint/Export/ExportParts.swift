import LedgerDomain
import SwiftUI
import UIKit

struct ExportFormatGrid: View {
    @Binding var format: TrackExportFormat

    var body: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: Spacing.s), GridItem(.flexible(), spacing: Spacing.s)], spacing: Spacing.s) {
            ForEach(TrackExportFormat.allCases, id: \.self) { option in
                let on = option == format
                Button { format = option } label: {
                    VStack(alignment: .leading, spacing: Spacing.s) {
                        HStack {
                            IconTile(symbol: option.symbol, color: .kin)
                            Spacer()
                            Image(systemName: on ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(on ? Color.accentColor : Color(uiColor: .tertiaryLabel))
                        }
                        Text(option.title).font(.body.weight(.semibold))
                        Text(option.hint).font(.caption).foregroundStyle(.secondary).lineLimit(2, reservesSpace: true)
                    }
                    .padding(Spacing.m)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous).strokeBorder(on ? Color.accentColor : .clear, lineWidth: 2))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

struct ExportSection<Content: View>: View {
    var title: LocalizedStringKey
    var footer: Text?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Text(title).font(.footnote.weight(.medium)).foregroundStyle(.secondary).padding(.horizontal, Spacing.xs)
            content
            if let footer { footer.font(.footnote).foregroundStyle(.secondary).padding(.horizontal, Spacing.xs) }
        }
    }
}

struct ExportCard<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) { content }
            .padding(.horizontal, Spacing.l)
            .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
    }
}

struct ExportedFile: Identifiable {
    var url: URL
    var id: URL { url }
}

struct ActivitySheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

enum ExportFiles {
    static func folder(_ prefix: String) throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    static func safeName(_ text: String) -> String {
        text.components(separatedBy: CharacterSet(charactersIn: "/\\:?\"<>|\n\r")).joined(separator: "_")
    }

    static func cleanUp(_ file: ExportedFile?) {
        guard let url = file?.url else { return }
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }
}

extension TrackExportFormat {
    var title: String {
        switch self {
        case .gpx: "GPX"
        case .csv: "CSV"
        case .geojson: "GeoJSON"
        case .kml: "KML"
        }
    }

    var hint: String {
        switch self {
        case .gpx: String(localized: "Maps, fitness and photo apps")
        case .csv: String(localized: "Numbers and Excel")
        case .geojson: String(localized: "Developer tools and web maps")
        case .kml: String(localized: "Google Earth")
        }
    }

    var symbol: String {
        switch self {
        case .gpx: "point.bottomleft.forward.to.point.topright.scurvepath"
        case .csv: "tablecells"
        case .geojson: "curlybraces"
        case .kml: "globe.asia.australia"
        }
    }
}
