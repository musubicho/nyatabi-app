import Foundation
import LedgerDomain
import LedgerPersistence

public struct GroupImageUsage: Hashable, Sendable, Decodable {
    public var ledgerId: EntityID
    public var sha256: String
    public var thumb: String?
    public var byteCount: Int64
    public var createdAt: Date

    private enum CodingKeys: String, CodingKey { case ledgerId, sha256, thumb, byteCount, createdAt }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        guard let ledgerId = EntityID(try container.decode(String.self, forKey: .ledgerId)) else {
            throw DecodingError.dataCorruptedError(forKey: .ledgerId, in: container, debugDescription: "not an entity id")
        }
        self.ledgerId = ledgerId
        sha256 = try container.decode(String.self, forKey: .sha256)
        thumb = try container.decodeIfPresent(String.self, forKey: .thumb)
        byteCount = try container.decode(Int64.self, forKey: .byteCount)
        createdAt = Date(timeIntervalSince1970: try container.decode(Double.self, forKey: .createdAt) / 1000)
    }
}

extension RelayClient {
    public func missingGroupImages(ledgerId: EntityID, hashes: [String]) async throws -> Set<String> {
        struct Missing: Decodable { var missing: [String] }
        var missing: Set<String> = []
        for start in stride(from: 0, to: hashes.count, by: 16) {
            let fields: [String: Any] = ["ledgerId": ledgerId.description, "hashes": Array(hashes[start..<min(start + 16, hashes.count)])]
            let body = try JSONSerialization.data(withJSONObject: fields)
            missing.formUnion(try await request("POST", "group/images/missing", body: body, token: try await token(), as: Missing.self).value.missing)
        }
        return missing
    }

    public func putGroupImage(ledgerId: EntityID, sha256: String, data: Data, mimeType: String = "image/jpeg", thumbnailOf: String? = nil) async throws {
        _ = try await load("PUT", "group/images/\(ledgerId.description)/\(sha256)", query: thumbnailOf.map { ["thumbnailOf": $0] } ?? [:], body: data,
                           token: try await token(), contentType: mimeType)
    }

    public func groupImage(ledgerId: EntityID, sha256: String) async throws -> Data? {
        do {
            return try await load("GET", "group/images/\(ledgerId.description)/\(sha256)", body: nil, token: try await token()).0
        } catch RelayError.rejected(404, _) {
            return nil
        }
    }

    public func myGroupImages() async throws -> [GroupImageUsage] {
        struct Mine: Decodable { var images: [GroupImageUsage] }
        return try await request("GET", "group/images/mine", body: nil, token: try await token(), as: Mine.self).value.images
    }

    public func deleteGroupImages(_ items: [(ledgerId: EntityID, sha256: String)]) async throws {
        let body = try JSONSerialization.data(withJSONObject: ["items": items.map { ["ledgerId": $0.ledgerId.description, "sha256": $0.sha256] }])
        _ = try await load("DELETE", "group/images", body: body, token: try await token())
    }

    func uploadGroupImages(ledgerId: EntityID, images: [GroupDraftImage], directory: URL) async throws {
        let missing = try await missingGroupImages(ledgerId: ledgerId, hashes: images.flatMap { [$0.sha256, $0.thumb] })
        for image in images where missing.contains(image.sha256) {
            try await putGroupImage(ledgerId: ledgerId, sha256: image.sha256, data: try Data(contentsOf: directory.appending(path: image.file)))
        }
        for image in images where missing.contains(image.thumb) {
            try await putGroupImage(ledgerId: ledgerId, sha256: image.thumb, data: try Data(contentsOf: directory.appending(path: image.thumbFile)),
                                    thumbnailOf: image.sha256)
        }
    }
}
