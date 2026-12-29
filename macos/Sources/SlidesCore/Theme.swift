import CoreGraphics
import Foundation

public struct RGB: Equatable, Hashable, Codable, Sendable {
    public var hex: UInt32
    public init(_ hex: UInt32) { self.hex = hex & 0xFFFFFF }
    public init?(_ text: some StringProtocol) {
        let t = text.hasPrefix("#") ? text.dropFirst() : text[...]
        guard t.utf8.count == 6, t.allSatisfy(\.isHexDigit), let v = UInt32(t, radix: 16) else { return nil }
        hex = v
    }
    public init(red: Double, green: Double, blue: Double) {
        func b(_ v: Double) -> UInt32 { UInt32(min(max(v.isFinite ? v : 0, 0), 1) * 255 + 0.5) }
        hex = b(red) << 16 | b(green) << 8 | b(blue)
    }
    public var red: Double { Double(hex >> 16 & 0xFF) / 255 }
    public var green: Double { Double(hex >> 8 & 0xFF) / 255 }
    public var blue: Double { Double(hex & 0xFF) / 255 }
    public var text: String { String(hex + 0x1000000, radix: 16).dropFirst().uppercased() }
    public init(from d: any Decoder) throws {
        let c = try d.singleValueContainer(), s = try c.decode(String.self)
        guard s.hasPrefix("#"), let v = RGB(s) else { throw DecodingError.dataCorruptedError(in: c, debugDescription: "colour") }
        self = v
    }
    public func encode(to e: any Encoder) throws { var c = e.singleValueContainer(); try c.encode("#" + text) }

    /// Brightness as the eye sees it, 0 to 1.
    public var brightness: Double {
        func l(_ v: Double) -> Double { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * l(red) + 0.7152 * l(green) + 0.0722 * l(blue)
    }
    /// How well two colours can be told apart, 1 to 21.
    public func contrast(_ o: RGB) -> Double { let a = brightness, b = o.brightness; return (max(a, b) + 0.05) / (min(a, b) + 0.05) }

    public var hsl: (h: Double, s: Double, l: Double) {
        let r = red, g = green, b = blue, high = max(r, g, b), low = min(r, g, b), l = (high + low) / 2, d = high - low
        guard d > 0 else { return (0, 0, l) }
        let s = l > 0.5 ? d / (2 - high - low) : d / (high + low)
        let h = high == r ? (g - b) / d + (g < b ? 6 : 0) : high == g ? (b - r) / d + 2 : (r - g) / d + 4
        return (h / 6, s, l)
    }
    public init(h: Double, s: Double, l: Double) {
        let s = min(max(s, 0), 1), l = min(max(l, 0), 1)
        guard s > 0 else { self.init(red: l, green: l, blue: l); return }
        let q = l < 0.5 ? l * (1 + s) : l + s - l * s, p = 2 * l - q
        func part(_ t: Double) -> Double {
            let t = t < 0 ? t + 1 : t > 1 ? t - 1 : t
            if t < 1.0 / 6 { return p + (q - p) * 6 * t }
            if t < 0.5 { return q }
            return t < 2.0 / 3 ? p + (q - p) * (2.0 / 3 - t) * 6 : p
        }
        self.init(red: part(h + 1.0 / 3), green: part(h), blue: part(h - 1.0 / 3))
    }
    /// As PowerPoint counts “lighter 40 %” and “darker 25 %”.
    public func shaded(_ percent: Int) -> RGB {
        guard percent != 0 else { return self }
        let c = hsl, p = Double(abs(percent)) / 100
        return RGB(h: c.h, s: c.s, l: percent > 0 ? c.l * (1 - p) + p : c.l * (1 - p))
    }
    /// That much of the colour in white, mixed as light mixes. So PowerPoint counts “tint”.
    public func tinted(_ k: Double) -> RGB {
        func mix(_ v: Double) -> Double { let l = (v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)) * k + 1 - k; return l <= 0.0031308 ? l * 12.92 : 1.055 * pow(l, 1 / 2.4) - 0.055 }
        return RGB(red: mix(red), green: mix(green), blue: mix(blue))
    }
    public func mixed(_ o: RGB, _ k: Double) -> RGB { RGB(red: red + (o.red - red) * k, green: green + (o.green - green) * k, blue: blue + (o.blue - blue) * k) }
    public func cg(_ opacity: Double = 1) -> CGColor { CGColor(srgbRed: red, green: green, blue: blue, alpha: opacity) }
}

public enum Slot: String, CaseIterable, Sendable {
    /// Background, text, second background, second text, and six for shapes and charts.
    case paper, ink, paper2, ink2, accent1, accent2, accent3, accent4, accent5, accent6, link, link2
    public static let accents: [Slot] = [.accent1, .accent2, .accent3, .accent4, .accent5, .accent6]
}

/// `accent1`, `ink+40` (lighter), `paper-25` (darker), `#FF0000@50` (half see-through).
public struct Colour: Equatable, Hashable, Codable, Sendable {
    public enum Base: Equatable, Hashable, Sendable { case slot(Slot), fixed(RGB) }
    public var base: Base
    /// -100 to 100.
    public var shade = 0
    /// 0 to 100.
    public var opacity = 100
    public init(_ s: Slot, _ shade: Int = 0, opacity: Int = 100) { base = .slot(s); self.shade = shade; self.opacity = opacity }
    public init(_ c: RGB, opacity: Int = 100) { base = .fixed(c); self.opacity = opacity }

    public var code: String {
        let name = switch base { case .slot(let s): s.rawValue; case .fixed(let c): "#" + c.text }
        return name + (shade == 0 ? "" : shade > 0 ? "+\(shade)" : "\(shade)") + (opacity == 100 ? "" : "@\(opacity)")
    }
    public init?(code: String) {
        var t = Substring(code)
        if let k = t.firstIndex(of: "@") { guard let o = Int(t[t.index(after: k)...]), 0...100 ~= o else { return nil }; opacity = o; t = t[..<k] }
        if let k = t.firstIndex(where: { $0 == "+" || $0 == "-" }) { guard let s = Int(t[k...]), -100...100 ~= s else { return nil }; shade = s; t = t[..<k] }
        if t.hasPrefix("#") { guard let c = RGB(t) else { return nil }; base = .fixed(c) } else { guard let s = Slot(rawValue: String(t)) else { return nil }; base = .slot(s) }
    }
    public init(from d: any Decoder) throws {
        let c = try d.singleValueContainer()
        guard let v = Colour(code: try c.decode(String.self)) else { throw DecodingError.dataCorruptedError(in: c, debugDescription: "colour") }
        self = v
    }
    public func encode(to e: any Encoder) throws { var c = e.singleValueContainer(); try c.encode(code) }
}

public struct Theme: Equatable, Codable, Sendable {
    public var id: ID
    public var name: String
    /// In the order of `Slot`.
    public var colours: [RGB]
    public var headFont, bodyFont: String
    public var background: Filling
    /// Drawn on every slide, under everything.
    public var behind: [Item] = []
    /// Text that is in no place, five levels.
    public var free: [LevelStyle]
    public var layouts: [SlideLayout]

    public subscript(_ s: Slot) -> RGB { colours[Slot.allCases.firstIndex(of: s)!] }
    public func rgb(_ c: Colour) -> RGB {
        let base = switch c.base { case .slot(let s): self[s]; case .fixed(let r): r }
        return base.shaded(c.shade)
    }
    public func cg(_ c: Colour) -> CGColor { rgb(c).cg(Double(c.opacity) / 100) }
    public func font(_ name: String) -> String { name == "+head" ? headFont : name == "+body" ? bodyFont : name }
    public var isDark: Bool { self[.paper].brightness < self[.ink].brightness }
    /// The first of these kinds that there is.
    public func layout(_ kinds: SlideLayout.Kind...) -> SlideLayout { for k in kinds { if let l = layouts.first(where: { $0.kind == k }) { return l } }; return layouts[0] }
}

public struct SlideLayout: Equatable, Codable, Identifiable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable { case title, content, columns, picture, section, titleOnly, empty, other }
    public var id: ID
    public var kind: Kind
    public var name: String
    public var places: [Place]
    public var background: Filling?
    /// Drawn on every slide with this layout, over what the theme draws.
    public var behind: [Item] = []
    /// Whether what the theme draws is seen too.
    public var showsTheme = true
}

public struct Place: Equatable, Codable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable { case title, subtitle, text, picture }
    public var id: ID
    public var kind: Kind
    public var x, y, width, height: Double
    public var box: TextBox
    /// Five, from the outermost.
    public var levels: [LevelStyle]
    public var frame: CGRect {
        get { CGRect(x: x, y: y, width: width, height: height) }
        set { x = newValue.minX; y = newValue.minY; width = newValue.width; height = newValue.height }
    }
    public init(_ id: ID, _ kind: Kind, _ r: CGRect, box: TextBox, levels: [LevelStyle]) { self.id = id; self.kind = kind; x = r.minX; y = r.minY; width = r.width; height = r.height; self.box = box; self.levels = levels }
    /// What an empty one says in the editor.
    public var prompt: String { switch kind { case .title: "Click to write a title"; case .subtitle: "Click to write a subtitle"; case .text: "Click to write"; case .picture: "Add a picture here" } }
    /// An item for it, empty.
    public var item: Item {
        var i = Item(.text, at: frame, place: id)
        i.box = box
        return i
    }
}

extension Deck {
    /// The looks text in an item starts from.
    public func levels(_ i: Item, _ s: Slide) -> [LevelStyle] { place(i, s)?.levels ?? theme.free }
}
