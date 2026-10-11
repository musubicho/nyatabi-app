import CoreGraphics
import Foundation
import GRDB
import ImageIO
import LedgerDomain
@testable import LedgerPersistence
import Testing
import UniformTypeIdentifiers

private func jpeg(width: Int, height: Int) throws -> Data {
    let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                         space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    context.setFillColor(CGColor(red: 0.9, green: 0.9, blue: 0.85, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let data = NSMutableData()
    let destination = try #require(CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
    #expect(CGImageDestinationFinalize(destination))
    return data as Data
}

private func longEdge(_ data: Data) throws -> Int {
    let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
    let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
    return max(try #require(properties[kCGImagePropertyPixelWidth] as? Int), try #require(properties[kCGImagePropertyPixelHeight] as? Int))
}

@Test func aSavedReceiptKeepsAThumbnailPerPageAndTheFirstPagesThumbHash() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, _) = try store.createLedger(name: "冲绳", currency: "CNY", myName: "小雨")
    let pages = [ReceiptPage(original: Data([1]), image: try jpeg(width: 900, height: 1600)), ReceiptPage(original: Data([2]), image: try jpeg(width: 1600, height: 900))]
    let receipt = try store.saveReceipt(ledgerId: ledger.id, pages: pages)

    let thumbnails = try store.receiptThumbnails(id: receipt.id)
    #expect(thumbnails.count == 2)
    #expect(try thumbnails.map(longEdge) == [640, 640])
    let saved = try #require(try store.writer.read { try Receipt.fetchOne($0, key: receipt.id.description) })
    #expect(saved.thumbhash == ImageVariants.make(original: pages[0].image)?.thumbhash)
}

@Test func theReceiptRowCarriesItsThumbHashToOtherMembers() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, _) = try store.createLedger(name: "冲绳", currency: "CNY", myName: "小雨")
    let receipt = try store.saveReceipt(ledgerId: ledger.id, original: Data([1]), image: try jpeg(width: 800, height: 1200))
    let tables = try store.writer.read { try SyncLog.snapshot($0, .receipt, receipt.id) }
    let row = try #require(tables["receipt"]?.first)
    #expect(String.fromDatabaseValue(row["thumbhash"] ?? .null)?.isEmpty == false)
}

@Test func aBackupMayCarryReceiptThumbnails() {
    #expect(BackupArchive.allowedPath("Receipts/1/thumb.jpg"))
    #expect(BackupArchive.allowedPath("Receipts/1/thumb-4.jpg"))
    #expect(!BackupArchive.allowedPath("Receipts/1/thumb-5.jpg"))
}

@Test func receiptThumbnailsSurviveABlobSweepAndGoWithTheirReceipt() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, _) = try store.createLedger(name: "冲绳", currency: "CNY", myName: "小雨")
    let receipt = try store.saveReceipt(ledgerId: ledger.id, original: Data([1]), image: try jpeg(width: 900, height: 1600))
    let thumbnail = try #require(try store.receiptThumbnails(id: receipt.id).first)
    try store.sweepBlobs()
    #expect(try store.receiptThumbnails(id: receipt.id) == [thumbnail])
    try store.forgetReceiptFiles(id: receipt.id)
    #expect(!store.blobs.exists(BlobStore.hash(thumbnail)))
}
