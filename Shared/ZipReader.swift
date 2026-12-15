import Compression
import Foundation

/// A small reader for .zip files (iOS has no public unzip API). Handles the two
/// methods WhatsApp and most phones use — stored (0) and deflate (8) — plus Zip64
/// sizes. Streams from disk in chunks, so a 2 GB export never sits in memory
/// (a share extension only gets ~120 MB).
struct ZipReader {
    struct Entry {
        let name: String            // path inside the zip
        let method: UInt16
        let compressedSize: UInt64
        let size: UInt64
        let crc: UInt32
        let localHeaderOffset: UInt64
        var isDirectory: Bool { name.hasSuffix("/") }
        /// Last path component, with nothing that could climb out of a folder.
        var fileName: String { (name as NSString).lastPathComponent }
    }

    struct ZipError: LocalizedError {
        let text: String
        init(_ t: String) { text = t }
        var errorDescription: String? { text }
    }

    let url: URL
    let entries: [Entry]

    init(url: URL) throws {
        self.url = url
        let h = try FileHandle(forReadingFrom: url)
        defer { try? h.close() }
        let fileSize = try h.seekToEnd()

        // End of central directory: in the last 64 KiB + 22 bytes.
        let tailLen = min(fileSize, 65_557)
        try h.seek(toOffset: fileSize - tailLen)
        let tail = try h.read(upToCount: Int(tailLen)) ?? Data()
        guard let eocd = Self.lastIndex(of: [0x50, 0x4b, 0x05, 0x06], in: tail) else { throw ZipError("not a zip file") }
        var count = UInt64(tail.u16(eocd + 10))
        var cdSize = UInt64(tail.u32(eocd + 12))
        var cdOffset = UInt64(tail.u32(eocd + 16))

        // Zip64: the locator sits just before the EOCD.
        if eocd >= 20, tail.u32(eocd - 20) == 0x07064b50 {
            let z64Offset = tail.u64(eocd - 20 + 8)
            try h.seek(toOffset: z64Offset)
            let z = try h.read(upToCount: 56) ?? Data()
            if z.count >= 56, z.u32(0) == 0x06064b50 {
                count = z.u64(32)
                cdSize = z.u64(40)
                cdOffset = z.u64(48)
            }
        }
        guard cdOffset + cdSize <= fileSize, cdSize < 512 * 1024 * 1024 else { throw ZipError("broken zip directory") }
        try h.seek(toOffset: cdOffset)
        let cd = try h.read(upToCount: Int(cdSize)) ?? Data()

        var list: [Entry] = []
        var p = 0
        for _ in 0..<count {
            guard p + 46 <= cd.count, cd.u32(p) == 0x02014b50 else { break }
            let flags = cd.u16(p + 8)
            let method = cd.u16(p + 10)
            let crc = cd.u32(p + 16)
            var csize = UInt64(cd.u32(p + 20))
            var usize = UInt64(cd.u32(p + 24))
            let nameLen = Int(cd.u16(p + 28))
            let extraLen = Int(cd.u16(p + 30))
            let commentLen = Int(cd.u16(p + 32))
            var offset = UInt64(cd.u32(p + 42))
            guard p + 46 + nameLen + extraLen <= cd.count else { break }
            let nameData = cd.subdata(in: (p + 46)..<(p + 46 + nameLen))
            let name = (flags & 0x800 != 0 ? String(data: nameData, encoding: .utf8) : nil)
                ?? String(data: nameData, encoding: .utf8)
                ?? String(data: nameData, encoding: .isoLatin1) ?? "file"
            // Zip64 extra field: only the values that were 0xFFFFFFFF are present, in this order.
            var e = p + 46 + nameLen
            let extraEnd = e + extraLen
            while e + 4 <= extraEnd {
                let id = cd.u16(e), len = Int(cd.u16(e + 2))
                if id == 0x0001 {
                    var q = e + 4
                    if usize == 0xFFFF_FFFF, q + 8 <= e + 4 + len { usize = cd.u64(q); q += 8 }
                    if csize == 0xFFFF_FFFF, q + 8 <= e + 4 + len { csize = cd.u64(q); q += 8 }
                    if offset == 0xFFFF_FFFF, q + 8 <= e + 4 + len { offset = cd.u64(q); q += 8 }
                }
                e += 4 + len
            }
            list.append(Entry(name: name, method: method, compressedSize: csize, size: usize, crc: crc, localHeaderOffset: offset))
            p += 46 + nameLen + extraLen + commentLen
        }
        entries = list
    }

    /// Writes one entry to `dest` (overwriting nothing: `dest` must not exist yet).
    func extract(_ entry: Entry, to dest: URL) throws {
        guard entry.method == 0 || entry.method == 8 else { throw ZipError("unsupported compression in \(entry.name)") }
        let h = try FileHandle(forReadingFrom: url)
        defer { try? h.close() }
        try h.seek(toOffset: entry.localHeaderOffset)
        let local = try h.read(upToCount: 30) ?? Data()
        guard local.count == 30, local.u32(0) == 0x04034b50 else { throw ZipError("broken entry \(entry.name)") }
        let dataStart = entry.localHeaderOffset + 30 + UInt64(local.u16(26)) + UInt64(local.u16(28))
        try h.seek(toOffset: dataStart)

        guard FileManager.default.createFile(atPath: dest.path, contents: nil) else { throw ZipError("cannot write \(dest.lastPathComponent)") }
        let out = try FileHandle(forWritingTo: dest)
        defer { try? out.close() }
        var crc = CRC32()
        var remaining = entry.compressedSize
        let chunk = 1 << 20

        // Every chunk is read inside its own autorelease pool. Without it, FileHandle's
        // buffers pile up until the whole entry is done, and a few hundred MB of video
        // gets the share extension (~120 MB limit) killed by iOS.
        if entry.method == 0 {
            while remaining > 0 {
                let more = try autoreleasepool { () throws -> Bool in
                    guard let d = try h.read(upToCount: Int(min(UInt64(chunk), remaining))), !d.isEmpty else { return false }
                    remaining -= UInt64(d.count)
                    crc.update(d)
                    try out.write(contentsOf: d)
                    return true
                }
                if !more { break }
            }
        } else {
            // COMPRESSION_ZLIB is raw deflate (no zlib header), which is what zip stores.
            let filter = try InputFilter<Data>(.decompress, using: .zlib) { (wanted: Int) -> Data? in
                guard remaining > 0 else { return nil }
                let d = try h.read(upToCount: Int(min(UInt64(wanted), remaining))) ?? Data()
                remaining -= UInt64(d.count)
                return d.isEmpty ? nil : d
            }
            while try autoreleasepool(invoking: { () throws -> Bool in
                guard let d = try filter.readData(ofLength: chunk), !d.isEmpty else { return false }
                crc.update(d)
                try out.write(contentsOf: d)
                return true
            }) {}
        }
        if crc.value != entry.crc { throw ZipError("checksum mismatch in \(entry.name)") }
    }

    private static func lastIndex(of sig: [UInt8], in d: Data) -> Int? {
        guard d.count >= 22 else { return nil }
        var i = d.count - 22
        while i >= 0 {
            if d[d.startIndex + i] == sig[0], d[d.startIndex + i + 1] == sig[1],
               d[d.startIndex + i + 2] == sig[2], d[d.startIndex + i + 3] == sig[3] { return i }
            i -= 1
        }
        return nil
    }
}

struct CRC32 {
    private static let table: [UInt32] = (0..<256).map { n in
        var c = UInt32(n)
        for _ in 0..<8 { c = c & 1 != 0 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
        return c
    }
    private var crc: UInt32 = 0xFFFF_FFFF
    mutating func update(_ d: Data) {
        var c = crc
        d.withUnsafeBytes { (buf: UnsafeRawBufferPointer) in
            for b in buf { c = Self.table[Int((c ^ UInt32(b)) & 0xFF)] ^ (c >> 8) }
        }
        crc = c
    }
    var value: UInt32 { crc ^ 0xFFFF_FFFF }
}

private extension Data {
    func byte(_ i: Int) -> UInt64 { UInt64(self[startIndex + i]) }
    func u16(_ i: Int) -> UInt16 { UInt16(byte(i) | byte(i + 1) << 8) }
    func u32(_ i: Int) -> UInt32 { UInt32(byte(i) | byte(i + 1) << 8 | byte(i + 2) << 16 | byte(i + 3) << 24) }
    func u64(_ i: Int) -> UInt64 { UInt64(u32(i)) | UInt64(u32(i + 4)) << 32 }
}
