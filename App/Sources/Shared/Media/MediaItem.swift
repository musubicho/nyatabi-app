import LedgerDomain
import UIKit

struct MediaHeader {
    enum Leading {
        case person(name: String, avatar: String?)
        case symbol(String, color: UIColor)
    }

    var leading: Leading
    var title: String
    var subtitle: String?
}

struct MediaImageSource {
    typealias Loader = @MainActor (_ progress: @escaping @MainActor (Double) -> Void) async -> UIImage?

    var thumbnail: UIImage?
    var thumbhash: String?
    var size: CGSize?
    var load: Loader

    init(thumbnail: UIImage? = nil, thumbhash: String? = nil, size: CGSize? = nil, load: @escaping Loader) {
        self.thumbnail = thumbnail
        self.thumbhash = thumbhash
        self.size = size
        self.load = load
    }

    static func ready(_ image: UIImage) -> MediaImageSource {
        MediaImageSource(thumbnail: image, size: image.size) { _ in image }
    }

    @MainActor var placeholder: UIImage? { thumbnail ?? thumbhash.flatMap(ThumbHashImage.image) }
}

struct MediaItem {
    enum Content {
        case image(MediaImageSource)
        case pdf(URL)
    }

    var id: String
    var label: String
    var header: MediaHeader?
    var caption: String?
    var content: Content

    init(id: String, label: String = String(localized: "Photo"), header: MediaHeader? = nil, caption: String? = nil, content: Content) {
        self.id = id
        self.label = label
        self.header = header
        self.caption = caption
        self.content = content
    }
}

@MainActor
enum ThumbHashImage {
    private static let decoded = NSCache<NSString, UIImage>()

    static func image(_ base64: String) -> UIImage? {
        if let image = decoded.object(forKey: base64 as NSString) { return image }
        guard let image = decode(base64) else { return nil }
        decoded.setObject(image, forKey: base64 as NSString)
        return image
    }

    private static func decode(_ base64: String) -> UIImage? {
        guard let hash = Data(base64Encoded: base64), ThumbHash.isValid(hash) else { return nil }
        let (width, height, rgba) = ThumbHash.decode(hash)
        var premultiplied = rgba
        for index in stride(from: 0, to: premultiplied.count, by: 4) where premultiplied[index + 3] < 255 {
            let alpha = Int(premultiplied[index + 3])
            for channel in 0..<3 { premultiplied[index + channel] = UInt8(Int(premultiplied[index + channel]) * alpha / 255) }
        }
        guard let provider = CGDataProvider(data: premultiplied as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: true, intent: .perceptual) else { return nil }
        return UIImage(cgImage: image)
    }
}

enum MediaDismiss {
    static func shouldFinish(translation: CGFloat, velocity: CGFloat, height: CGFloat) -> Bool {
        translation > 0 && (translation > height / 3 || velocity > 1000)
    }

    static func backgroundAlpha(translation: CGFloat, height: CGFloat) -> CGFloat {
        1 - min(1, max(0, translation) / max(height / 2, 1)) * 0.8
    }
}
