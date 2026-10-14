import SwiftUI

struct DebugWidgetGallery: View {
    private let faces = WidgetSamples.faces()
    private let wallpaper = Color(red: 0.85, green: 0.80, blue: 0.73)
    private let lockWallpaper = Color(red: 0.23, green: 0.19, blue: 0.16)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.xl) {
                section("Small") {
                    LazyVGrid(columns: [GridItem(.fixed(170)), GridItem(.fixed(170))], spacing: Spacing.l) {
                        ForEach(faces, id: \.0) { id, face in
                            VStack(spacing: Spacing.xs) {
                                card(WidgetSmallView(face: face), width: 170, mascot: face.state == .locked ? .lock : .peek)
                                Text(verbatim: id).font(.caption2).foregroundStyle(.secondary)
                            }
                            .accessibilityIdentifier("widget-small-\(id)")
                        }
                    }
                }
                section("Medium") {
                    ForEach(faces.prefix(5), id: \.0) { id, face in
                        card(WidgetMediumView(face: face, shortcuts: [.expense, .scan, .chat]), width: 364, mascot: .peek)
                            .accessibilityIdentifier("widget-medium-\(id)")
                    }
                    card(WidgetMediumView(face: faces[faces.count - 1].1, shortcuts: [.expense, .scan, .chat]), width: 364, mascot: .lock)
                }
                section("Lock Screen") {
                    VStack(alignment: .leading, spacing: Spacing.m) {
                        ForEach(faces, id: \.0) { id, face in
                            HStack(spacing: Spacing.l) {
                                WidgetRectangularView(face: face).frame(width: 160, height: 72)
                                Text(verbatim: id).font(.caption2).foregroundStyle(.white.opacity(0.6))
                            }
                            WidgetInlineView(face: face).font(.subheadline.weight(.semibold))
                        }
                        HStack(spacing: Spacing.l) {
                            ForEach(WidgetShortcut.allCases, id: \.self) { WidgetCircularView(shortcut: $0).frame(width: 64, height: 64) }
                        }
                    }
                    .foregroundStyle(.white)
                    .padding(Spacing.l)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(lockWallpaper, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
                    .environment(\.colorScheme, .dark)
                }
            }
            .padding(Spacing.l)
        }
        .background(wallpaper)
        .navigationTitle(Text(verbatim: "Widgets"))
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Text(verbatim: title).font(.headline)
            content()
        }
    }

    private func card(_ content: some View, width: CGFloat, mascot: WidgetBackdrop.Mascot) -> some View {
        content
            .padding(16)
            .frame(width: width, height: 170)
            .background(WidgetBackdrop(mascot: mascot))
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}
