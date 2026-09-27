// Run: swiftc App/Sources/Screen/Activity/ReceiptPhotoMetadata.swift App/Sources/Screen/Ledger/ExchangeRateFetcher.swift Packages/AgentSDK/Runtime/verification/ReceiptFlowProbe.swift -o /tmp/receipt-flow-probe && /tmp/receipt-flow-probe
import CoreGraphics
import CoreLocation
import Foundation
import ImageIO

final class RateProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var status = 200
    nonisolated(unsafe) static var body = ""
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        precondition(request.url?.query?.contains("base=USD") == true)
        precondition(request.url?.query?.contains("symbols=JPY") == true)
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: Self.status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(Self.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@main enum ReceiptFlowProbe {
    static func main() async throws {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let context = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 32,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        let bytes = NSMutableData()
        let destination = CGImageDestinationCreateWithData(bytes, "public.jpeg" as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        precondition(CGImageDestinationFinalize(destination))
        let jpeg = bytes as Data
        for (lat, lon) in [(35.6, 139.7), (-33.8, -70.6)] {
            let location = CLLocation(coordinate: .init(latitude: lat, longitude: lon), altitude: 0,
                                      horizontalAccuracy: 12, verticalAccuracy: -1, timestamp: date)
            let tagged = ReceiptPhotoMetadata.adding(location, to: jpeg, capturedAt: date)
            let restored = ReceiptPhotoMetadata.location(in: tagged, occurredAt: date)!
            precondition(abs(restored.coordinate.latitude - lat) < 0.00001)
            precondition(abs(restored.coordinate.longitude - lon) < 0.00001)
            precondition(restored.horizontalAccuracy == 12)
            precondition(ReceiptPhotoMetadata.location(in: tagged, occurredAt: date.addingTimeInterval(-172_800)) == nil)
            precondition(ReceiptPhotoMetadata.adding(location, to: jpeg, capturedAt: date.addingTimeInterval(31)) == jpeg)
        }
        precondition(ReceiptPhotoMetadata.adding(nil, to: jpeg, capturedAt: date) == jpeg)
        precondition(ReceiptPhotoMetadata.location(in: jpeg, occurredAt: date) == nil)
        for accuracy in [-1.0, 1_001, .infinity, .nan] {
            let location = CLLocation(coordinate: .init(latitude: 35, longitude: 139), altitude: 0,
                                      horizontalAccuracy: accuracy, verticalAccuracy: -1, timestamp: date)
            precondition(!ReceiptPhotoMetadata.usable(location, at: date))
        }
        for value in ["", "0", "-1", "NaN", "1foo", "0.1.2", "1e9"] {
            precondition(ExchangeRateFetcher.manualRate(value) == nil)
        }
        precondition(ExchangeRateFetcher.manualRate(" 0,0067 ") == Decimal(string: "0.0067"))
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RateProtocol.self]
        let session = URLSession(configuration: configuration)
        RateProtocol.body = #"{"date":"2026-09-25","rates":{"JPY":150}}"#
        let result = try await ExchangeRateFetcher.fetch(settlement: "USD", currencies: ["JPY"], session: session)
        precondition(result.rates["JPY"] == Decimal(string: "0.00666667"))
        RateProtocol.body = #"{"date":"2026-09-25","rates":{"JPY":0}}"#
        let missing = try await ExchangeRateFetcher.fetch(settlement: "USD", currencies: ["JPY"], session: session)
        precondition(missing.rates["JPY"] == nil)
        RateProtocol.status = 503
        do {
            _ = try await ExchangeRateFetcher.fetch(settlement: "USD", currencies: ["JPY"], session: session)
            fatalError("HTTP failure must reach the manual-input fallback")
        } catch ExchangeRateFetcher.FetchError.http(503) {}
        session.invalidateAndCancel()
        print("PASS: GPS JPEG roundtrip, stale/invalid/missing GPS, historical receipt isolation, rate inversion, invalid rate input, HTTP failure")
    }
}
