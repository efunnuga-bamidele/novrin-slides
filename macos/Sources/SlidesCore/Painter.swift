import AppKit

/// Where the cells of a table are. A row is as high as its highest text.
public struct TableArt {
    public let columns, rows: [CGFloat]
    public let frame: CGRect
    let layouts: [[TextLayout?]]
    public static let margin = CGSize(width: 7.2, height: 3.6)

    init(_ t: Table, at frame: CGRect, _ theme: Theme, number: Int?) {
        var x = frame.minX, y = frame.minY, xs = [frame.minX], ys = [frame.minY], all: [[TextLayout?]] = []
        for w in t.columns { x += w; xs.append(x) }
        for (r, line) in t.cells.enumerated() {
            var high = t.rows[r], out: [TextLayout?] = []
            for (k, cell) in line.enumerated() {
                let l = TextLayout(cell.text, theme.free, theme, width: t.columns[k] - 2 * Self.margin.width, number: number, fixed: Self.look(t, r, theme))
                high = max(high, l.size.height + 2 * Self.margin.height)
                out.append(l)
            }
            all.append(out)
            y += high; ys.append(y)
        }
        columns = xs; rows = ys; layouts = all
        self.frame = CGRect(x: frame.minX, y: frame.minY, width: x - frame.minX, height: y - frame.minY)
    }
    public func cell(_ r: Int, _ k: Int) -> CGRect { CGRect(x: columns[k], y: rows[r], width: columns[k + 1] - columns[k], height: rows[r + 1] - rows[r]) }
    public func cell(at p: CGPoint) -> (Int, Int)? {
        guard frame.contains(p), let r = rows.lastIndex(where: { $0 <= p.y }), let k = columns.lastIndex(where: { $0 <= p.x }) else { return nil }
        return (min(r, rows.count - 2), min(k, columns.count - 2))
    }
    /// The darker and the lighter of the theme's two main colours.
    static func dark(_ t: Theme) -> Colour { t.isDark ? Colour(.paper) : Colour(.ink) }
    static func light(_ t: Theme) -> Colour { t.isDark ? Colour(.ink) : Colour(.paper) }
    /// Text as in PowerPoint's “Medium Style 2”, which `coloured` is.
    public static func look(_ t: Table, _ row: Int, _ theme: Theme) -> (Colour, Bool) {
        guard t.look == .coloured else { return (Colour(.ink), false) }
        return t.hasHeader && row == 0 ? (light(theme), true) : (dark(theme), false)
    }
    static func fill(_ t: Table, _ row: Int, _ theme: Theme) -> CGColor? {
        guard t.look == .coloured else { return nil }
        if t.hasHeader, row == 0 { return theme.cg(Colour(.accent1)) }
        let n = row - (t.hasHeader ? 1 : 0)
        return theme[.accent1].tinted(t.hasBands && n % 2 == 0 ? 0.4 : 0.2).cg()
    }
}

/// Draws slides. One picture of a slide is the same everywhere: window, list, show, print and export.
/// Keeps the texts it has laid out, so one painter belongs to one thread.
public final class Painter {
    public struct Options {
        /// Empty places say what they are for.
        public var prompts = false
        /// The text of this item, or of one cell, is being written and not drawn.
        public var writing: (item: ID, cell: (Int, Int)?)?
        /// Pixels for each point, for pictures.
        public var scale = 2.0
        public init(prompts: Bool = false, scale: Double = 2) { self.prompts = prompts; self.scale = scale }
    }
    private struct Key: Equatable { let text: RichText, box: TextBox, size: CGSize, levels: [LevelStyle], colours: [RGB], fonts: [String], number: Int? }
    private var known: [ID: (Key, TextLayout)] = [:]
    private var tables: [ID: (Table, CGRect, ID, [RGB], TableArt)] = [:]
    public init() {}

    /// Into a context whose y goes down, with the slide's corner at zero.
    public func draw(_ s: Slide, _ d: Deck, number: Int, in c: CGContext, _ o: Options = Options()) { TextLock.run { drawAll(s, d, number: number, in: c, o) } }
    private func drawAll(_ s: Slide, _ d: Deck, number: Int, in c: CGContext, _ o: Options) {
        let l = d.layout(s), theme = d.theme
        c.saveGState()
        c.clip(to: d.bounds)
        paint(s.background ?? l.background ?? theme.background, CGPath(rect: d.bounds, transform: nil), d.bounds, d, c, o)
        if l.showsTheme { for i in theme.behind { draw(i, nil, d, number, c, o) } }
        for i in l.behind { draw(i, nil, d, number, c, o) }
        for i in s.items { draw(i, s, d, number, c, o) }
        c.restoreGState()
    }

    private func draw(_ i: Item, _ s: Slide?, _ d: Deck, _ number: Int, _ c: CGContext, _ o: Options) {
        c.saveGState()
        defer { c.restoreGState() }
        let r = i.frame, m = r.middle
        if i.turn != 0 { c.translateBy(x: m.x, y: m.y); c.rotate(by: i.turn * .pi / 180); c.translateBy(x: -m.x, y: -m.y) }
        if i.isEmptyPlace {
            if o.prompts, o.writing?.item != i.id, let s, let p = d.place(i, s) { prompt(i, p, d, c) }
            return
        }
        switch i.kind {
        case .line: line(i, d.theme, c)
        case .table:
            guard let t = i.table else { return }
            draw(t, table(i, d, number), d, c, o, i)
        case .chart: if let k = i.chart { ChartArt(theme: d.theme, size: Self.chartText(d)).draw(k, in: r, c) }
        case .text, .shape, .picture:
            var t = CGAffineTransform.identity
            if i.flipX || i.flipY { t = CGAffineTransform(translationX: m.x, y: m.y).scaledBy(x: i.flipX ? -1 : 1, y: i.flipY ? -1 : 1).translatedBy(x: -m.x, y: -m.y) }
            let p = Forms.path(i).copy(using: &t) ?? Forms.path(i)
            if i.kind == .picture, let use = i.picture { c.saveGState(); c.addPath(p); clip(i, c); c.concatenate(t); picture(use, r, d, c, o); c.restoreGState() }
            else if let f = i.fill { paint(f, p, r, d, c, o, isEvenOdd: Forms.isEvenOdd(i.form)) }
            if let b = i.stroke, b.width > 0 { stroke(p, b, d.theme, c) }
            if i.takesText, !i.text.isEmpty, o.writing?.item != i.id {
                let levels = s.map { d.levels(i, $0) } ?? d.theme.free, room = Self.room(i), l = layout(i, levels, room.size, d.theme, number)
                l.draw(at: CGPoint(x: room.minX, y: Self.top(l.size.height, i.box.anchor, room)), in: c)
            }
        }
    }
    private func clip(_ i: Item, _ c: CGContext) { if Forms.isEvenOdd(i.form) { c.clip(using: .evenOdd) } else { c.clip() } }

    public static func chartText(_ d: Deck) -> Double { (d.height * 14 / 540).rounded() }

    // MARK: Text

    /// The room for text inside the margins, before turning.
    public static func room(_ i: Item) -> CGRect {
        let r = Forms.room(i), b = i.box, w = max(1, r.width - b.left - b.right), h = max(1, r.height - b.top - b.bottom)
        return CGRect(x: r.minX + b.left, y: r.minY + b.top, width: w, height: h)
    }
    public static func top(_ height: Double, _ a: Anchor, _ r: CGRect) -> Double { switch a { case .top: r.minY; case .middle: r.midY - height / 2; case .bottom: r.maxY - height } }

    public func layout(_ i: Item, _ levels: [LevelStyle], _ room: CGSize, _ theme: Theme, _ number: Int) -> TextLayout {
        let hasField = i.text.paragraphs.contains { $0.runs.contains { $0.field != nil } }
        let key = Key(text: i.text, box: i.box, size: room, levels: levels, colours: theme.colours, fonts: [theme.headFont, theme.bodyFont], number: hasField ? number : nil)
        if let (k, l) = known[i.id], k == key { return l }
        let l = TextLayout(i.text, levels, theme, width: room.width, height: i.box.fit == .shrink ? room.height : nil, wraps: i.box.wraps, number: number)
        if known.count > 3_000 { known = [:] }
        known[i.id] = (key, l)
        return l
    }
    public func table(_ i: Item, _ d: Deck, _ number: Int = 0) -> TableArt {
        if let (t, r, theme, colours, a) = tables[i.id], t == i.table, r == i.frame, theme == d.theme.id, colours == d.theme.colours { return a }
        let a = TableArt(i.table!, at: i.frame, d.theme, number: number)
        if tables.count > 300 { tables = [:] }
        tables[i.id] = (i.table!, i.frame, d.theme.id, d.theme.colours, a)
        return a
    }
    private func prompt(_ i: Item, _ p: Place, _ d: Deck, _ c: CGContext) {
        var j = i
        j.id = "prompt " + i.id
        var run = RunStyle()
        run.colour = Colour(.ink2, opacity: 75)
        j.text = RichText([Paragraph([Run(p.prompt, run)])])
        c.setStrokeColor(d.theme.cg(Colour(.ink2, opacity: 45))); c.setLineWidth(1); c.setLineDash(phase: 0, lengths: [4, 4])
        c.stroke(i.frame.insetBy(dx: 0.5, dy: 0.5))
        let room = Self.room(j), l = layout(j, p.levels, room.size, d.theme, 0)
        l.draw(at: CGPoint(x: room.minX, y: Self.top(l.size.height, j.box.anchor, room)), in: c)
    }

    // MARK: Filling and lines

    private func paint(_ f: Filling, _ p: CGPath, _ r: CGRect, _ d: Deck, _ c: CGContext, _ o: Options, isEvenOdd: Bool = false) {
        if let one = f.plain { c.addPath(p); c.setFillColor(d.theme.cg(one)); c.fillPath(using: isEvenOdd ? .evenOdd : .winding); return }
        c.saveGState()
        defer { c.restoreGState() }
        c.addPath(p); c.clip(using: isEvenOdd ? .evenOdd : .winding)
        if let id = f.picture { picture(PictureUse(id), r, d, c, o); return }
        let stops = f.stops.sorted { $0.at < $1.at }
        guard stops.count > 1, let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: stops.map { d.theme.cg($0.colour) } as CFArray, locations: stops.map { CGFloat($0.at) }) else { return }
        // The line runs so that both corners get the end colours
        let a = f.angle * .pi / 180, k = (abs(r.width * cos(a)) + abs(r.height * sin(a))) / 2, m = r.middle
        c.drawLinearGradient(g, start: CGPoint(x: m.x - cos(a) * k, y: m.y - sin(a) * k), end: CGPoint(x: m.x + cos(a) * k, y: m.y + sin(a) * k), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }
    private func picture(_ use: PictureUse, _ r: CGRect, _ d: Deck, _ c: CGContext, _ o: Options) {
        let w = max(0.001, 1 - use.left - use.right), h = max(0.001, 1 - use.top - use.bottom)
        let whole = CGRect(x: r.minX - r.width * use.left / w, y: r.minY - r.height * use.top / h, width: r.width / w, height: r.height / h)
        c.clip(to: r)
        guard let i = Pictures.image(use.id, d.pictures[use.id], side: max(whole.width, whole.height) * o.scale) else {
            c.setFillColor(d.theme.cg(Colour(.paper2))); c.fill(r)
            c.setStrokeColor(d.theme.cg(Colour(.ink2))); c.setLineWidth(1); c.stroke(r)
            c.move(to: r.origin); c.addLine(to: CGPoint(x: r.maxX, y: r.maxY)); c.move(to: CGPoint(x: r.maxX, y: r.minY)); c.addLine(to: CGPoint(x: r.minX, y: r.maxY)); c.strokePath()
            return
        }
        c.saveGState()
        c.interpolationQuality = .high
        c.translateBy(x: whole.minX, y: whole.maxY)
        c.scaleBy(x: 1, y: -1)
        c.draw(i, in: CGRect(origin: .zero, size: whole.size))
        c.restoreGState()
    }
    static func dash(_ p: Pattern, _ w: Double) -> [CGFloat] { switch p { case .solid: []; case .dashed: [4 * w, 3 * w]; case .dotted: [0.01, 2 * w] } }
    private func stroke(_ p: CGPath, _ b: Border, _ t: Theme, _ c: CGContext) {
        c.saveGState()
        c.addPath(p); c.setStrokeColor(t.cg(b.colour)); c.setLineWidth(b.width); c.setLineJoin(.miter); c.setLineCap(b.pattern == .dotted ? .round : .butt); c.setLineDash(phase: 0, lengths: Self.dash(b.pattern, b.width)); c.strokePath()
        c.restoreGState()
    }
    private func line(_ i: Item, _ t: Theme, _ c: CGContext) {
        guard let b = i.stroke, b.width > 0 else { return }
        var i = i
        // The context is turned already
        i.turn = 0
        let (from, to) = i.ends, long = from.distance(to: to), k = max(b.width, 1.5)
        guard long > 0.01 else { return }
        let u = CGVector(dx: (to.x - from.x) / long, dy: (to.y - from.y) / long)
        func back(_ t: Tip) -> Double { t == .arrow ? min(3 * k, long / 2) * 0.9 : 0 }
        let p = CGMutablePath()
        p.move(to: CGPoint(x: from.x + u.dx * back(b.startTip), y: from.y + u.dy * back(b.startTip)))
        p.addLine(to: CGPoint(x: to.x - u.dx * back(b.endTip), y: to.y - u.dy * back(b.endTip)))
        stroke(p, b, t, c)
        for (tip, at, x, y) in [(b.startTip, from, u.dx, u.dy), (b.endTip, to, -u.dx, -u.dy)] where tip != .none {
            let n = 3 * k, a = CGPoint(x: at.x + x * n - y * n / 2, y: at.y + y * n + x * n / 2), z = CGPoint(x: at.x + x * n + y * n / 2, y: at.y + y * n - x * n / 2)
            c.setFillColor(t.cg(b.colour)); c.setStrokeColor(t.cg(b.colour)); c.setLineWidth(b.width); c.setLineCap(.round); c.setLineJoin(.miter)
            switch tip {
            case .arrow: c.addLines(between: [at, a, z]); c.closePath(); c.fillPath()
            case .open: c.addLines(between: [a, at, z]); c.strokePath()
            case .dot: c.fillEllipse(in: CGRect(x: at.x - 1.5 * k, y: at.y - 1.5 * k, width: 3 * k, height: 3 * k))
            case .none: break
            }
        }
    }

    // MARK: Tables

    private func draw(_ t: Table, _ a: TableArt, _ d: Deck, _ c: CGContext, _ o: Options, _ i: Item) {
        for r in t.cells.indices {
            for k in t.columns.indices {
                let box = a.cell(r, k), cell = t.cells[r][k]
                if let f = cell.fill { paint(f, CGPath(rect: box, transform: nil), box, d, c, o) } else if let f = TableArt.fill(t, r, d.theme) { c.setFillColor(f); c.fill(box) }
            }
        }
        if t.look != .none {
            c.setStrokeColor(d.theme.cg(t.look == .coloured ? TableArt.light(d.theme) : Colour(.ink))); c.setLineWidth(1)
            for y in a.rows { c.move(to: CGPoint(x: a.frame.minX, y: y)); c.addLine(to: CGPoint(x: a.frame.maxX, y: y)) }
            for x in a.columns { c.move(to: CGPoint(x: x, y: a.frame.minY)); c.addLine(to: CGPoint(x: x, y: a.frame.maxY)) }
            c.strokePath()
        }
        for r in t.cells.indices {
            for k in t.columns.indices {
                if let w = o.writing, w.item == i.id, let q = w.cell, q == (r, k) { continue }
                let box = a.cell(r, k)
                a.layouts[r][k]?.draw(at: CGPoint(x: box.minX + TableArt.margin.width, y: box.minY + TableArt.margin.height), in: c)
            }
        }
    }

    // MARK: Pictures of slides

    /// A slide as a picture so many pixels wide.
    public func image(_ s: Slide, _ d: Deck, number: Int, width: Int) -> CGImage? {
        let k = Double(width) / d.width, height = max(1, Int((d.height * k).rounded()))
        guard let c = CGContext(data: nil, width: max(1, width), height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        c.translateBy(x: 0, y: CGFloat(height))
        c.scaleBy(x: k, y: -Double(height) / d.height)
        draw(s, d, number: number, in: c, Options(scale: k))
        return c.makeImage()
    }
}
