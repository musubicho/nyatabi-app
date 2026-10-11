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
        case "pencil": "musubi-edit"
        case "yensign": "musubi-wallet"
        case "camera.fill", "doc.text.image": "musubi-receipt"
        case "internaldrive": "musubi-storage"
        case "photo": "musubi-photo"
        case "cylinder.split.1x2": "musubi-database"
        case "icloud": "musubi-cloud"
        case "icloud.and.arrow.up": "musubi-backup"
        case "fork.knife": "musubi-ramen"
        case "cup.and.saucer.fill": "musubi-matcha"
        case "cart.fill": "musubi-onigiri"
        case "gift", "gift.fill": "musubi-gift"
        case "viewfinder": "musubi-scan"
        case "tablecells": "musubi-sheet"
        case "clock": "musubi-clock"
        case "wineglass.fill": "musubi-sake"
        case "birthday.cake.fill": "musubi-pudding"
        case "takeoutbag.and.cup.and.straw.fill": "musubi-takeout"
        case "basket.fill": "musubi-groceries"
        case "bubbles.and.sparkles.fill": "musubi-tissue"
        case "car.fill": "musubi-taxi"
        case "fuelpump.fill": "musubi-drive"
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
        case "testtube.2": "musubi-experiments"
        case "suitcase", "suitcase.fill": "musubi-suitcase"
        case "square.and.arrow.up": "musubi-share"
        case "folder": "musubi-folder"
        case "chart.pie": "musubi-stats"
        case "map": "musubi-map"
        case "gearshape": "musubi-settings"
        case "checkmark.seal": "musubi-seal"
        case "trash": "musubi-trash"
        case "arrow.uturn.backward": "musubi-undo"
        case "camera": "musubi-camera"
        case "bubble.left.and.bubble.right", "bubble.left.and.text.bubble.right", "bubble.left.fill": "musubi-chats"
        case "line.3.horizontal.decrease.circle": "musubi-filter"
        case "xmark.circle": "musubi-clear"
        case "ellipsis": "musubi-more"
        case "eye.slash": "musubi-hide"
        case "text.alignleft": "musubi-note"
        case "magnifyingglass": "musubi-search"
        case "arrow.2.squarepath": "musubi-swap"
        case "calendar": "musubi-calendar"
        case "calendar.badge.clock": "musubi-reschedule"
        case "calendar.badge.plus": "musubi-schedule"
        case "clock.arrow.circlepath": "musubi-later"
        case "star", "star.fill": "musubi-want"
        case "arrow.triangle.turn.up.right.diamond", "arrow.triangle.turn.up.right.diamond.fill": "musubi-directions"
        case "list.bullet": "musubi-list"
        case "arrow.clockwise": "musubi-refresh"
        case "square.3.layers.3d": "musubi-layers"
        case "arrow.up.left.and.arrow.down.right": "musubi-fit"
        case "figure.walk": "musubi-walk"
        case "location", "location.fill": "musubi-locate"
        case "gauge.with.dots.needle.33percent": "musubi-usage"
        case "doc.on.doc": "musubi-copy"
        case "bookmark.slash": "musubi-forget"
        case "person.fill": "musubi-profile"
        case "iphone": "musubi-device"
        case "link": "musubi-link"
        case "rectangle.portrait.and.arrow.right": "musubi-sign-out"
        case "person.crop.circle.badge.xmark": "musubi-delete-account"
        case "doc.viewfinder", "doc.text.viewfinder": "musubi-scan"
        case "photo.on.rectangle": "musubi-photo"
        case "mappin.circle.fill": "musubi-pin"
        case "receipt": "musubi-receipt"
        case "ticket", "ticket.fill": "musubi-ticket"
        case "bookmark.fill": "musubi-memory"
        case "square.and.pencil": "musubi-edit"
        case "person.2.fill": "musubi-guest"
        case "doc.text": "musubi-ledger"
        case "point.bottomleft.forward.to.point.topright.scurvepath": "musubi-footprint"
        case "house": "musubi-home"
        case "battery.75percent": "musubi-battery"
        case "calendar.day.timeline.left": "musubi-timeline"
        case "record.circle": "musubi-record"
        case "location.slash": "musubi-location-off"
        case "clock.badge.exclamationmark": "musubi-overlap"
        case "film": "musubi-film"
        case "scribble.variable": "musubi-line-style"
        case "curlybraces": "musubi-code"
        case "globe.asia.australia": "musubi-earth"
        case "selection.pin.in.out": "musubi-select-text"
        case "square.and.arrow.down": "musubi-download"
        case "checkmark.circle": "musubi-done"
        case "doc.questionmark": "musubi-failed"
        default: nil
        }
    }

    static func uiImage(for symbol: String) -> UIImage? {
        guard let name = assetName(for: symbol) else { return UIImage(systemName: symbol) }
        return UIImage(named: name)?.withRenderingMode(.alwaysOriginal)
    }

    // Icons cover different parts of the 48 canvas, so `side` sizes the drawn ink, the way an SF Symbol fills its box.
    static func glyph(for symbol: String, side: CGFloat) -> UIImage? {
        guard let name = assetName(for: symbol), let image = UIImage(named: name + "-glyph"),
              let ink = inkBounds(of: image) else { return UIImage(systemName: symbol) }
        let scale = side / max(ink.width, ink.height)
        let size = CGSize(width: ink.width * scale, height: ink.height * scale)
        let canvas = CGRect(x: -ink.minX * scale, y: -ink.minY * scale, width: image.size.width * scale, height: image.size.height * scale)
        return UIGraphicsImageRenderer(size: size).image { _ in image.draw(in: canvas) }.withRenderingMode(.alwaysTemplate)
    }

    private static func inkBounds(of image: UIImage) -> CGRect? {
        let pixels = 192
        guard let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: pixels,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        context.translateBy(x: 0, y: CGFloat(pixels))
        context.scaleBy(x: 1, y: -1)
        UIGraphicsPushContext(context)
        image.withTintColor(.white, renderingMode: .alwaysOriginal).draw(in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
        UIGraphicsPopContext()
        guard let bytes = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        var minX = pixels, minY = pixels, maxX = -1, maxY = -1
        for y in 0..<pixels {
            for x in 0..<pixels where bytes[y * pixels + x] > 24 {
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        guard maxX >= minX else { return nil }
        let unit = image.size.width / CGFloat(pixels)
        return CGRect(x: CGFloat(minX) * unit, y: CGFloat(minY) * unit, width: CGFloat(maxX - minX + 1) * unit, height: CGFloat(maxY - minY + 1) * unit)
    }
}

extension Image {
    init(musubiGlyph symbol: String, side: CGFloat) {
        self.init(uiImage: MusubiIcon.glyph(for: symbol, side: side) ?? UIImage())
    }
}

extension Label where Title == Text, Icon == Image {
    // Menu items bridge to UIMenu: a resizable SwiftUI asset image there keeps its raw size and drops the item's accessibility and tap target.
    init(_ title: LocalizedStringKey, menuMusubi symbol: String) {
        self.init { Text(title) } icon: { Image(uiImage: MusubiIcon.menuImage(for: symbol) ?? UIImage()) }
    }

    @_disfavoredOverload
    init(_ title: some StringProtocol, menuMusubi symbol: String) {
        self.init { Text(title) } icon: { Image(uiImage: MusubiIcon.menuImage(for: symbol) ?? UIImage()) }
    }
}

extension Label where Title == Text, Icon == MusubiIcon {
    init(_ title: LocalizedStringKey, musubi symbol: String, size: CGFloat = 20, monochrome: Bool = false) {
        self.init { Text(title) } icon: { MusubiIcon(symbol: symbol, size: size, monochrome: monochrome) }
    }

    @_disfavoredOverload
    init(_ title: some StringProtocol, musubi symbol: String, size: CGFloat = 20, monochrome: Bool = false) {
        self.init { Text(title) } icon: { MusubiIcon(symbol: symbol, size: size, monochrome: monochrome) }
    }
}
