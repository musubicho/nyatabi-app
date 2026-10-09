import SwiftUI

extension View {
    // insetGrouped masks a lone row to the section's ~27pt corner radius, so a bare row that hugs the edge loses the glyphs in its corners
    func listCaptionRow() -> some View {
        listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: Spacing.s, leading: Spacing.l, bottom: Spacing.s, trailing: Spacing.l))
    }
}
