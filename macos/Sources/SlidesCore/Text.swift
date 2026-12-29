import Foundation

public enum TextSide: String, Codable, CaseIterable, Sendable { case left, centre, right, justified }
public enum ListKind: String, Codable, CaseIterable, Sendable { case none, bullet, number }
public enum Anchor: String, Codable, CaseIterable, Sendable { case top, middle, bottom }

/// How a text sits in its item.
public struct TextBox: Equatable, Codable, Sendable {
    /// `shrink`: too long a text is drawn smaller. `grow`: the item gets higher. `none`: it runs over.
    public enum Fit: String, Codable, CaseIterable, Sendable { case none, shrink, grow }
    public var anchor = Anchor.top
    public var left = 7.2, top = 3.6, right = 7.2, bottom = 3.6
    public var fit = Fit.none
    /// False: lines break only where the user breaks them.
    public var wraps = true
    public init(_ anchor: Anchor = .top, fit: Fit = .none) { self.anchor = anchor; self.fit = fit }
}

/// What nil says comes from the place, or from the theme.
public struct RunStyle: Equatable, Hashable, Codable, Sendable {
    public var bold, italic, underline, strike: Bool?
    public var size: Double?
    public var colour: Colour?
    /// `+head`, `+body`, or the name of a font.
    public var font: String?
    public var link: String?
    public init() {}
}
public enum Field: String, Codable, Sendable { case number }

public struct Run: Equatable, Codable, Sendable {
    public var text: String
    public var style: RunStyle
    /// The number of the slide stands here; `text` is what shows while writing.
    public var field: Field?
    public init(_ text: String, _ style: RunStyle = RunStyle(), field: Field? = nil) { self.text = text; self.style = style; self.field = field }
}

public struct ParagraphStyle: Equatable, Hashable, Codable, Sendable {
    /// 0 to 4.
    public var level = 0
    public var align: TextSide?
    public var list: ListKind?
    /// The sign of a bullet.
    public var bullet: String?
    /// Where the text begins, and how far before it the bullet stands.
    public var indent, hang: Double?
    /// Of the usual distance between lines.
    public var spacing: Double?
    public var before, after: Double?
    public init(level: Int = 0) { self.level = level }
}

public struct Paragraph: Equatable, Codable, Sendable {
    public var style: ParagraphStyle
    public var runs: [Run]
    public init(_ text: String = "", _ style: ParagraphStyle = ParagraphStyle()) { self.style = style; runs = text.isEmpty ? [] : [Run(text)] }
    public init(_ runs: [Run], _ style: ParagraphStyle = ParagraphStyle()) { self.runs = runs; self.style = style }
    public var plain: String { runs.map(\.text).joined() }
    var length: Int { runs.reduce(0) { $0 + $1.text.utf16.count } }
}

/// Paragraphs, with a line break counted as one sign between them. Places in it are UTF-16, as macOS counts.
public struct RichText: Equatable, Codable, Sendable {
    /// Never empty.
    public var paragraphs: [Paragraph]
    public init(_ text: String = "") { paragraphs = text.split(omittingEmptySubsequences: false, whereSeparator: { $0.isNewline && $0 != "\u{2028}" }).map { Paragraph(String($0)) } }
    public init(_ p: [Paragraph]) { paragraphs = p.isEmpty ? [Paragraph()] : p }
    public var plain: String { paragraphs.map(\.plain).joined(separator: "\n") }
    public var length: Int { paragraphs.reduce(-1) { $0 + $1.length + 1 } }
    public var isEmpty: Bool { paragraphs.allSatisfy { $0.runs.allSatisfy(\.text.isEmpty) } }

    /// Runs with the same look joined, empty ones gone.
    public func joined() -> RichText {
        RichText(paragraphs.map { p in
            var out: [Run] = []
            for r in p.runs where !r.text.isEmpty {
                if let l = out.last, l.style == r.style, l.field == nil, r.field == nil { out[out.count - 1].text += r.text } else { out.append(r) }
            }
            return Paragraph(out, p.style)
        })
    }

    /// Which paragraphs a range touches.
    public func touched(_ range: Range<Int>) -> Range<Int> {
        var at = 0, hit: [Int] = []
        for (n, p) in paragraphs.enumerated() {
            let end = at + p.length
            if range.lowerBound <= end, range.isEmpty ? range.lowerBound >= at : range.upperBound > at { hit.append(n) }
            at = end + 1
        }
        return (hit.first ?? paragraphs.count - 1)..<(hit.last ?? paragraphs.count - 1) + 1
    }
    /// Changes the look of the signs in a range; nil means all.
    public mutating func format(_ range: Range<Int>?, _ body: (inout RunStyle) -> Void) {
        var at = 0
        for n in paragraphs.indices {
            var out: [Run] = []
            for r in paragraphs[n].runs {
                let u = Array(r.text.utf16), end = at + u.count
                let a = range.map { min(max($0.lowerBound, at), end) } ?? at, b = range.map { min(max($0.upperBound, at), end) } ?? end
                func part(_ x: Int, _ y: Int, _ isIn: Bool) {
                    guard x < y else { return }
                    var q = r
                    q.text = String(decoding: u[x - at..<y - at], as: UTF16.self)
                    if isIn { body(&q.style) }
                    out.append(q)
                }
                // A field is one thing
                if r.field != nil { part(at, end, a < b) } else { part(at, a, false); part(a, max(a, b), true); part(max(a, b), end, false) }
                at = end
            }
            paragraphs[n].runs = out
            at += 1
        }
        self = joined()
    }
    public mutating func formatParagraphs(_ range: Range<Int>?, _ body: (inout ParagraphStyle) -> Void) {
        for n in range.map(touched) ?? paragraphs.indices { body(&paragraphs[n].style) }
    }
    /// The styles of the runs in a range, or the one before the caret.
    public func styles(_ range: Range<Int>?) -> [RunStyle] {
        var at = 0, out: [RunStyle] = [], before: RunStyle?
        for p in paragraphs {
            for r in p.runs {
                let end = at + r.text.utf16.count
                if range == nil || range!.lowerBound < end && range!.upperBound > at { out.append(r.style) }
                if let range, range.isEmpty, at < max(1, range.lowerBound), end >= range.lowerBound { before = r.style }
                at = end
            }
            at += 1
        }
        if out.isEmpty || range?.isEmpty == true { out = [before ?? RunStyle()] }
        return out
    }

    /// Turns lists on and off. `levels` are the looks of the place, by level.
    public mutating func setList(_ kind: ListKind, _ range: Range<Int>?, levels: [LevelStyle]) {
        formatParagraphs(range) { p in
            let l = levels[min(max(p.level, 0), levels.count - 1)]
            p.bullet = nil
            if kind == l.list { p.list = nil; p.indent = nil; p.hang = nil; return }
            p.list = kind
            if kind == .none { p.indent = 0; p.hang = 0 } else if l.hang == 0 { let h = (l.size * 1.1).rounded(); p.hang = h; p.indent = h * Double(p.level + 1) } else { p.indent = nil; p.hang = nil }
        }
    }
    public mutating func shiftLevel(_ by: Int, _ range: Range<Int>?, levels: [LevelStyle]) {
        formatParagraphs(range) { p in
            let new = min(max(p.level + by, 0), 4)
            guard new != p.level else { return }
            p.level = new
            let l = levels[min(new, levels.count - 1)]
            if let h = p.hang, h > 0 { p.indent = h * Double(new + 1) } else if p.indent != nil, p.list != ListKind.none { p.indent = nil } else if (p.list ?? l.list) == .none, l.hang == 0 { p.indent = nil }
        }
    }
}

/// How text of one level looks when nothing else is said. Nothing is left open here.
public struct LevelStyle: Equatable, Codable, Sendable {
    public var size: Double
    public var colour: Colour
    public var font: String
    public var bold = false, italic = false
    public var align = TextSide.left
    public var list = ListKind.none
    public var bullet = "•"
    public var bulletColour: Colour?
    public var indent = 0.0, hang = 0.0
    public var spacing = 1.0, before = 0.0, after = 0.0
    public init(_ size: Double, _ colour: Colour = Colour(.ink), font: String = "+body", bold: Bool = false, align: TextSide = .left, before: Double = 0) {
        self.size = size; self.colour = colour; self.font = font; self.bold = bold; self.align = align; self.before = before
    }
}
