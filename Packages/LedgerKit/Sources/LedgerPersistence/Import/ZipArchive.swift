import Compression
import Foundation

// Reads the entries of a ZIP file held in memory: stored and deflated entries, no ZIP64, no encryption.
// Enough for xlsx, which Excel, Numbers, Google Sheets and openpyxl all write this way.
struct ZipArchive {
    struct Entry {
        let name: String
        let method: UInt16
        let flags: UInt16
        let compressedSize: Int
        let size: Int
        let localHeader: Int
    }

    // No single entry may inflate past this; a sheet this large is far beyond what an import reads.
    static let entryLimit = 64 * 1024 * 1024

    let data: Data
    let entries: [String: Entry]

    init(_ data: Data) throws {
        self.data = data
        let bytes = [UInt8](data)
        guard let end = Self.endOfDirectory(bytes) else { throw TableFileError.unreadable }
        let count = Int(Self.u16(bytes, end + 10))
        var offset = Int(Self.u32(bytes, end + 16))
        let directorySize = Int(Self.u32(bytes, end + 12))
        // 0xFFFF / 0xFFFFFFFF mark ZIP64 records.
        guard count != 0xFFFF, offset != 0xFFFF_FFFF, offset + directorySize <= end else { throw TableFileError.unreadable }
        var entries: [String: Entry] = [:]
        for _ in 0..<count {
            guard offset + 46 <= bytes.count, Self.u32(bytes, offset) == 0x0201_4B50 else { throw TableFileError.unreadable }
            let nameLength = Int(Self.u16(bytes, offset + 28)), extraLength = Int(Self.u16(bytes, offset + 30)), commentLength = Int(Self.u16(bytes, offset + 32))
            guard offset + 46 + nameLength <= bytes.count else { throw TableFileError.unreadable }
            let name = String(decoding: bytes[(offset + 46)..<(offset + 46 + nameLength)], as: UTF8.self)
            entries[name] = Entry(name: name, method: Self.u16(bytes, offset + 10), flags: Self.u16(bytes, offset + 8),
                                  compressedSize: Int(Self.u32(bytes, offset + 20)), size: Int(Self.u32(bytes, offset + 24)),
                                  localHeader: Int(Self.u32(bytes, offset + 42)))
            offset += 46 + nameLength + extraLength + commentLength
        }
        self.entries = entries
    }

    // The entry's bytes, or nil when the archive has no such entry.
    func read(_ name: String) throws -> Data? {
        guard let entry = entries[name] else { return nil }
        if entry.flags & 1 != 0 { throw TableFileError.encrypted }
        guard entry.size <= Self.entryLimit else { throw TableFileError.tooLarge }
        let local = entry.localHeader
        guard local + 30 <= data.count, Self.u32(data, local) == 0x0403_4B50 else { throw TableFileError.unreadable }
        let start = local + 30 + Int(Self.u16(data, local + 26)) + Int(Self.u16(data, local + 28))
        guard start + entry.compressedSize <= data.count else { throw TableFileError.unreadable }
        let compressed = data.subdata(in: (data.startIndex + start)..<(data.startIndex + start + entry.compressedSize))
        switch entry.method {
        case 0: return compressed
        case 8: return try Self.inflate(compressed, size: entry.size)
        default: throw TableFileError.unsupported
        }
    }

    // COMPRESSION_ZLIB is raw DEFLATE (RFC 1951), which is what ZIP stores.
    private static func inflate(_ input: Data, size: Int) throws -> Data {
        guard size > 0 else { return Data() }
        var output = Data(count: size)
        let written = output.withUnsafeMutableBytes { target in
            input.withUnsafeBytes { source in
                guard let to = target.bindMemory(to: UInt8.self).baseAddress, let from = source.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(to, size, from, input.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written == size else { throw TableFileError.unreadable }
        return output
    }

    private static func endOfDirectory(_ bytes: [UInt8]) -> Int? {
        guard bytes.count >= 22 else { return nil }
        // The record is 22 bytes plus a comment of at most 65535.
        let lowest = max(0, bytes.count - 22 - 65535)
        var index = bytes.count - 22
        while index >= lowest {
            if u32(bytes, index) == 0x0605_4B50 { return index }
            index -= 1
        }
        return nil
    }

    private static func u16(_ bytes: [UInt8], _ at: Int) -> UInt16 { UInt16(bytes[at]) | UInt16(bytes[at + 1]) << 8 }
    private static func u32(_ bytes: [UInt8], _ at: Int) -> UInt32 {
        UInt32(bytes[at]) | UInt32(bytes[at + 1]) << 8 | UInt32(bytes[at + 2]) << 16 | UInt32(bytes[at + 3]) << 24
    }
    private static func u16(_ data: Data, _ at: Int) -> UInt16 { u16([UInt8](data[(data.startIndex + at)..<(data.startIndex + at + 2)]), 0) }
    private static func u32(_ data: Data, _ at: Int) -> UInt32 { u32([UInt8](data[(data.startIndex + at)..<(data.startIndex + at + 4)]), 0) }
}
