import SwiftUI

enum Brand {
    static var name: String { String(localized: "Nyatabi", comment: "The app's name in this language") }
    static var pro: String { String(localized: "Nyatabi Pro") }
    static var cloud: String { String(localized: "Nyatabi Cloud") }
}

struct BrandWordmark: View {
    var height: CGFloat

    var body: some View {
        Image("Wordmark", label: Text(Brand.name)).resizable().scaledToFit().frame(height: height)
    }
}
