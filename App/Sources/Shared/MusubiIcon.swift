import SwiftUI
import UIKit

struct MusubiIcon: View {
    static let tileBackground = Color(uiColor: .iconInk).opacity(0.06)

    var symbol: String
    var size: CGFloat = 24
    var monochrome = false

    var body: some View {
        if let name = Self.assetName(for: symbol) {
            Image(decorative: name)
                .renderingMode(monochrome ? .template : .original)
                .resizable()
                .scaledToFit()
                .frame(width: size, height: size)
        } else {
            Image(systemName: symbol)
        }
    }

    static func assetName(for symbol: String) -> String? {
        switch symbol {
        case "book.closed": "musubi-ledger"
        case "mappin", "mappin.and.ellipse": "musubi-pin"
        case "airplane": "musubi-plane"
        case "tram.fill": "musubi-train"
        case "bed.double", "bed.double.fill": "musubi-lodging"
        case "person.2.wave.2": "musubi-nearby"
        case "person.badge.plus": "musubi-invite"
        case "sparkles": "musubi-sparkle"
        case "yensign": "musubi-wallet"
        case "camera.fill", "doc.text.image": "musubi-receipt"
        case "internaldrive": "musubi-storage"
        case "photo": "musubi-photo"
        case "cylinder.split.1x2": "musubi-database"
        case "icloud": "musubi-cloud"
        case "fork.knife": "musubi-ramen"
        case "cup.and.saucer.fill": "musubi-matcha"
        case "cart.fill": "musubi-onigiri"
        case "gift", "gift.fill": "musubi-gift"
        case "viewfinder": "musubi-scan"
        case "tablecells": "musubi-sheet"
        case "clock": "musubi-clock"
        case "wineglass.fill": "musubi-sake"
        case "birthday.cake.fill": "musubi-taiyaki"
        case "takeoutbag.and.cup.and.straw.fill": "musubi-takeout"
        case "basket.fill": "musubi-groceries"
        case "bubbles.and.sparkles.fill": "musubi-tissue"
        case "car.fill": "musubi-taxi"
        case "fuelpump.fill": "musubi-drive"
        case "ticket.fill": "musubi-ticket"
        case "person.text.rectangle.fill": "musubi-passport"
        case "bag.fill": "musubi-shopping"
        case "gamecontroller.fill": "musubi-entertainment"
        case "cross.case.fill": "musubi-medicine"
        case "simcard.fill": "musubi-sim"
        case "repeat.circle.fill": "musubi-subscription"
        case "house.fill": "musubi-rent"
        case "bolt.fill": "musubi-utilities"
        case "tag.fill": "musubi-other"
        case "bus.fill": "musubi-bus"
        case "building.columns.fill": "musubi-sight"
        case "creditcard.fill": "musubi-topup"
        case "arrow.left.arrow.right": "musubi-transfer"
        case "bookmark": "musubi-memory"
        case "cpu": "musubi-model"
        case "hand.raised": "musubi-privacy"
        case "globe": "musubi-language"
        case "info.circle": "musubi-info"
        case "hammer": "musubi-developer"
        default: nil
        }
    }

    static func uiImage(for symbol: String) -> UIImage? {
        guard let name = assetName(for: symbol) else { return UIImage(systemName: symbol) }
        return UIImage(named: name)?.withRenderingMode(.alwaysOriginal)
    }
}
