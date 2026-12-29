import AppKit

extension Item {
    /// Whether a point is on it. `near` is how close is close enough.
    func isHit(_ p: CGPoint, _ near: Double) -> Bool {
        let q = turn == 0 ? p : p.turned(-turn, round: frame.middle), thick = (stroke?.width ?? 0) / 2
        if kind == .line {
            var l = self
            l.turn = 0
            let (a, b) = l.ends, d = b - a, long = d.dx * d.dx + d.dy * d.dy
            let t = long > 0 ? min(1, max(0, ((q.x - a.x) * d.dx + (q.y - a.y) * d.dy) / long)) : 0
            return q.distance(to: a + CGVector(dx: d.dx * t, dy: d.dy * t)) <= near + thick
        }
        guard frame.grown(near + thick).contains(q) else { return false }
        guard kind == .shape, text.isEmpty else { return frame.contains(q) || kind == .shape }
        // Round and open shapes only where there is something to see
        let m = frame.middle
        var t = CGAffineTransform(translationX: m.x, y: m.y).scaledBy(x: flipX ? -1 : 1, y: flipY ? -1 : 1).translatedBy(x: -m.x, y: -m.y)
        let path = Forms.path(self).copy(using: &t) ?? Forms.path(self)
        return fill != nil && path.contains(q, using: Forms.isEvenOdd(form) ? .evenOdd : .winding) || path.copy(strokingWithWidth: 2 * (near + thick), lineCap: .butt, lineJoin: .miter, miterLimit: 4).contains(q)
    }
}
extension Slide {
    /// The topmost thing at a point.
    public func thing(at p: CGPoint, within near: Double) -> Item? { items.last { $0.isHit(p, near) } }
}

/// How one piece of text looks after the place and the theme have had their say.
public struct Look: Equatable, Sendable {
    public var size: Double, bold, italic, underline, strike: Bool, colour: Colour, font: String, link: String?
    public var align: TextSide, list: ListKind, level: Int, spacing: Double
}
extension RichText {
    /// The looks in a range; nil means all. `caret` is what will be written next, when nothing is picked.
    public func looks(_ range: Range<Int>?, _ levels: [LevelStyle], fixed: (Colour, Bool)? = nil, caret: RunStyle? = nil) -> [Look] {
        var at = 0, out: [Look] = []
        let hit = range.map(touched) ?? paragraphs.indices
        for (n, p) in paragraphs.enumerated() {
            let l = levels[min(max(p.style.level, 0), levels.count - 1)]
            func look(_ s: RunStyle) -> Look {
                Look(size: s.size ?? l.size, bold: s.bold ?? fixed?.1 ?? l.bold, italic: s.italic ?? l.italic, underline: s.underline ?? (s.link != nil), strike: s.strike ?? false, colour: s.colour ?? (s.link != nil ? Colour(.link) : fixed?.0 ?? l.colour), font: s.font ?? l.font, link: s.link,
                     align: p.style.align ?? l.align, list: p.style.list ?? l.list, level: p.style.level, spacing: p.style.spacing ?? l.spacing)
            }
            if hit.contains(n) {
                var any = false
                for r in p.runs {
                    let end = at + r.text.utf16.count
                    if caret == nil, range == nil || range!.lowerBound < end && range!.upperBound > at { out.append(look(r.style)); any = true }
                    at = end
                }
                if !any { out.append(look(caret ?? p.runs.last?.style ?? RunStyle())) }
            } else { at += p.length }
            at += 1
        }
        return out
    }
    /// As `format`, but knowing what each piece looks like when it says nothing itself.
    public mutating func format(_ range: Range<Int>?, _ levels: [LevelStyle], _ body: (inout RunStyle, LevelStyle) -> Void) {
        var at = 0
        for n in paragraphs.indices {
            let long = paragraphs[n].length, l = levels[min(max(paragraphs[n].style.level, 0), levels.count - 1)]
            var one = RichText([paragraphs[n]])
            let low = range.map { min(max($0.lowerBound - at, 0), long) } ?? 0, high = range.map { min(max($0.upperBound - at, low), long) } ?? long
            if low < high { one.format(low..<high) { body(&$0, l) }; paragraphs[n] = one.paragraphs[0] }
            at += long + 1
        }
        self = joined()
    }
}

extension TextArt {
    public typealias Attributes = [NSAttributedString.Key: Any]
    public static func run(_ a: Attributes) -> RunStyle { (a[.run] as? Boxed<RunStyle>)?.value ?? RunStyle() }
    public static func paragraph(_ a: Attributes) -> ParagraphStyle? { (a[.paragraph] as? Boxed<ParagraphStyle>)?.value }
    /// What is written beside a slide number or bullet must not become part of it.
    public static func cleaned(_ a: Attributes) -> Attributes { var a = a; a[.field] = nil; a[.marker] = nil; return a }
}
