import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Pictures come from strangers: they are measured before they are unpacked, and never unpacked larger than they are shown.
public enum Pictures {
    public static let mostPixels = 100_000_000, mostBytes = 200 << 20, mostSide = 3_840
    static let kinds: [String: String] = [UTType.png.identifier: "png", UTType.jpeg.identifier: "jpeg", UTType.gif.identifier: "gif", UTType.tiff.identifier: "tiff"]

    public struct Facts: Equatable, Sendable { public let width, height: Int; public let kind: String; let isTurned: Bool; let dpi: Double }

    public static func id(_ d: Data) -> ID { String(SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined().prefix(32)) }

    /// The ending of the file, from its first bytes. nil for kinds that PowerPoint does not have.
    public static func ending(_ d: Data) -> String? {
        let b = [UInt8](d.prefix(48))
        func starts(_ x: [UInt8]) -> Bool { b.starts(with: x) }
        if starts([0x89, 0x50, 0x4E, 0x47]) { return "png" }
        if starts([0xFF, 0xD8, 0xFF]) { return "jpeg" }
        if starts([0x47, 0x49, 0x46, 0x38]) { return "gif" }
        if starts([0x49, 0x49, 0x2A, 0]) || starts([0x4D, 0x4D, 0, 0x2A]) { return "tiff" }
        if starts([0x42, 0x4D]) { return "bmp" }
        if starts([1, 0, 0, 0]), b.count >= 44, b[40..<44].elementsEqual([0x20, 0x45, 0x4D, 0x46]) { return "emf" }
        if starts([0xD7, 0xCD, 0xC6, 0x9A]) || starts([1, 0, 9, 0]) { return "wmf" }
        return nil
    }

    private static func source(_ d: Data) -> CGImageSource? { CGImageSourceCreateWithData(d as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) }

    /// What it is, without unpacking it. `kind` is empty for kinds that PowerPoint does not know everywhere.
    public static func facts(_ d: Data) throws(Trouble) -> Facts {
        guard d.count <= mostBytes else { throw .refused("The picture is larger than 200 MB.") }
        guard let s = source(d), CGImageSourceGetCount(s) > 0, let type = CGImageSourceGetType(s) as String?, let p = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any],
              let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int, w > 0, h > 0 else { throw .refused("This is not a picture that can be shown.") }
        guard w <= mostPixels / h else { throw .refused("The picture has more than 100 megapixels.") }
        let turn = p[kCGImagePropertyOrientation] as? Int ?? 1
        return Facts(width: turn > 4 ? h : w, height: turn > 4 ? w : h, kind: kinds[type] ?? "", isTurned: turn != 1, dpi: (p[kCGImagePropertyDPIWidth] as? Double).flatMap { $0 >= 30 && $0 <= 2_400 ? $0 : nil } ?? 72)
    }

    /// A picture somebody adds: kept as it is, or made into a JPEG or PNG when PowerPoint would not show it, or not upright.
    public static func prepared(_ d: Data) throws(Trouble) -> (id: ID, data: Data, size: CGSize) {
        let f = try facts(d)
        if !f.kind.isEmpty, !f.isTurned { return (id(d), d, CGSize(width: Double(f.width) * 72 / f.dpi, height: Double(f.height) * 72 / f.dpi)) }
        guard let i = unpack(d, most: 8_000) else { throw .refused("The picture cannot be read.") }
        let isClear = ![.none, .noneSkipLast, .noneSkipFirst].contains(i.alphaInfo), out = NSMutableData()
        guard let to = CGImageDestinationCreateWithData(out, (isClear ? UTType.png : .jpeg).identifier as CFString, 1, nil) else { throw .refused("The picture cannot be read.") }
        CGImageDestinationAddImage(to, i, [kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary)
        guard CGImageDestinationFinalize(to) else { throw .refused("The picture cannot be read.") }
        let new = out as Data
        return (id(new), new, CGSize(width: Double(f.width) * 72 / f.dpi, height: Double(f.height) * 72 / f.dpi))
    }

    private static func unpack(_ d: Data, most: Int) -> CGImage? {
        guard let s = source(d) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: most, kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
    }

    private final class Held { let image: CGImage?; init(_ i: CGImage?) { image = i } }
    private final class Store: @unchecked Sendable { let cache = NSCache<NSString, Held>(); init() { cache.totalCostLimit = 700 << 20 } }
    private static let store = Store()

    /// The picture, large enough for `side` pixels. nil when it cannot be read.
    public static func image(_ id: ID, _ d: Data?, side: Double = Double(mostSide)) -> CGImage? {
        guard let d else { return nil }
        // Three sizes are enough: lists, windows, full screens
        let most = side <= 400 ? 400 : side <= 1_600 ? 1_600 : mostSide, key = "\(id) \(most)" as NSString
        if let h = store.cache.object(forKey: key) { return h.image }
        let i = (try? facts(d)) == nil ? nil : unpack(d, most: most)
        store.cache.setObject(Held(i), forKey: key, cost: (i?.width ?? 0) * (i?.height ?? 0) * 4 + 1)
        return i
    }
}
