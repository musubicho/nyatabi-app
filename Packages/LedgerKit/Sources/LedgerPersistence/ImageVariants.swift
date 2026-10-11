import CoreGraphics
import Foundation
import ImageIO
import LedgerDomain
import UniformTypeIdentifiers

public struct ImageVariants: Hashable, Sendable {
    public static let thumbnailLongEdge = 640
    public static let thumbnailQuality = 0.7

    public var width: Int
    public var height: Int
    public var thumbnail: Data
    public var thumbhash: String

    public static func make(original: Data) -> ImageVariants? {
        guard let source = CGImageSourceCreateWithData(original as CFData, nil), CGImageSourceGetCount(source) > 0,
              let size = orientedSize(source),
              let thumbnail = downscaled(source, longEdge: min(thumbnailLongEdge, max(size.width, size.height))).flatMap(jpeg),
              let tiny = downscaled(source, longEdge: ThumbHash.maxSide),
              let hash = thumbHash(tiny) else { return nil }
        return ImageVariants(width: size.width, height: size.height, thumbnail: thumbnail, thumbhash: hash.base64EncodedString())
    }

    private static func orientedSize(_ source: CGImageSource) -> (width: Int, height: Int)? {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int else { return nil }
        let orientation = properties[kCGImagePropertyOrientation] as? UInt32 ?? 1
        return (5...8).contains(orientation) ? (height, width) : (width, height)
    }

    private static func downscaled(_ source: CGImageSource, longEdge: Int) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: longEdge,
        ] as CFDictionary)
    }

    private static func jpeg(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: thumbnailQuality] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    private static func thumbHash(_ image: CGImage) -> Data? {
        let width = min(image.width, ThumbHash.maxSide), height = min(image.height, ThumbHash.maxSide)
        var rgba = Data(count: width * height * 4)
        let drawn = rgba.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        for index in stride(from: 0, to: rgba.count, by: 4) {
            let alpha = Int(rgba[index + 3])
            guard alpha > 0, alpha < 255 else { continue }
            for channel in 0..<3 { rgba[index + channel] = UInt8(min(255, Int(rgba[index + channel]) * 255 / alpha)) }
        }
        return ThumbHash.encode(width: width, height: height, rgba: rgba)
    }
}
