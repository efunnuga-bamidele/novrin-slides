import Compression
import Foundation

/// The container of our own and of PowerPoint files. Believes nothing it says about itself.
struct Zip {
    static let parts = 10_000, unpacked = 1_000_000_000

    struct Entry { let name: String; let method: Int; let crc: UInt32; let packed: Int; let offset: Int }
    let data: Data
    private(set) var entries: [String: Entry] = [:]
    /// The names as they stand in the file. `entries` has them in small letters, as PowerPoint does not tell them apart.
    private(set) var names: [String] = []
    /// What may still come out.
    private var room: Int

    private static let broken = Trouble.damaged("The file is damaged or not complete. It was not changed.")

    init(_ data: Data, room: Int = Zip.unpacked) throws(Trouble) {
        self.data = Data(data)
        self.room = room
        let d = self.data
        func n(_ at: Int, _ size: Int) throws(Trouble) -> Int {
            guard at >= 0, size <= d.count, at <= d.count - size else { throw Self.broken }
            var x: UInt64 = 0
            for k in (0..<size).reversed() { x = x << 8 | UInt64(d[at + k]) }
            guard x <= UInt64(Int.max) else { throw Self.broken }
            return Int(x)
        }
        // The list of contents stands at the end, before a comment
        guard d.count >= 22, try n(0, 2) == 0x4B50 else { throw .damaged("This is not a presentation.") }
        var end = d.count - 22
        let stop = max(0, end - 65_535)
        while end >= stop, try n(end, 4) != 0x0605_4B50 { end -= 1 }
        guard end >= stop else { throw Self.broken }
        var count = try n(end + 10, 2), size = try n(end + 12, 4), at = try n(end + 16, 4)
        guard [0, 0xFFFF].contains(try n(end + 4, 2)) else { throw Self.broken }
        if count == 0xFFFF || size == 0xFFFF_FFFF || at == 0xFFFF_FFFF, end >= 20, try n(end - 20, 4) == 0x0706_4B50 {
            let big = try n(end - 12, 8)
            guard big < d.count, try n(big, 4) == 0x0606_4B50 else { throw Self.broken }
            count = try n(big + 32, 8); size = try n(big + 40, 8); at = try n(big + 48, 8)
        }
        guard count <= Self.parts else { throw .damaged("The file has more than 10,000 parts. That is more than Novrin Slides opens.") }
        guard size <= d.count, at <= d.count - size else { throw Self.broken }
        for _ in 0..<count {
            guard try n(at, 4) == 0x0201_4B50 else { throw Self.broken }
            let flags = try n(at + 8, 2), nameLength = try n(at + 28, 2), extra = try n(at + 30, 2), comment = try n(at + 32, 2)
            var packed = try n(at + 20, 4), full = try n(at + 24, 4), offset = try n(at + 42, 4)
            guard at + 46 + nameLength + extra + comment <= d.count else { throw Self.broken }
            let name = String(decoding: d[at + 46..<at + 46 + nameLength], as: UTF8.self)
            guard flags & 1 == 0 else { throw .damaged("The file is protected with a password. Novrin Slides cannot open it.") }
            // Large sizes stand in an extra field, in this order, only those that did not fit
            var x = at + 46 + nameLength
            let stop = x + extra
            while x + 4 <= stop {
                let id = try n(x, 2), length = try n(x + 2, 2)
                if id == 1 {
                    var p = x + 4
                    if full == 0xFFFF_FFFF { full = try n(p, 8); p += 8 }
                    if packed == 0xFFFF_FFFF { packed = try n(p, 8); p += 8 }
                    if offset == 0xFFFF_FFFF { offset = try n(p, 8) }
                }
                x += 4 + length
            }
            let entry = Entry(name: name, method: try n(at + 10, 2), crc: UInt32(try n(at + 16, 4)), packed: packed, offset: offset)
            at += 46 + nameLength + extra + comment
            if name.hasSuffix("/") { continue }
            // Two parts with one name: programs would disagree which is meant
            guard entries.updateValue(entry, forKey: name.lowercased()) == nil else { throw Self.broken }
            names.append(name)
        }
    }

    func has(_ name: String) -> Bool { entries[name.lowercased()] != nil }

    /// The contents of a part. Counts what really comes out, and compares the checksum.
    mutating func read(_ name: String) throws(Trouble) -> Data? {
        guard let e = entries[name.lowercased()] else { return nil }
        guard e.offset >= 0, e.offset <= data.count - 30, data[e.offset] == 0x50, data[e.offset + 1] == 0x4B, data[e.offset + 2] == 3, data[e.offset + 3] == 4 else { throw Self.broken }
        let start = e.offset + 30 + Int(data[e.offset + 26]) + Int(data[e.offset + 27]) << 8 + Int(data[e.offset + 28]) + Int(data[e.offset + 29]) << 8
        guard start <= data.count, e.packed >= 0, e.packed <= data.count - start else { throw Self.broken }
        let packed = data[start..<start + e.packed], out: Data
        switch e.method {
        case 0:
            guard packed.count <= room else { throw Self.tooLarge }
            out = Data(packed)
        case 8: out = try Self.inflate(packed, most: room)
        default: throw .damaged("The file is packed in a way that Novrin Slides does not know.")
        }
        guard CRC.of(out) == e.crc else { throw Self.broken }
        room -= out.count
        return out
    }
    private static let tooLarge = Trouble.damaged("Unpacked, the file is larger than 1 GB. That is more than Novrin Slides opens.")

    private static func inflate(_ d: Data, most: Int) throws(Trouble) -> Data {
        let size = 1 << 18
        let stream = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1), buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: size)
        defer { stream.deallocate(); buffer.deallocate() }
        guard compression_stream_init(stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else { throw broken }
        defer { compression_stream_destroy(stream) }
        let r: Result<Data, Trouble> = d.withUnsafeBytes { raw in
            guard let p = raw.bindMemory(to: UInt8.self).baseAddress else { return .failure(broken) }
            var out = Data()
            stream.pointee.src_ptr = p; stream.pointee.src_size = raw.count
            while true {
                stream.pointee.dst_ptr = buffer; stream.pointee.dst_size = size
                let status = compression_stream_process(stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue)), got = size - stream.pointee.dst_size
                if out.count + got > most { return .failure(tooLarge) }
                out.append(buffer, count: got)
                switch status {
                case COMPRESSION_STATUS_END: return .success(out)
                case COMPRESSION_STATUS_OK: if got == 0 { return .failure(broken) }
                default: return .failure(broken)
                }
            }
        }
        return try r.get()
    }

    // MARK: Writing

    /// Pictures are packed already, so they go in as they are.
    static func write(_ parts: [(name: String, data: Data)]) throws(Trouble) -> Data {
        var out = Data(), list = Data()
        func put(_ d: inout Data, _ x: Int, _ size: Int) { for k in 0..<size { d.append(UInt8(truncatingIfNeeded: x >> (8 * k))) } }
        for p in parts {
            let crc = CRC.of(p.data), name = Array(p.name.utf8)
            var packed = p.data, method = 0
            if !["png", "jpeg", "jpg", "gif"].contains((p.name as NSString).pathExtension), !p.name.hasPrefix("pictures/") {
                var room = [UInt8](repeating: 0, count: p.data.count + 1_024)
                let n = p.data.withUnsafeBytes { raw in raw.bindMemory(to: UInt8.self).baseAddress.map { compression_encode_buffer(&room, room.count, $0, raw.count, nil, COMPRESSION_ZLIB) } ?? 0 }
                if n > 0, n < p.data.count { packed = Data(room[..<n]); method = 8 }
            }
            guard p.data.count < 0xFFFF_FFFF, out.count + packed.count < 0xFFFF_0000 else { throw .refused("The file would be too large.") }
            // The same work gives the same file: every part has the date 1 January 1980
            func head(_ d: inout Data) { put(&d, 20, 2); put(&d, 0x800, 2); put(&d, method, 2); put(&d, 0, 2); put(&d, 0x21, 2); put(&d, Int(crc), 4); put(&d, packed.count, 4); put(&d, p.data.count, 4); put(&d, name.count, 2); put(&d, 0, 2) }
            let at = out.count
            put(&out, 0x0403_4B50, 4); head(&out); out.append(contentsOf: name); out.append(packed)
            put(&list, 0x0201_4B50, 4); put(&list, 20, 2); head(&list); put(&list, 0, 2); put(&list, 0, 2); put(&list, 0, 2); put(&list, 0, 4); put(&list, at, 4); list.append(contentsOf: name)
        }
        let at = out.count
        out.append(list)
        put(&out, 0x0605_4B50, 4); put(&out, 0, 4); put(&out, parts.count, 2); put(&out, parts.count, 2); put(&out, list.count, 4); put(&out, at, 4); put(&out, 0, 2)
        return out
    }
}

/// The checksum of ZIP files.
enum CRC {
    /// Eight tables, for eight bytes at a time.
    private static let tables: [[UInt32]] = {
        var t = [[UInt32]](repeating: [UInt32](repeating: 0, count: 256), count: 8)
        for n in 0..<256 { var c = UInt32(n); for _ in 0..<8 { c = c & 1 == 1 ? 0xEDB8_8320 ^ c >> 1 : c >> 1 }; t[0][n] = c }
        for n in 0..<256 { for k in 1..<8 { t[k][n] = t[0][Int(t[k - 1][n] & 0xFF)] ^ t[k - 1][n] >> 8 } }
        return t
    }()
    private static let flat = tables.flatMap { $0 }
    static func of(_ d: Data) -> UInt32 {
        flat.withUnsafeBufferPointer { t in
            d.withUnsafeBytes { raw in
                var c: UInt32 = 0xFFFF_FFFF, n = 0
                let u = raw.bindMemory(to: UInt8.self), count = u.count
                while n + 8 <= count {
                    let a = c ^ (UInt32(u[n]) | UInt32(u[n + 1]) << 8 | UInt32(u[n + 2]) << 16 | UInt32(u[n + 3]) << 24)
                    let x = t[1792 + Int(a & 0xFF)] ^ t[1536 + Int(a >> 8 & 0xFF)] ^ t[1280 + Int(a >> 16 & 0xFF)] ^ t[1024 + Int(a >> 24)]
                    c = x ^ t[768 + Int(u[n + 4])] ^ t[512 + Int(u[n + 5])] ^ t[256 + Int(u[n + 6])] ^ t[Int(u[n + 7])]
                    n += 8
                }
                while n < count { c = t[Int((c ^ UInt32(u[n])) & 0xFF)] ^ c >> 8; n += 1 }
                return ~c
            }
        }
    }
}
