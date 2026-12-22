import Foundation

/// A minimal ZIP writer (stored entries, no compression) for the .pptx package,
/// and a reader for the same format used by tests and the validator.
public struct ZipWriter {
    private struct Entry { let name: [UInt8]; let crc: UInt32; let size: UInt32; let offset: UInt32 }
    private var data = Data()
    private var entries: [Entry] = []
    private let dosTime: UInt16
    private let dosDate: UInt16

    public init(date: Date = .now) {
        let c = Calendar(identifier: .gregorian).dateComponents(in: TimeZone(identifier: "UTC") ?? .current, from: date)
        let year = max(1980, c.year ?? 1980)
        dosTime = UInt16(((c.hour ?? 0) << 11) | ((c.minute ?? 0) << 5) | ((c.second ?? 0) / 2))
        dosDate = UInt16(((year - 1980) << 9) | ((c.month ?? 1) << 5) | (c.day ?? 1))
    }

    public mutating func add(_ path: String, _ content: Data) {
        let name = Array(path.utf8)
        let crc = CRC32.checksum(content)
        let offset = UInt32(data.count)
        data.appendLE(UInt32(0x04034b50))
        data.appendLE(UInt16(20))          // version needed
        data.appendLE(UInt16(0x0800))      // UTF-8 names
        data.appendLE(UInt16(0))           // stored
        data.appendLE(dosTime)
        data.appendLE(dosDate)
        data.appendLE(crc)
        data.appendLE(UInt32(content.count))
        data.appendLE(UInt32(content.count))
        data.appendLE(UInt16(name.count))
        data.appendLE(UInt16(0))
        data.append(contentsOf: name)
        data.append(content)
        entries.append(Entry(name: name, crc: crc, size: UInt32(content.count), offset: offset))
    }

    public mutating func add(_ path: String, _ text: String) {
        add(path, Data(text.utf8))
    }

    public func finish() -> Data {
        var out = data
        let cdStart = UInt32(out.count)
        for e in entries {
            out.appendLE(UInt32(0x02014b50))
            out.appendLE(UInt16(20))       // made by
            out.appendLE(UInt16(20))       // needed
            out.appendLE(UInt16(0x0800))
            out.appendLE(UInt16(0))
            out.appendLE(dosTime)
            out.appendLE(dosDate)
            out.appendLE(e.crc)
            out.appendLE(e.size)
            out.appendLE(e.size)
            out.appendLE(UInt16(e.name.count))
            out.appendLE(UInt16(0))        // extra
            out.appendLE(UInt16(0))        // comment
            out.appendLE(UInt16(0))        // disk
            out.appendLE(UInt16(0))        // internal attrs
            out.appendLE(UInt32(0))        // external attrs
            out.appendLE(e.offset)
            out.append(contentsOf: e.name)
        }
        let cdSize = UInt32(out.count) - cdStart
        out.appendLE(UInt32(0x06054b50))
        out.appendLE(UInt16(0))
        out.appendLE(UInt16(0))
        out.appendLE(UInt16(entries.count))
        out.appendLE(UInt16(entries.count))
        out.appendLE(cdSize)
        out.appendLE(cdStart)
        out.appendLE(UInt16(0))
        return out
    }
}

public enum ZipReader {
    public enum Failure: Error { case notAZip, unsupported(String), corrupt(String) }

    /// Reads a ZIP of stored entries into path → bytes, checking every CRC.
    public static func entries(_ zip: Data) throws -> [String: Data] {
        let bytes = [UInt8](zip)
        func u16(_ o: Int) -> Int { Int(bytes[o]) | Int(bytes[o + 1]) << 8 }
        func u32(_ o: Int) -> Int { u16(o) | u16(o + 2) << 16 }
        guard bytes.count >= 22 else { throw Failure.notAZip }
        var eocd = -1
        var i = bytes.count - 22
        while i >= max(0, bytes.count - 65_557) {
            if u32(i) == 0x06054b50 { eocd = i; break }
            i -= 1
        }
        guard eocd >= 0 else { throw Failure.notAZip }
        let count = u16(eocd + 10)
        var p = u32(eocd + 16)
        var result: [String: Data] = [:]
        for _ in 0..<count {
            guard p + 46 <= bytes.count, u32(p) == 0x02014b50 else { throw Failure.corrupt("central directory") }
            let method = u16(p + 10)
            let crc = UInt32(u32(p + 16))
            let csize = u32(p + 20)
            let nameLen = u16(p + 28), extraLen = u16(p + 30), commentLen = u16(p + 32)
            let local = u32(p + 42)
            let name = String(decoding: bytes[(p + 46)..<(p + 46 + nameLen)], as: UTF8.self)
            guard method == 0 else { throw Failure.unsupported(name) }
            let lNameLen = u16(local + 26), lExtraLen = u16(local + 28)
            let start = local + 30 + lNameLen + lExtraLen
            guard start + csize <= bytes.count else { throw Failure.corrupt(name) }
            let content = Data(bytes[start..<(start + csize)])
            guard CRC32.checksum(content) == crc else { throw Failure.corrupt("CRC of \(name)") }
            result[name] = content
            p += 46 + nameLen + extraLen + commentLen
        }
        return result
    }
}

enum CRC32 {
    static let table: [UInt32] = (0..<256).map { n -> UInt32 in
        var c = UInt32(n)
        for _ in 0..<8 { c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1 }
        return c
    }

    static func checksum(_ data: Data) -> UInt32 {
        var c: UInt32 = 0xFFFF_FFFF
        data.withUnsafeBytes { (buf: UnsafeRawBufferPointer) in
            for b in buf { c = table[Int((c ^ UInt32(b)) & 0xFF)] ^ (c >> 8) }
        }
        return c ^ 0xFFFF_FFFF
    }
}

extension Data {
    mutating func appendLE<T: FixedWidthInteger>(_ v: T) {
        var le = v.littleEndian
        Swift.withUnsafeBytes(of: &le) { append(contentsOf: $0) }
    }
}
