import CoreGraphics
import Foundation
import ImageIO
import LedgerDomain
import LedgerPersistence
import Testing
import UniformTypeIdentifiers

private func jpeg(width: Int, height: Int, gps: Bool = false) throws -> Data {
    let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                         space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    context.setFillColor(CGColor(red: 0.8, green: 0.2, blue: 0.1, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let image = try #require(context.makeImage())
    let data = NSMutableData()
    let destination = try #require(CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil))
    let properties: [CFString: Any] = gps ? [kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 34.69, kCGImagePropertyGPSLongitude: 135.5]] : [:]
    CGImageDestinationAddImage(destination, image, properties as CFDictionary)
    #expect(CGImageDestinationFinalize(destination))
    return data as Data
}

private func pixelSize(_ data: Data) throws -> (width: Int, height: Int) {
    let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
    let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
    return (try #require(properties[kCGImagePropertyPixelWidth] as? Int), try #require(properties[kCGImagePropertyPixelHeight] as? Int))
}

@Test func variantsShrinkTheThumbnailToTheLongEdgeLimit() throws {
    let variants = try #require(ImageVariants.make(original: try jpeg(width: 1600, height: 1200)))
    #expect(variants.width == 1600)
    #expect(variants.height == 1200)
    let size = try pixelSize(variants.thumbnail)
    #expect(size.width == ImageVariants.thumbnailLongEdge)
    #expect(size.height == 480)
}

@Test func variantsNeverUpscaleASmallImage() throws {
    let variants = try #require(ImageVariants.make(original: try jpeg(width: 300, height: 400)))
    let size = try pixelSize(variants.thumbnail)
    #expect(size.width == 300)
    #expect(size.height == 400)
}

@Test func variantsDropLocationFromTheThumbnail() throws {
    let variants = try #require(ImageVariants.make(original: try jpeg(width: 1200, height: 900, gps: true)))
    let source = try #require(CGImageSourceCreateWithData(variants.thumbnail as CFData, nil))
    let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
    #expect(properties?[kCGImagePropertyGPSDictionary] == nil)
}

@Test func variantsCarryAThumbHashOfTheSamePicture() throws {
    let variants = try #require(ImageVariants.make(original: try jpeg(width: 1600, height: 800)))
    let hash = try #require(Data(base64Encoded: variants.thumbhash))
    #expect(ThumbHash.aspectRatio(hash) > 1.4)
    let color = ThumbHash.averageColor(hash)
    #expect(color.red > color.green)
    #expect(color.red > color.blue)
}

@Test func variantsRejectBytesThatAreNotAnImage() {
    #expect(ImageVariants.make(original: Data("not an image".utf8)) == nil)
}
