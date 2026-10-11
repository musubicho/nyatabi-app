import Foundation
import LedgerDomain
import Testing

private func solid(width: Int, height: Int, rgba: (UInt8, UInt8, UInt8, UInt8)) -> Data {
    Data((0..<width * height).flatMap { _ in [rgba.0, rgba.1, rgba.2, rgba.3] })
}

@Test func thumbHashKeepsTheAverageColorOfASolidImage() {
    let hash = ThumbHash.encode(width: 100, height: 50, rgba: solid(width: 100, height: 50, rgba: (200, 40, 30, 255)))
    let color = ThumbHash.averageColor(hash)
    #expect(abs(color.red - 200.0 / 255) < 0.05)
    #expect(abs(color.green - 40.0 / 255) < 0.05)
    #expect(abs(color.blue - 30.0 / 255) < 0.05)
    #expect(color.alpha > 0.99)
}

@Test func thumbHashCarriesTheAspectRatio() {
    let landscape = ThumbHash.encode(width: 100, height: 50, rgba: solid(width: 100, height: 50, rgba: (10, 10, 10, 255)))
    let portrait = ThumbHash.encode(width: 40, height: 80, rgba: solid(width: 40, height: 80, rgba: (10, 10, 10, 255)))
    #expect(abs(ThumbHash.aspectRatio(landscape) - 2) < 0.3)
    #expect(abs(ThumbHash.aspectRatio(portrait) - 0.5) < 0.1)
}

@Test func thumbHashDecodesToASmallImageInTheSameOrientation() {
    let hash = ThumbHash.encode(width: 40, height: 80, rgba: solid(width: 40, height: 80, rgba: (90, 160, 220, 255)))
    let image = ThumbHash.decode(hash)
    #expect(image.height == 32)
    #expect(image.width < image.height)
    #expect(image.rgba.count == image.width * image.height * 4)
}

@Test func thumbHashStaysSmallEnoughToSendInline() {
    var pixels = Data(count: 100 * 75 * 4)
    for index in 0..<100 * 75 {
        pixels[index * 4] = UInt8(index % 251)
        pixels[index * 4 + 1] = UInt8(index * 7 % 253)
        pixels[index * 4 + 2] = UInt8(index * 13 % 255)
        pixels[index * 4 + 3] = 255
    }
    #expect(ThumbHash.encode(width: 100, height: 75, rgba: pixels).count <= 25)
}

@Test func thumbHashRejectsTruncatedOrEmptyHashes() {
    let hash = ThumbHash.encode(width: 60, height: 40, rgba: solid(width: 60, height: 40, rgba: (90, 160, 220, 255)))
    #expect(ThumbHash.isValid(hash))
    #expect(!ThumbHash.isValid(hash.prefix(hash.count - 1)))
    #expect(!ThumbHash.isValid(Data([1, 2, 3])))
    #expect(!ThumbHash.isValid(Data()))
}
