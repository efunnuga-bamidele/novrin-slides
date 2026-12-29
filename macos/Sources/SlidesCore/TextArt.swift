import AppKit

/// Carries our own look along with every sign while text is being written.
final class Boxed<T: Equatable & Sendable>: NSObject, Sendable {
    let value: T
    init(_ v: T) { value = v }
    override func isEqual(_ o: Any?) -> Bool { (o as? Boxed<T>)?.value == value }
    override var hash: Int { 1 }
}
final class Marker: NSObject, Sendable {
    let text: String, font: String, size: Double, bold: Bool, colour: CGColor, hang: Double
    init(text: String, font: String, size: Double, bold: Bool, colour: CGColor, hang: Double) { self.text = text; self.font = font; self.size = size; self.bold = bold; self.colour = colour; self.hang = hang }
    override func isEqual(_ o: Any?) -> Bool { guard let o = o as? Marker else { return false }; return o.text == text && o.font == font && o.size == size && o.bold == bold && o.colour == colour && o.hang == hang }
    override var hash: Int { text.hashValue }
}
extension NSAttributedString.Key {
    static let run = Self("org.novrin.run"), paragraph = Self("org.novrin.paragraph"), field = Self("org.novrin.field"), marker = Self("org.novrin.marker")
}

public enum Fonts {
    private final class Store: @unchecked Sendable { let lock = NSLock(); var known: [String: NSFont] = [:]; var families: Set<String>? }
    private static let store = Store()
    /// What stands in for fonts that a Mac does not have.
    private static let stand = ["calibri": "Helvetica Neue", "calibri light": "Helvetica Neue", "aptos": "Helvetica Neue", "aptos display": "Helvetica Neue", "segoe ui": "Helvetica Neue", "cambria": "Georgia", "garamond": "Baskerville", "constantia": "Georgia", "century gothic": "Futura", "consolas": "Menlo", "gill sans mt": "Gill Sans", "candara": "Optima", "corbel": "Avenir Next", "franklin gothic book": "Avenir Next", "tw cen mt": "Futura"]
    public static func isHere(_ family: String) -> Bool {
        store.lock.withLock {
            if store.families == nil { store.families = Set((CTFontManagerCopyAvailableFontFamilyNames() as? [String] ?? []).map { $0.lowercased() }) }
            return store.families!.contains(family.lowercased())
        }
    }
    public static func font(_ family: String, _ size: Double, bold: Bool = false, italic: Bool = false) -> NSFont {
        let size = max(0.5, size), key = "\(family)|\(size)|\(bold)|\(italic)"
        if let f = store.lock.withLock({ store.known[key] }) { return f }
        let name = isHere(family) ? family : stand[family.lowercased()] ?? "Helvetica Neue"
        var traits: NSFontDescriptor.SymbolicTraits = []
        if bold { traits.insert(.bold) }
        if italic { traits.insert(.italic) }
        let plain = NSFontDescriptor(fontAttributes: [.family: name])
        let f = NSFont(descriptor: traits.isEmpty ? plain : plain.withSymbolicTraits(traits), size: size) ?? NSFont(descriptor: plain, size: size) ?? NSFont.systemFont(ofSize: size, weight: bold ? .bold : .regular)
        store.lock.withLock { if store.known.count > 2_000 { store.known = [:] }; store.known[key] = f }
        return f
    }
}

public enum TextArt {
    /// Our text with everything macOS needs to draw it. `fixed` is a colour and weight that a table gives its cells.
    public static func attributed(_ t: RichText, _ levels: [LevelStyle], _ theme: Theme, scale: Double = 1, number: Int? = nil, fixed: (Colour, Bool)? = nil) -> NSMutableAttributedString {
        let out = NSMutableAttributedString()
        var counts = [Int](repeating: 0, count: 5)
        for (n, p) in t.paragraphs.enumerated() {
            let level = min(max(p.style.level, 0), 4), l = levels[level], list = p.style.list ?? l.list
            let hang = p.style.hang ?? l.hang, indent = p.style.indent ?? l.indent
            let style = NSMutableParagraphStyle()
            style.alignment = switch p.style.align ?? l.align { case .left: .left; case .centre: .center; case .right: .right; case .justified: .justified }
            style.headIndent = indent * scale
            style.firstLineHeadIndent = max(0, list == .none ? indent - hang : indent) * scale
            style.lineHeightMultiple = p.style.spacing ?? l.spacing
            // As in PowerPoint not above the first line
            style.paragraphSpacingBefore = n == 0 ? 0 : (p.style.before ?? l.before) * scale
            style.paragraphSpacing = (p.style.after ?? l.after) * scale
            style.defaultTabInterval = 72 * scale
            style.tabStops = []
            func look(_ s: RunStyle) -> [NSAttributedString.Key: Any] {
                let bold = s.bold ?? (fixed?.1 ?? l.bold), colour = s.colour ?? (s.link != nil ? Colour(.link) : fixed?.0 ?? l.colour)
                var a: [NSAttributedString.Key: Any] = [.font: Fonts.font(theme.font(s.font ?? l.font), (s.size ?? l.size) * scale, bold: bold, italic: s.italic ?? l.italic), .foregroundColor: NSColor(cgColor: theme.cg(colour)) ?? .black,
                                                        .paragraphStyle: style, .run: Boxed(s), .paragraph: Boxed(p.style)]
                if s.underline ?? (s.link != nil) { a[.underlineStyle] = NSUnderlineStyle.single.rawValue }
                if s.strike == true { a[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
                return a
            }
            let start = out.length
            for r in p.runs {
                var a = look(r.style)
                if let f = r.field { a[.field] = f.rawValue }
                out.append(NSAttributedString(string: r.field == .number ? number.map(String.init) ?? r.text : r.text, attributes: a))
            }
            if n < t.paragraphs.count - 1 { out.append(NSAttributedString(string: "\n", attributes: look(p.runs.last?.style ?? RunStyle()))) }
            // Bullets and numbers. An empty paragraph has none and does not count.
            if list == .number, !p.plain.isEmpty { counts[level] += 1 } else if list != .number { counts[level] = 0 }
            for k in level + 1..<5 where level < 4 { counts[k] = 0 }
            if list != .none, !p.plain.isEmpty, out.length > start {
                let first = p.runs.first?.style ?? RunStyle(), size = (first.size ?? l.size) * scale
                let colour = list == .bullet ? fixed?.0 ?? l.bulletColour ?? first.colour ?? l.colour : first.colour ?? fixed?.0 ?? l.colour
                out.addAttribute(.marker, value: Marker(text: list == .bullet ? p.style.bullet ?? l.bullet : "\(counts[level]).", font: theme.font(first.font ?? l.font), size: size, bold: list == .number && (first.bold ?? l.bold), colour: theme.cg(colour), hang: hang * scale), range: NSRange(location: start, length: 1))
            }
        }
        return out
    }
    /// The way back, from the field where text is written.
    public static func text(_ s: NSAttributedString, last: ParagraphStyle? = nil) -> RichText {
        let whole = s.string as NSString
        var out: [Paragraph] = [], at = 0
        while true {
            let end = whole.range(of: "\n", range: NSRange(location: at, length: whole.length - at)), stop = end.location == NSNotFound ? whole.length : end.location
            var runs: [Run] = [], style: ParagraphStyle?
            if at < whole.length { style = (s.attribute(.paragraph, at: at, effectiveRange: nil) as? Boxed<ParagraphStyle>)?.value }
            s.enumerateAttributes(in: NSRange(location: at, length: stop - at)) { a, r, _ in
                runs.append(Run(whole.substring(with: r), (a[.run] as? Boxed<RunStyle>)?.value ?? RunStyle(), field: (a[.field] as? String).flatMap(Field.init)))
            }
            out.append(Paragraph(runs, style ?? last ?? out.last?.style ?? ParagraphStyle()))
            guard end.location != NSNotFound else { break }
            at = stop + 1
        }
        return RichText(out).joined()
    }
    public static func attributes(_ s: RunStyle, _ p: ParagraphStyle, _ levels: [LevelStyle], _ theme: Theme, fixed: (Colour, Bool)? = nil) -> [NSAttributedString.Key: Any] {
        let a = attributed(RichText([Paragraph([Run("x", s)], p)]), levels, theme, fixed: fixed)
        a.removeAttribute(.marker, range: NSRange(location: 0, length: 1))
        return a.attributes(at: 0, effectiveRange: nil)
    }
}

/// Draws the bullets and numbers beside the text. The same one works in the field for writing and everywhere else, so nothing moves when writing ends.
public final class MarkerLayoutManager: NSLayoutManager {
    override public func drawGlyphs(forGlyphRange range: NSRange, at origin: NSPoint) {
        super.drawGlyphs(forGlyphRange: range, at: origin)
        guard let s = textStorage, let c = NSGraphicsContext.current?.cgContext else { return }
        s.enumerateAttribute(.marker, in: characterRange(forGlyphRange: range, actualGlyphRange: nil)) { v, r, _ in
            guard let m = v as? Marker else { return }
            let g = glyphIndexForCharacter(at: r.location), box = lineFragmentRect(forGlyphAt: g, effectiveRange: nil), p = location(forGlyphAt: g)
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: m.text, attributes: [.font: Fonts.font(m.font, m.size, bold: m.bold), NSAttributedString.Key(kCTForegroundColorAttributeName as String): m.colour]))
            let wide = CTLineGetTypographicBounds(line, nil, nil, nil), before = max(m.hang, wide + m.size * 0.2)
            c.saveGState()
            c.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
            c.textPosition = CGPoint(x: origin.x + box.minX + p.x - before, y: origin.y + box.minY + p.y)
            CTLineDraw(line, c)
            c.restoreGState()
        }
    }
}

/// Lets only one thread at a time lay out or draw text. When several ask macOS for stand-in fonts at once,
/// its font service can stop answering all of them, and the app would hang.
enum TextLock {
    private static let lock = NSRecursiveLock()
    static func run<T>(_ body: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return body() }
}

/// Text laid out in a box, ready to be drawn.
public final class TextLayout {
    private let storage = NSTextStorage(), manager = MarkerLayoutManager(), container = NSTextContainer()
    /// How much smaller it was made to fit.
    public let scale: Double
    public let size: CGSize
    /// How far to the side of its room it begins, and the width it is laid out in: other than the room's only when lines do not wrap.
    public let shift: Double, wide: Double

    public init(_ t: RichText, _ levels: [LevelStyle], _ theme: Theme, width: Double, height: Double? = nil, wraps: Bool = true, number: Int? = nil, fixed: (Colour, Bool)? = nil) {
        let (storage, manager, container) = (storage, manager, container)
        let (w, z, k, a) = TextLock.run { Self.lay(storage, manager, container, t, levels, theme, width, height, wraps, number, fixed) }
        shift = w; size = z; scale = k; wide = a
    }
    private static func lay(_ storage: NSTextStorage, _ manager: NSLayoutManager, _ container: NSTextContainer, _ t: RichText, _ levels: [LevelStyle], _ theme: Theme, _ width: Double, _ height: Double?, _ wraps: Bool, _ number: Int?, _ fixed: (Colour, Bool)?) -> (Double, CGSize, Double, Double) {
        var scale = 1.0
        container.lineFragmentPadding = 0
        manager.usesFontLeading = true
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        let width = max(1, width)
        var wide = width, moved = 0.0
        func lay(_ k: Double) -> CGSize {
            storage.setAttributedString(TextArt.attributed(t, levels, theme, scale: k, number: number, fixed: fixed))
            manager.ensureLayout(for: container)
            return manager.usedRect(for: container).size
        }
        if !wraps {
            container.size = CGSize(width: 100_000, height: 1e7)
            let left = t.paragraphs.map { p -> RichText in var p = p; p.style.align = .left; return RichText([p]) }
            // Lines that do not break: as wide as the longest
            var most = 0.0
            for p in left { storage.setAttributedString(TextArt.attributed(p, levels, theme, number: number, fixed: fixed)); manager.ensureLayout(for: container); most = max(most, manager.usedRect(for: container).maxX) }
            wide = max(width, most.rounded(.up) + 1)
            switch t.paragraphs[0].style.align ?? levels[0].align { case .centre: moved = (width - wide) / 2; case .right: moved = width - wide; default: break }
        }
        container.size = CGSize(width: wide, height: 1e7)
        var size = lay(1)
        if let height, size.height > height + 0.5 {
            var low = 0.4, high = 1.0
            for _ in 0..<6 { let k = (low + high) / 2; if lay(k).height <= height { low = k } else { high = k } }
            scale = (low * 100).rounded(.down) / 100
            size = lay(scale)
        }
        return (moved, size, scale, wide)
    }
    /// Into a context whose y goes down.
    public func draw(at p: CGPoint, in c: CGContext) {
        guard storage.length > 0 else { return }
        TextLock.run { paint(at: p, in: c) }
    }
    private func paint(at p: CGPoint, in c: CGContext) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true)
        manager.drawGlyphs(forGlyphRange: manager.glyphRange(for: container), at: NSPoint(x: p.x + shift, y: p.y))
        // Underlines and struck-out lines come with drawGlyphs
        NSGraphicsContext.restoreGraphicsState()
    }
}
