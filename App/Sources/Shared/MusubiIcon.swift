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

    nonisolated private static let assetNames: [String: String] = [
        "book.closed": "musubi-ledger",
        "mappin": "musubi-pin", "mappin.and.ellipse": "musubi-pin",
        "airplane": "musubi-plane",
        "tram.fill": "musubi-train",
        "bed.double": "musubi-lodging", "bed.double.fill": "musubi-lodging",
        "person.2.wave.2": "musubi-nearby",
        "person.badge.plus": "musubi-invite",
        "sparkles": "musubi-sparkle",
        "pencil": "musubi-edit",
        "yensign": "musubi-wallet",
        "camera.fill": "musubi-receipt", "doc.text.image": "musubi-receipt",
        "internaldrive": "musubi-storage",
        "photo": "musubi-photo",
        "cylinder.split.1x2": "musubi-database",
        "icloud": "musubi-cloud",
        "cloud.rain": "musubi-rain",
        "icloud.and.arrow.up": "musubi-backup",
        "fork.knife": "musubi-ramen",
        "cup.and.saucer.fill": "musubi-matcha",
        "cart.fill": "musubi-onigiri",
        "gift": "musubi-gift", "gift.fill": "musubi-gift",
        "viewfinder": "musubi-scan",
        "tablecells": "musubi-sheet",
        "clock": "musubi-clock",
        "wineglass.fill": "musubi-sake",
        "birthday.cake.fill": "musubi-pudding",
        "takeoutbag.and.cup.and.straw.fill": "musubi-takeout",
        "basket.fill": "musubi-groceries",
        "bubbles.and.sparkles.fill": "musubi-tissue",
        "car.fill": "musubi-taxi",
        "fuelpump.fill": "musubi-drive",
        "person.text.rectangle.fill": "musubi-passport",
        "bag.fill": "musubi-shopping",
        "gamecontroller.fill": "musubi-entertainment",
        "figure.surfing": "musubi-activities",
        "cross.case.fill": "musubi-medicine",
        "simcard.fill": "musubi-sim",
        "repeat.circle.fill": "musubi-subscription",
        "house.fill": "musubi-rent",
        "bolt.fill": "musubi-utilities",
        "tag.fill": "musubi-other",
        "bus.fill": "musubi-bus",
        "building.columns.fill": "musubi-sight",
        "creditcard.fill": "musubi-topup",
        "arrow.left.arrow.right": "musubi-transfer",
        "bookmark": "musubi-memory",
        "cpu": "musubi-model",
        "hand.raised": "musubi-privacy",
        "globe": "musubi-language",
        "info.circle": "musubi-info",
        "hammer": "musubi-developer",
        "testtube.2": "musubi-experiments",
        "rectangle.grid.2x2": "musubi-widgets",
        "platter.filled.top.iphone": "musubi-live-activity",
        "lock": "musubi-lock",
        "suitcase": "musubi-suitcase", "suitcase.fill": "musubi-suitcase",
        "square.and.arrow.up": "musubi-share",
        "folder": "musubi-folder",
        "exclamationmark.bubble": "musubi-feedback",
        "chart.pie": "musubi-stats",
        "map": "musubi-map",
        "gearshape": "musubi-settings",
        "checkmark.seal": "musubi-seal",
        "trash": "musubi-trash",
        "arrow.uturn.backward": "musubi-undo",
        "camera": "musubi-camera",
        "bubble.left.and.bubble.right": "musubi-chats", "bubble.left.and.text.bubble.right": "musubi-chats", "bubble.left.fill": "musubi-chats",
        "line.3.horizontal.decrease.circle": "musubi-filter",
        "xmark.circle": "musubi-clear",
        "ellipsis": "musubi-more",
        "eye.slash": "musubi-hide",
        "text.alignleft": "musubi-note",
        "magnifyingglass": "musubi-search",
        "arrow.2.squarepath": "musubi-swap",
        "calendar": "musubi-calendar",
        "calendar.badge.clock": "musubi-reschedule",
        "calendar.badge.plus": "musubi-schedule",
        "clock.arrow.circlepath": "musubi-later",
        "star": "musubi-want", "star.fill": "musubi-want",
        "arrow.triangle.turn.up.right.diamond": "musubi-directions", "arrow.triangle.turn.up.right.diamond.fill": "musubi-directions",
        "list.bullet": "musubi-list",
        "arrow.clockwise": "musubi-refresh",
        "square.3.layers.3d": "musubi-layers",
        "arrow.up.left.and.arrow.down.right": "musubi-fit",
        "figure.walk": "musubi-walk",
        "location": "musubi-locate", "location.fill": "musubi-locate",
        "gauge.with.dots.needle.33percent": "musubi-usage",
        "doc.on.doc": "musubi-copy",
        "bookmark.slash": "musubi-forget",
        "person.fill": "musubi-profile",
        "iphone": "musubi-device",
        "link": "musubi-link",
        "rectangle.portrait.and.arrow.right": "musubi-sign-out",
        "person.crop.circle.badge.xmark": "musubi-delete-account",
        "doc.viewfinder": "musubi-scan", "doc.text.viewfinder": "musubi-scan",
        "photo.on.rectangle": "musubi-photo",
        "mappin.circle.fill": "musubi-pin",
        "receipt": "musubi-receipt",
        "ticket": "musubi-ticket", "ticket.fill": "musubi-ticket",
        "bookmark.fill": "musubi-memory",
        "square.and.pencil": "musubi-edit",
        "person.2.fill": "musubi-guest",
        "person.2": "musubi-members",
        "chart.bar.xaxis": "musubi-poll",
        "doc.text": "musubi-ledger",
        "point.bottomleft.forward.to.point.topright.scurvepath": "musubi-footprint",
        "house": "musubi-home",
        "battery.75percent": "musubi-battery",
        "calendar.day.timeline.left": "musubi-timeline",
        "record.circle": "musubi-record",
        "location.slash": "musubi-location-off",
        "clock.badge.exclamationmark": "musubi-overlap",
        "film": "musubi-film",
        "scribble.variable": "musubi-line-style",
        "curlybraces": "musubi-code",
        "globe.asia.australia": "musubi-earth",
        "selection.pin.in.out": "musubi-select-text",
        "square.and.arrow.down": "musubi-download",
        "arrow.down.app": "musubi-get-app",
        "checkmark.circle": "musubi-done",
        "doc.questionmark": "musubi-failed",
        "plus": "musubi-plus",
        "water.waves": "musubi-coastline",
        "mountain.2": "musubi-contours",
        "circle.grid.3x3": "musubi-dots",
        "square.split.2x2": "musubi-regions",
    ]

    nonisolated static func assetName(for symbol: String) -> String? { assetNames[symbol] }

    static func uiImage(for symbol: String) -> UIImage? {
        guard let name = assetName(for: symbol) else { return UIImage(systemName: symbol) }
        return UIImage(named: name)?.withRenderingMode(.alwaysOriginal)
    }

    static func uiImage(for symbol: String, side: CGFloat) -> UIImage? {
        guard let name = assetName(for: symbol), let asset = UIImage(named: name)?.imageAsset,
              let ink = inkBounds(of: asset.image(with: UITraitCollection(userInterfaceStyle: .light))) else { return UIImage(systemName: symbol) }
        let scale = side / max(ink.width, ink.height)
        let size = CGSize(width: ink.width * scale, height: ink.height * scale)
        let format = UIGraphicsImageRendererFormat.preferred()
        let sized = UIImageAsset()
        for style in [UIUserInterfaceStyle.light, .dark] {
            let traits = UITraitCollection { $0.userInterfaceStyle = style; $0.displayScale = format.scale }
            let variant = asset.image(with: traits)
            let canvas = CGRect(x: -ink.minX * scale, y: -ink.minY * scale, width: variant.size.width * scale, height: variant.size.height * scale)
            let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in variant.draw(in: canvas) }
            sized.register(image.withRenderingMode(.alwaysOriginal), with: traits)
        }
        return sized.image(with: UITraitCollection { $0.displayScale = format.scale })
    }

    // Icons cover different parts of the 48 canvas, so `side` sizes the drawn ink, the way an SF Symbol fills its box.
    nonisolated static func glyph(for symbol: String, side: CGFloat) -> UIImage? {
        guard let name = assetName(for: symbol), let image = UIImage(named: name + "-glyph"),
              let ink = inkBounds(of: image) else { return UIImage(systemName: symbol) }
        let scale = side / max(ink.width, ink.height)
        let size = CGSize(width: ink.width * scale, height: ink.height * scale)
        let canvas = CGRect(x: -ink.minX * scale, y: -ink.minY * scale, width: image.size.width * scale, height: image.size.height * scale)
        return UIGraphicsImageRenderer(size: size).image { _ in image.draw(in: canvas) }.withRenderingMode(.alwaysTemplate)
    }

    nonisolated private static func inkBounds(of image: UIImage) -> CGRect? {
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
