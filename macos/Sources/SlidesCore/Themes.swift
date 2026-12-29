import CoreGraphics
import Foundation

/// The six themes of the app, made for any size of slide.
extension Theme {
    public static let names = ["daylight", "midnight", "paper", "forest", "sunrise", "slate"]
    public static func all(_ size: CGSize) -> [Theme] { [daylight(size), midnight(size), paper(size), forest(size), sunrise(size), slate(size)] }

    /// Shapes behind the text, in shares of the slide. Corners and circles keep their form on narrow slides.
    private struct Pen {
        let w, h: Double
        func shape(_ f: Figure, _ x: Double, _ y: Double, _ width: Double, _ height: Double, _ c: Colour, turn: Double = 0) -> Item {
            var i = Item(.shape, id: "b", at: CGRect(x: x, y: y, width: width, height: height))
            i.form = f; i.fill = Filling(c); i.turn = turn
            return i
        }
        func circle(_ x: Double, _ y: Double, _ r: Double, _ c: Colour) -> Item { shape(.ellipse, x - r, y - r, 2 * r, 2 * r, c) }
        func ring(_ x: Double, _ y: Double, _ r: Double, _ width: Double, _ c: Colour) -> Item {
            var i = Item(.shape, id: "b", at: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
            i.form = .ellipse; i.stroke = Border(c, width)
            return i
        }
    }
    private struct Style {
        var headBold = false, titleSize = 48.0, headSize = 34.0, titleColour = Colour(.ink), headColour = Colour(.ink), bullet = Colour(.accent1), titleAlign = TextSide.left, bulletSign = "•"
    }

    private static func make(_ id: ID, _ name: String, _ size: CGSize, _ colours: [UInt32], _ head: String, _ body: String, background: Filling, style: Style,
                             behind: (Pen) -> [Item] = { _ in [] }, title: (Pen) -> (Filling?, [Item], Bool) = { _ in (nil, [], true) }, section: ((Pen) -> (Filling?, [Item], Bool))? = nil) -> Theme {
        let w = size.width, h = size.height, k = h / 540, pen = Pen(w: w, h: h)
        func round(_ v: Double) -> Double { v.rounded() }
        func levels(_ s: Double, _ c: Colour, lists: Bool) -> [LevelStyle] {
            [1, 0.85, 0.75, 0.7, 0.7].enumerated().map { n, share in
                var l = LevelStyle(round(s * k * share), c, before: round((n == 0 ? 10 : 5) * k))
                if lists { l.list = .bullet; l.bullet = style.bulletSign; l.bulletColour = style.bullet; l.hang = round(20 * k); l.indent = round(20 * k) + round(24 * k) * Double(n) }
                return l
            }
        }
        func one(_ l: LevelStyle) -> [LevelStyle] { Array(repeating: l, count: 5) }
        func heading(_ s: Double, _ c: Colour, _ a: TextSide = .left) -> [LevelStyle] { var l = LevelStyle(round(s * k), c, font: "+head", bold: style.headBold, align: a); l.spacing = 0.95; return one(l) }
        let side = round(w * 0.0667), wide = w - 2 * side, top = round(h * 0.075), headHeight = round(h * 0.16), under = round(h * 0.27), bodyHeight = round(h * 0.63), gap = round(w * 0.035)
        func box(_ a: Anchor) -> TextBox { TextBox(a, fit: .shrink) }
        let titlePlace = Place("title", .title, CGRect(x: side, y: top, width: wide, height: headHeight), box: box(.bottom), levels: heading(style.headSize, style.headColour))
        func text(_ id: ID, _ r: CGRect, _ s: Double = 22) -> Place { Place(id, .text, r, box: box(.top), levels: levels(s, Colour(.ink), lists: true)) }
        let half = round((wide - gap) / 2)
        let plainText = levels(18, Colour(.ink), lists: false)

        let t = title(pen), s = section?(pen) ?? t
        let layouts = [
            SlideLayout(id: "title", kind: .title, name: "Title", places: [
                Place("title", .title, CGRect(x: side, y: round(h * 0.26), width: round(w * 0.7), height: round(h * 0.28)), box: box(.bottom), levels: heading(style.titleSize, style.titleColour, style.titleAlign)),
                Place("subtitle", .subtitle, CGRect(x: side, y: round(h * 0.57), width: round(w * 0.7), height: round(h * 0.16)), box: box(.top), levels: one({ var l = LevelStyle(round(22 * k), Colour(.ink2), align: style.titleAlign); l.before = 0; return l }())),
            ], background: t.0, behind: t.1, showsTheme: t.2),
            SlideLayout(id: "content", kind: .content, name: "Title and text", places: [titlePlace, text("text", CGRect(x: side, y: under, width: wide, height: bodyHeight))]),
            SlideLayout(id: "columns", kind: .columns, name: "Two columns", places: [titlePlace, text("text", CGRect(x: side, y: under, width: half, height: bodyHeight), 20), text("text2", CGRect(x: side + half + gap, y: under, width: half, height: bodyHeight), 20)]),
            SlideLayout(id: "picture", kind: .picture, name: "Picture and text", places: [
                { var p = titlePlace; p.width = half; p.height = round(h * 0.2); return p }(),
                text("text", CGRect(x: side, y: round(h * 0.31), width: half, height: round(h * 0.59)), 18),
                Place("picture", .picture, CGRect(x: side + half + gap, y: round(h * 0.1), width: w - (side + half + gap) - round(h * 0.1), height: round(h * 0.8)), box: box(.middle), levels: one(LevelStyle(round(16 * k), Colour(.ink2), align: .centre))),
            ]),
            SlideLayout(id: "section", kind: .section, name: "Section", places: [
                Place("title", .title, CGRect(x: side, y: round(h * 0.34), width: round(w * 0.7), height: round(h * 0.24)), box: box(.bottom), levels: heading(style.titleSize * 0.85, style.titleColour, style.titleAlign)),
                Place("text", .text, CGRect(x: side, y: round(h * 0.6), width: round(w * 0.7), height: round(h * 0.14)), box: box(.top), levels: one(LevelStyle(round(20 * k), Colour(.ink2), align: style.titleAlign))),
            ], background: s.0, behind: s.1, showsTheme: s.2),
            SlideLayout(id: "titleOnly", kind: .titleOnly, name: "Title only", places: [titlePlace]),
            SlideLayout(id: "empty", kind: .empty, name: "Empty", places: []),
        ]
        return Theme(id: id, name: name, colours: colours.map { RGB($0) }, headFont: head, bodyFont: body, background: background, behind: behind(pen), free: plainText.map { var l = $0; l.before = 0; return l }, layouts: layouts)
    }

    //                                         paper     ink       paper2    ink2      six accents                                                       links
    public static func daylight(_ size: CGSize) -> Theme {
        make("daylight", "Daylight", size, [0xFFFFFF, 0x15233B, 0xEEF3FA, 0x51617A, 0x2563EB, 0xF0692C, 0x0D9488, 0xD99A06, 0x8B5CF6, 0xDB3A78, 0x1D4ED8, 0x6D28D9], "Avenir Next", "Avenir Next",
             background: Filling(Colour(.paper)), style: Style(headBold: true, titleSize: 50),
             behind: { p in [p.shape(.rectangle, 0, 0, p.w, p.h * 0.014, Colour(.accent1))] },
             title: { p in (nil, [p.circle(p.w * 0.93, p.h * 0.2, p.h * 0.46, Colour(.paper2)), p.circle(p.w * 0.99, p.h * 0.86, p.h * 0.3, Colour(.accent1)), p.circle(p.w * 0.815, p.h * 0.8, p.h * 0.075, Colour(.accent2))], false) },
             section: { p in (Filling(Colour(.paper2)), [p.shape(.rectangle, 0, 0, p.w * 0.022, p.h, Colour(.accent1))], false) })
    }
    public static func midnight(_ size: CGSize) -> Theme {
        make("midnight", "Midnight", size, [0x0D1230, 0xF4F6FF, 0x1C2452, 0xB4BEE6, 0x6EA8FF, 0xFF8FA3, 0x5EE0C1, 0xFFD166, 0xB79CFF, 0xFFA45C, 0x9CC4FF, 0xCDB8FF], "Avenir Next", "Avenir Next",
             background: Filling([.init(0, Colour(.paper)), .init(1, Colour(.paper2))], angle: 45), style: Style(headBold: false, titleSize: 52, headSize: 34, bullet: Colour(.accent3)),
             behind: { p in [p.circle(p.w * 1.0, p.h * 1.02, p.h * 0.34, Colour(.accent5, opacity: 14))] },
             title: { p in (nil, [p.circle(p.w * 0.86, p.h * 0.36, p.h * 0.5, Colour(.accent5, opacity: 16)), p.circle(p.w * 0.95, p.h * 0.72, p.h * 0.36, Colour(.accent1, opacity: 20)), p.ring(p.w * 0.84, p.h * 0.42, p.h * 0.17, 2, Colour(.accent3, opacity: 80))], false) })
    }
    public static func paper(_ size: CGSize) -> Theme {
        make("paper", "Paper", size, [0xFAF5EA, 0x33261D, 0xEFE4CF, 0x75604F, 0xAE4A25, 0x3F6B62, 0xC2902F, 0x56698F, 0x8A5A83, 0x7C8B3C, 0x8F3A1B, 0x6B4470], "Georgia", "Georgia",
             background: Filling(Colour(.paper)), style: Style(titleSize: 48, titleAlign: .left, bulletSign: "–"),
             behind: { p in [p.shape(.rectangle, (p.w * 0.0667).rounded() + 7, p.h * 0.247, p.w * 0.075, 2, Colour(.accent1))] },
             title: { p in (nil, [p.shape(.rectangle, p.w * 0.79, 0, p.w * 0.21, p.h, Colour(.accent1)), p.shape(.rectangle, p.w * 0.775, 0, p.w * 0.006, p.h, Colour(.accent3)), p.shape(.rectangle, (p.w * 0.0667).rounded() + 7, p.h * 0.553, p.w * 0.1, 2, Colour(.accent1))], false) })
    }
    public static func forest(_ size: CGSize) -> Theme {
        make("forest", "Forest", size, [0x12332B, 0xF7F3E6, 0x1D4A3E, 0xC6D6C2, 0xE4B657, 0x8FCB9B, 0xF08A5D, 0x7FC4D6, 0xD9A5C6, 0xC9D26A, 0xF0CD80, 0xD9B8E0], "Gill Sans", "Gill Sans",
             background: Filling(Colour(.paper)), style: Style(titleSize: 54, headSize: 37, headColour: Colour(.accent1), bullet: Colour(.accent2)),
             behind: { p in [p.shape(.rectangle, 0, p.h * 0.965, p.w, p.h * 0.035, Colour(.paper2))] },
             title: { p in (nil, [
                p.shape(.triangle, p.w * 0.70, p.h * 0.42, p.w * 0.26, p.h * 0.58, Colour(.paper2)), p.shape(.triangle, p.w * 0.82, p.h * 0.24, p.w * 0.27, p.h * 0.76, Colour(.accent2, -45)),
                p.circle(p.w * 0.79, p.h * 0.2, p.h * 0.07, Colour(.accent1)), p.shape(.rectangle, 0, p.h * 0.965, p.w, p.h * 0.035, Colour(.accent2, -45))], false) })
    }
    public static func sunrise(_ size: CGSize) -> Theme {
        make("sunrise", "Sunrise", size, [0xFFF6EE, 0x3B1C3F, 0xFFDCCB, 0x7C4A66, 0xD9434E, 0x7A3E9D, 0xEE8A1D, 0x2B8C8C, 0xC2407F, 0x5B6BC8, 0xB3323D, 0x6A3391], "Futura", "Avenir Next",
             background: Filling([.init(0, Colour(.paper)), .init(1, Colour(.paper2))], angle: 90), style: Style(titleSize: 46, headSize: 31, bullet: Colour(.accent1)),
             behind: { p in [p.circle(p.w * 0.5, p.h * 1.62, p.h * 0.7, Colour(.accent3, opacity: 22))] },
             title: { p in (Filling([.init(0, Colour(.paper)), .init(0.55, Colour(.paper2)), .init(1, Colour(.accent3, 45))], angle: 90), [p.circle(p.w * 0.82, p.h * 0.95, p.h * 0.52, Colour(.accent3, opacity: 45)), p.circle(p.w * 0.82, p.h * 0.95, p.h * 0.36, Colour(.accent1, opacity: 70))], false) })
    }
    public static func slate(_ size: CGSize) -> Theme {
        make("slate", "Slate", size, [0xF4F5F7, 0x1C232B, 0xDFE3E8, 0x56616D, 0x1F7A8C, 0xE07A2F, 0x4A6FA5, 0x7D9D3A, 0xA64B6B, 0x8A7A5C, 0x17606E, 0x7C3A52], "Helvetica Neue", "Helvetica Neue",
             background: Filling(Colour(.paper)), style: Style(headBold: true, titleSize: 50, headSize: 32, bulletSign: "▪"),
             behind: { p in [p.shape(.rectangle, 0, p.h * 0.1, p.w * 0.012, p.h * 0.13, Colour(.accent2))] },
             title: { p in (nil, [p.shape(.rectangle, p.w * 0.72, 0, p.w * 0.28, p.h, Colour(.ink)), p.shape(.rectangle, p.w * 0.72, p.h * 0.62, p.w * 0.28, p.h * 0.38, Colour(.accent1)), p.shape(.rectangle, p.w * 0.72, p.h * 0.62, p.w * 0.09, p.h * 0.16, Colour(.accent2)), p.shape(.rectangle, 0, p.h * 0.3, p.w * 0.012, p.h * 0.24, Colour(.accent2))], false) })
    }
}

extension Deck {
    /// A layout for a slide of the old theme in a new one.
    static func match(_ old: SlideLayout, in new: Theme) -> SlideLayout {
        if old.kind != .other, let l = new.layouts.first(where: { $0.kind == old.kind }) { return l }
        let texts = old.places.filter { $0.kind == .text }.count, hasTitle = old.places.contains { $0.kind == .title }
        if old.places.contains(where: { $0.kind == .picture }) { return new.layout(.picture, .content) }
        if old.places.contains(where: { $0.kind == .subtitle }) { return new.layout(.title, .content) }
        return texts > 1 ? new.layout(.columns, .content) : texts == 1 ? new.layout(.content) : hasTitle ? new.layout(.titleOnly, .content) : new.layout(.empty, .content)
    }

    /// Moves the items of a slide from the places of one layout to those of another.
    mutating func relay(_ n: Int, from old: SlideLayout, to new: SlideLayout) {
        var s = slides[n], used = Set<ID>(), goal: [ID: Place] = [:]
        // The same place first, then one of the same kind, then any that takes text
        let mine = s.items.compactMap(\.place)
        for p in mine { if let q = new.places.first(where: { $0.id == p }), !used.contains(q.id) { goal[p] = q; used.insert(q.id) } }
        for p in mine where goal[p] == nil {
            guard let was = old.places.first(where: { $0.id == p }) else { continue }
            func isText(_ k: Place.Kind) -> Bool { k == .text || k == .subtitle }
            if let q = new.places.first(where: { !used.contains($0.id) && $0.kind == was.kind }) ?? new.places.first(where: { !used.contains($0.id) && isText($0.kind) && isText(was.kind) }) { goal[p] = q; used.insert(q.id) }
        }
        s.items = s.items.compactMap { i in
            guard let p = i.place else { return i }
            guard let q = goal[p] else {
                // An empty place that the new layout does not have goes; anything else stays as a free item
                if i.isEmptyPlace { return nil }
                var i = i
                i.place = nil
                if let was = old.places.first(where: { $0.id == p }), i.takesText { i.text = i.text.kept(was.levels, over: theme.free) }
                return i
            }
            var i = i
            let was = old.places.first { $0.id == p }
            i.place = q.id
            if let was, i.frame == was.frame, i.turn == 0 { i.frame = q.frame }
            if let was, i.box == was.box { i.box = q.box }
            return i
        }
        for q in new.places where !used.contains(q.id) { s.items.append(q.item) }
        s.layout = new.id
        slides[n] = s
    }

    public mutating func use(_ new: Theme) {
        let old = theme
        // All layouts are found in the old theme, then the theme changes, then the slides move
        let ways = slides.map { s -> (SlideLayout, SlideLayout) in let l = layout(s); return (l, Self.match(l, in: new)) }
        theme = new
        for n in slides.indices { relay(n, from: ways[n].0, to: ways[n].1) }
    }

    public static func newSlide(_ l: SlideLayout) -> Slide { Slide(layout: l.id, items: l.places.map(\.item)) }
}

extension RichText {
    /// Says itself what until now the place said, where that is not the same as what comes now.
    func kept(_ was: [LevelStyle], over now: [LevelStyle]) -> RichText {
        var t = self
        for n in t.paragraphs.indices {
            let l = min(max(t.paragraphs[n].style.level, 0), 4), a = was[l], b = now[l]
            var s = t.paragraphs[n].style
            if s.align == nil, a.align != b.align { s.align = a.align }
            if s.list == nil, a.list != b.list { s.list = a.list }
            if s.indent == nil, a.indent != b.indent { s.indent = a.indent }
            if s.hang == nil, a.hang != b.hang { s.hang = a.hang }
            if s.bullet == nil, a.list == .bullet, a.bullet != b.bullet { s.bullet = a.bullet }
            if s.before == nil, a.before != b.before { s.before = a.before }
            if s.after == nil, a.after != b.after { s.after = a.after }
            if s.spacing == nil, a.spacing != b.spacing { s.spacing = a.spacing }
            t.paragraphs[n].style = s
            for r in t.paragraphs[n].runs.indices {
                var q = t.paragraphs[n].runs[r].style
                if q.size == nil, a.size != b.size { q.size = a.size }
                if q.colour == nil, a.colour != b.colour { q.colour = a.colour }
                if q.font == nil, a.font != b.font { q.font = a.font }
                if q.bold == nil, a.bold != b.bold { q.bold = a.bold }
                if q.italic == nil, a.italic != b.italic { q.italic = a.italic }
                t.paragraphs[n].runs[r].style = q
            }
        }
        return t
    }
}
