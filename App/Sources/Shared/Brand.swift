import SwiftUI

enum Brand {
    static var name: String { String(localized: "Nyatabi", comment: "The app's name in this language") }
    static var pro: String { String(localized: "Nyatabi Pro") }
    static var cloud: String { String(localized: "Nyatabi Cloud") }
}

struct BrandWordmark: View {
    var height: CGFloat
    var accentDot = true

    var body: some View {
        Image("Wordmark", label: Text(Brand.name)).resizable().scaledToFit()
            .overlay {
                if accentDot { dot.foregroundStyle(Color.accentColor) } else { dot }
            }
            .frame(height: height)
    }

    private var dot: some View {
        Image(decorative: "WordmarkDot").resizable().scaledToFit()
    }
}
