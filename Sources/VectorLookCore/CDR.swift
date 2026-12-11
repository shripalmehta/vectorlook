import Foundation

/// Minimal ZIP central-directory reader (stored + deflate entries).
public struct ZipArchive {
    public struct Entry {
        public let name: String
        public let method: Int
        public let compressedSize: Int
        public let uncompressedSize: Int
        let localHeaderOffset: Int
    }

    let bytes: [UInt8]
    public let entries: [Entry]

    public static func isZip(_ bytes: [UInt8]) -> Bool {
        bytes.count >= 4 && bytes[0] == 0x50 && bytes[1] == 0x4B && bytes[2] == 0x03 && bytes[3] == 0x04
    }

    public init?(bytes: [UInt8]) {
        self.bytes = bytes
        func u16(_ o: Int) -> Int { Int(bytes[o]) | Int(bytes[o + 1]) << 8 }
        func u32(_ o: Int) -> Int { u16(o) | u16(o + 2) << 16 }
        guard bytes.count >= 22 else { return nil }
        // End of central directory record: scan back over a possible comment.
        var eocd = -1
        var i = bytes.count - 22
        let stop = max(0, bytes.count - 22 - 0xFFFF)
        while i >= stop {
            if bytes[i] == 0x50, bytes[i + 1] == 0x4B, bytes[i + 2] == 0x05, bytes[i + 3] == 0x06 { eocd = i; break }
            i -= 1
        }
        guard eocd >= 0 else { return nil }
        let total = u16(eocd + 10)
        var p = u32(eocd + 16)
        var list: [Entry] = []
        for _ in 0..<total {
            guard p + 46 <= bytes.count, u32(p) == 0x02014B50 else { break }
            let method = u16(p + 10)
            let csize = u32(p + 20), usize = u32(p + 24)
            let nlen = u16(p + 28), xlen = u16(p + 30), clen = u16(p + 32)
            let off = u32(p + 42)
            guard p + 46 + nlen <= bytes.count else { break }
            let name = String(decoding: bytes[(p + 46)..<(p + 46 + nlen)], as: UTF8.self)
            list.append(Entry(name: name, method: method, compressedSize: csize, uncompressedSize: usize, localHeaderOffset: off))
            p += 46 + nlen + xlen + clen
        }
        entries = list
    }

    public func data(for entry: Entry) throws -> [UInt8] {
        let o = entry.localHeaderOffset
        guard o + 30 <= bytes.count else { throw Inflate.Failure.truncated }
        let nlen = Int(bytes[o + 26]) | Int(bytes[o + 27]) << 8
        let xlen = Int(bytes[o + 28]) | Int(bytes[o + 29]) << 8
        let start = o + 30 + nlen + xlen
        guard start + entry.compressedSize <= bytes.count else { throw Inflate.Failure.truncated }
        let raw = Array(bytes[start..<(start + entry.compressedSize)])
        switch entry.method {
        case 0: return raw
        case 8: return try Inflate.decompress(raw, expectedSize: entry.uncompressedSize)
        default: throw Inflate.Failure.badBlockType
        }
    }
}

/// What we could learn from a CorelDRAW file without a full CDR renderer.
public struct CDRInfo {
    public enum Container: String { case zip = "ZIP (CorelDRAW X4 or newer)", riff = "RIFF (CorelDRAW 3 – X3)" }
    public enum ImageFormat: String { case bmp, png, jpeg }

    public var container: Container
    /// e.g. "X3 (13)", from the RIFF form type or the ZIP's inner RIFF stream.
    public var version: String?
    /// The embedded preview, already a complete image file (BMP files get their header added).
    public var previewImage: Data?
    public var previewFormat: ImageFormat?
    public var previewSource: String?
}

public enum CDRError: Error, CustomStringConvertible {
    case notACDR
    public var description: String { "This file is not a CorelDRAW .cdr document." }
}

/// Extracts the thumbnail CorelDRAW embeds in .cdr files.
///
/// * CorelDRAW X4+ (`.cdr` is a ZIP): `metadata/thumbnails/thumbnail.bmp` (or any
///   preview/thumbnail image inside the archive; the largest one wins).
/// * CorelDRAW 3 – X3 (`.cdr` is RIFF `CDRx`): the `DISP` chunk, which holds a
///   Windows DIB without a file header.
public enum CDRReader {

    public static func read(url: URL) throws -> CDRInfo {
        try read(data: Data(contentsOf: url, options: .mappedIfSafe))
    }

    public static func read(data: Data) throws -> CDRInfo {
        let bytes = [UInt8](data)
        if ZipArchive.isZip(bytes) { return try readZip(bytes) }
        if bytes.count >= 12, bytes[0..<4] == [0x52, 0x49, 0x46, 0x46] /* RIFF */ {
            return try readRIFF(bytes)
        }
        throw CDRError.notACDR
    }

    // MARK: ZIP (X4+)

    static func readZip(_ bytes: [UInt8]) throws -> CDRInfo {
        guard let zip = ZipArchive(bytes: bytes) else { throw CDRError.notACDR }
        var info = CDRInfo(container: .zip)

        // Version: the main RIFF stream is content/riffData.cdr (X4–X5) or root.dat (X6+).
        if let riffEntry = zip.entries.first(where: {
            let n = $0.name.lowercased()
            return n.hasSuffix("riffdata.cdr") || n.hasSuffix("root.dat")
        }), let head = try? zip.data(for: riffEntry), head.count >= 12 {
            info.version = versionName(formByte: head[11])
        }

        let candidates = zip.entries.filter { e in
            let n = e.name.lowercased()
            let isImage = n.hasSuffix(".bmp") || n.hasSuffix(".png") || n.hasSuffix(".jpg") || n.hasSuffix(".jpeg")
            return isImage && (n.contains("thumbnail") || n.contains("preview"))
        }.sorted { $0.uncompressedSize > $1.uncompressedSize }

        for entry in candidates {
            guard let raw = try? zip.data(for: entry), let (img, fmt) = normalizeImage(raw) else { continue }
            info.previewImage = img
            info.previewFormat = fmt
            info.previewSource = entry.name
            break
        }
        if zip.entries.isEmpty { throw CDRError.notACDR }
        return info
    }

    // MARK: RIFF (CDR 3 – X3)

    static func readRIFF(_ bytes: [UInt8]) throws -> CDRInfo {
        // Form type is "CDR" + version char ("CDR7", "CDRC" = X3, "CDRD" = X4...).
        guard bytes[8] == 0x43, bytes[9] == 0x44, bytes[10] == 0x52 else { throw CDRError.notACDR }
        var info = CDRInfo(container: .riff)
        info.version = versionName(formByte: bytes[11])
        if let disp = findChunk("DISP", in: bytes, from: 12, to: bytes.count, depth: 0),
           let bmp = dibToBMP(Array(bytes[disp])) {
            info.previewImage = Data(bmp)
            info.previewFormat = .bmp
            info.previewSource = "DISP chunk"
        }
        return info
    }

    static func findChunk(_ id: String, in b: [UInt8], from: Int, to: Int, depth: Int) -> Range<Int>? {
        let want = Array(id.utf8)
        var p = from
        while p + 8 <= to {
            let cid = Array(b[p..<(p + 4)])
            let size = Int(b[p + 4]) | Int(b[p + 5]) << 8 | Int(b[p + 6]) << 16 | Int(b[p + 7]) << 24
            let start = p + 8
            let end = min(to, start + size)
            if cid == want { return start..<end }
            if (cid == Array("LIST".utf8) || cid == Array("RIFF".utf8)) && depth < 8 && end - start > 4 {
                if let r = findChunk(id, in: b, from: start + 4, to: end, depth: depth + 1) { return r }
            }
            guard size >= 0, end > p else { break }
            p = end + (size & 1)
        }
        return nil
    }

    // MARK: Images

    static func normalizeImage(_ raw: [UInt8]) -> (Data, CDRInfo.ImageFormat)? {
        if raw.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return (Data(raw), .png) }
        if raw.starts(with: [0xFF, 0xD8, 0xFF]) { return (Data(raw), .jpeg) }
        if raw.starts(with: [0x42, 0x4D]) { return (Data(raw), .bmp) }
        if let bmp = dibToBMP(raw) { return (Data(bmp), .bmp) }
        return nil
    }

    /// Wrap a headerless Windows DIB in a BITMAPFILEHEADER. The DIB may be
    /// preceded by a few bytes, so look for a plausible BITMAPINFOHEADER.
    public static func dibToBMP(_ d: [UInt8]) -> [UInt8]? {
        if d.starts(with: [0x42, 0x4D]) { return d }
        func u16(_ o: Int) -> Int { Int(d[o]) | Int(d[o + 1]) << 8 }
        func u32(_ o: Int) -> Int { u16(o) | u16(o + 2) << 16 }
        func i32(_ o: Int) -> Int { Int(Int32(truncatingIfNeeded: UInt32(u32(o)))) }
        for skip in stride(from: 0, through: 16, by: 2) {
            // a BMP file header may also be embedded a few bytes in
            if skip + 2 <= d.count, d[skip] == 0x42, d[skip + 1] == 0x4D, skip + 14 + 40 <= d.count, u32(skip + 14) == 40 {
                return Array(d[skip...])
            }
            guard skip + 40 <= d.count else { break }
            let hsize = u32(skip)
            guard hsize == 40 || hsize == 108 || hsize == 124 else { continue }
            let w = i32(skip + 4), h = i32(skip + 8)
            let planes = u16(skip + 12), bpp = u16(skip + 14), compression = u32(skip + 16)
            guard planes == 1, [1, 4, 8, 16, 24, 32].contains(bpp), w > 0, w < 20000, h != 0, abs(h) < 20000 else { continue }
            var colors = u32(skip + 32)
            if colors == 0 && bpp <= 8 { colors = 1 << bpp }
            var palette = colors * 4
            if hsize == 40 && compression == 3 { palette += 12 } // BI_BITFIELDS masks
            let dib = Array(d[skip...])
            let fileSize = 14 + dib.count
            let offset = 14 + hsize + palette
            guard offset < fileSize else { continue }
            var header: [UInt8] = [0x42, 0x4D]
            for v in [fileSize, 0, offset] {
                header += [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8((v >> 24) & 0xFF)]
            }
            // reserved is two u16 = one u32 (the 0 above); total header is 14 bytes
            return header + dib
        }
        return nil
    }

    /// "CDR" + one character: '1'...'9' or 'A' = 10, 'B' = 11, ... (libcdr's scheme).
    static func versionName(formByte b: UInt8) -> String? {
        let num: Int
        switch b {
        case 0x31...0x39: num = Int(b) - 0x30
        case 0x41...0x5A: num = Int(b) - 0x41 + 10
        default: return nil
        }
        switch num {
        case 13...18: return "X\(num - 10) (v\(num))"
        case 19...: return "\(num + 1998) (v\(num))"
        default: return "\(num)"
        }
    }
}
