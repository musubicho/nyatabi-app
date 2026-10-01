import SwiftUI

struct IconTile: View {
    var symbol: String
    var color: Color

    var body: some View {
        MusubiIcon(symbol: symbol)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(color)
            .frame(width: 32, height: 32)
            .background(MusubiIcon.tileBackground, in: RoundedRectangle(cornerRadius: Spacing.s, style: .continuous))
            .accessibilityHidden(true)
    }
}

struct TileRow<Leading: View, Trailing: View>: View {
    var title: String
    var subtitle: String?
    var titleColor: Color = .primary
    var chevron = false
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: Spacing.m) {
            leading
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.medium)).foregroundStyle(titleColor)
                if let subtitle { Text(subtitle).font(.footnote).foregroundStyle(Color(uiColor: .secondaryLabel)) }
            }
            Spacer(minLength: Spacing.s)
            trailing.foregroundStyle(Color(uiColor: .secondaryLabel))
            if chevron {
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Color(uiColor: .tertiaryLabel))
            }
        }
        .contentShape(Rectangle())
    }
}

extension TileRow where Leading == IconTile {
    init(_ title: String, subtitle: String? = nil, symbol: String, color: Color, titleColor: Color = .primary, chevron: Bool = false,
         @ViewBuilder trailing: () -> Trailing) {
        self.init(title: title, subtitle: subtitle, titleColor: titleColor, chevron: chevron, leading: { IconTile(symbol: symbol, color: color) }, trailing: trailing)
    }
}

extension TileRow where Leading == IconTile, Trailing == EmptyView {
    init(_ title: String, subtitle: String? = nil, symbol: String, color: Color, titleColor: Color = .primary, chevron: Bool = false) {
        self.init(title, subtitle: subtitle, symbol: symbol, color: color, titleColor: titleColor, chevron: chevron) { EmptyView() }
    }
}

extension View {
    func settingsStyle() -> some View {
        scrollContentBackground(.hidden)
            .background(Color.pageBackground)
            .listSectionSpacing(Spacing.s)
            .contentMargins(.top, Spacing.s, for: .scrollContent)
    }
}
