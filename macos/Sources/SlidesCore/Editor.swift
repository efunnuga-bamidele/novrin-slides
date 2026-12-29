import CoreGraphics
import Foundation

/// Every change to a presentation, what is picked, and undo. A plain value, so a step back is the old value.
public struct Editor: Sendable {
    public struct Step: Sendable { public let title: String; let deck: Deck; let slideID: ID; let selection: Set<ID>; let slides: Set<ID> }

    public private(set) var deck: Deck
    /// The slide in the window.
    public private(set) var index = 0
    /// The picked things on it.
    public var selection: Set<ID> = [] { didSet { if selection != oldValue { merging = nil } } }
    /// The picked slides in the list, always with the one in the window.
    public private(set) var pickedSlides: Set<ID> = []
    public private(set) var undos: [Step] = [], redos: [Step] = []
    private var open: Step?
    private var merging: (key: String, until: Date)?
    static let mostSteps = 300

    public init(_ deck: Deck) {
        self.deck = deck
        if deck.slides.isEmpty { self.deck.slides = [Deck.newSlide(deck.theme.layout(.title))] }
        pickedSlides = [self.deck.slides[0].id]
    }

    public var slide: Slide { deck.slides[index] }
    public var picked: [Item] { selection.isEmpty ? [] : slide.items.filter { selection.contains($0.id) } }
    public func item(_ id: ID) -> Item? { slide.items.first { $0.id == id } }

    // MARK: Undo

    private func step(_ title: String) -> Step { Step(title: title, deck: deck, slideID: slide.id, selection: selection, slides: pickedSlides) }
    /// For the way back: the slide that is different in `old`, also when another one is shown just now.
    private func step(_ title: String, since old: Deck) -> Step {
        let before = Dictionary(old.slides.map { ($0.id, $0) }) { a, _ in a }
        guard before[slide.id] == slide, let other = deck.slides.first(where: { before[$0.id] != $0 }) else { return step(title) }
        return Step(title: title, deck: deck, slideID: other.id, selection: [], slides: [other.id])
    }
    private mutating func push(_ s: Step) {
        guard s.deck != deck else { return }
        undos.append(s)
        if undos.count > Self.mostSteps { undos.removeFirst() }
        redos = []
    }
    /// One change that can be undone. Changes with the same `key` shortly after each other are one step.
    private mutating func change(_ title: String, key: String? = nil, _ body: (inout Editor) -> Void) {
        if open != nil { body(&self); return }
        let before = step(title)
        let goesOn = key != nil && merging?.key == key && merging!.until > Date() && !undos.isEmpty
        let steps = (undos, redos)
        body(&self)
        (undos, redos) = steps
        if goesOn { if before.deck != deck { redos = [] } } else { push(before) }
        merging = key.map { ($0, Date().addingTimeInterval(1.2)) }
    }
    private mutating func edit(_ body: (inout Slide) -> Void) { body(&deck.slides[index]) }
    private mutating func editItems(_ ids: Set<ID>, _ body: (inout Item) -> Void) { for n in deck.slides[index].items.indices where ids.contains(deck.slides[index].items[n].id) { body(&deck.slides[index].items[n]) } }

    /// Everything until `end` is one step: a drag.
    public mutating func begin(_ title: String) { end(); open = step(title); merging = nil }
    public mutating func end() { if let s = open { open = nil; push(s) } }
    /// Back to how it was at `begin`.
    public mutating func cancel() { if let s = open { open = nil; restore(s) } }
    public var isOpen: Bool { open != nil }
    /// The next change is a step of its own.
    public mutating func pause() { merging = nil }

    private mutating func restore(_ s: Step) {
        // The slide where the change was
        deck = s.deck
        index = deck.slides.firstIndex { $0.id == s.slideID } ?? min(index, deck.slides.count - 1)
        selection = s.selection
        pickedSlides = s.slides.intersection(deck.slides.map(\.id)).union([slide.id])
        merging = nil
    }
    public mutating func undo() {
        end()
        guard let s = undos.popLast() else { return }
        redos.append(step(s.title, since: s.deck)); restore(s)
    }
    public mutating func redo() {
        end()
        guard let s = redos.popLast() else { return }
        undos.append(step(s.title, since: s.deck)); restore(s)
    }
    public mutating func replaceAll(_ new: Deck, title: String) {
        end()
        change(title) { e in e.deck = new.slides.isEmpty ? Editor(new).deck : new; e.index = min(e.index, e.deck.slides.count - 1); e.selection = []; e.pickedSlides = [e.slide.id] }
    }

    // MARK: Slides

    public mutating func goTo(_ n: Int, adding: Bool = false, through: Bool = false) {
        guard deck.slides.indices.contains(n) else { return }
        end()
        let id = deck.slides[n].id
        if through { pickedSlides = Set(deck.slides[min(index, n)...max(index, n)].map(\.id)); if n != index { index = n; selection = [] }; return }
        if adding, pickedSlides.contains(id), pickedSlides.count > 1 {
            pickedSlides.remove(id)
            if n == index { index = deck.slides.firstIndex { pickedSlides.contains($0.id) }!; selection = [] }
            return
        }
        pickedSlides = adding ? pickedSlides.union([id]) : [id]
        if n != index { index = n; selection = [] }
        merging = nil
    }
    public mutating func pickAllSlides() { pickedSlides = Set(deck.slides.map(\.id)) }
    public var pickedIndices: [Int] { deck.slides.indices.filter { pickedSlides.contains(deck.slides[$0].id) } }

    private mutating func put(_ new: [Slide], at n: Int) {
        guard !new.isEmpty else { return }
        deck.slides.insert(contentsOf: new, at: n)
        index = n; selection = []; pickedSlides = Set(new.map(\.id))
    }
    public var canAddSlide: Bool { deck.slides.count < Limits.slides }
    /// After the one in the window. Without a layout: text after a title slide, otherwise the same again.
    public mutating func addSlide(_ layout: SlideLayout? = nil) {
        guard canAddSlide else { return }
        end()
        let now = deck.layout(slide), l = layout ?? ([.title, .section, .empty].contains(now.kind) || now.places.isEmpty ? deck.theme.layout(.content, now.kind) : now)
        change("New Slide") { e in
            var s = Deck.newSlide(l)
            s.transition = e.slide.transition
            e.put([s], at: e.index + 1)
        }
    }
    public mutating func duplicateSlides() {
        let all = pickedIndices.map { deck.slides[$0] }
        guard !all.isEmpty, deck.slides.count + all.count <= Limits.slides else { return }
        end()
        change(all.count == 1 ? "Duplicate Slide" : "Duplicate Slides") { e in e.put(all.map(Self.renewed), at: e.pickedIndices.last! + 1) }
    }
    /// One slide always stays: an empty one when all were deleted.
    public mutating func deleteSlides() {
        end()
        let gone = pickedSlides
        change(gone.count == 1 ? "Delete Slide" : "Delete Slides") { e in
            let first = e.pickedIndices.first ?? 0
            e.deck.slides.removeAll { gone.contains($0.id) }
            if e.deck.slides.isEmpty { e.deck.slides = [Deck.newSlide(e.deck.theme.layout(.title))] }
            e.index = min(first, e.deck.slides.count - 1); e.selection = []; e.pickedSlides = [e.slide.id]
        }
    }
    /// Puts the picked slides in front of the one that is number `n` now; `n` may be the count.
    public mutating func moveSlides(to n: Int) {
        guard 0...deck.slides.count ~= n else { return }
        end()
        let ids = pickedSlides, now = slide.id
        change(ids.count == 1 ? "Move Slide" : "Move Slides") { e in
            let moved = e.deck.slides.filter { ids.contains($0.id) }, at = e.deck.slides[..<n].filter { !ids.contains($0.id) }.count
            var rest = e.deck.slides.filter { !ids.contains($0.id) }
            rest.insert(contentsOf: moved, at: at)
            e.deck.slides = rest
            e.index = rest.firstIndex { $0.id == now }!
        }
    }
    public mutating func moveSlides(by: Int) {
        let all = pickedIndices
        guard let a = all.first, let b = all.last else { return }
        if by < 0, a > 0 { moveSlides(to: a - 1) } else if by > 0, b < deck.slides.count - 1 { moveSlides(to: b + 2) }
    }
    private mutating func forPicked(_ title: String, key: String? = nil, all: Bool = false, _ body: (inout Slide) -> Void) {
        change(title, key: key) { e in for n in all ? Array(e.deck.slides.indices) : e.pickedIndices { body(&e.deck.slides[n]) } }
    }
    public mutating func setHidden(_ on: Bool) { forPicked(on ? "Hide Slide" : "Show Slide") { $0.isHidden = on } }
    public mutating func setTransition(_ t: Transition, all: Bool = false) { forPicked("Transition", all: all) { $0.transition = t } }
    public mutating func setBackground(_ f: Filling?, key: String? = nil) { forPicked("Background", key: key) { $0.background = f } }
    public mutating func setBackground(picture data: Data) throws(Trouble) {
        let p = try Pictures.prepared(data)
        change("Background") { e in e.deck.pictures[p.id] = p.data; for n in e.pickedIndices { e.deck.slides[n].background = Filling(picture: p.id) } }
    }
    public mutating func setNotes(_ t: String) { change("Typing Notes", key: "notes " + slide.id) { e in e.edit { $0.notes = t } } }
    public mutating func setLayout(_ l: SlideLayout) {
        end()
        change("Layout") { e in
            for n in e.pickedIndices { e.deck.relay(n, from: e.deck.layout(e.deck.slides[n]), to: l) }
            e.selection = []
            e.refit(slides: e.pickedIndices)
        }
    }
    public mutating func use(_ t: Theme) {
        end()
        let numbers = hasNumbers
        change("Theme") { e in
            e.deck.use(t); e.selection = []
            if numbers { e.deck.theme.behind.append(Self.number(e.deck)) }
            e.refit(slides: Array(e.deck.slides.indices))
        }
    }

    // MARK: Slide numbers

    public var hasNumbers: Bool { deck.theme.behind.contains { $0.text.paragraphs.contains { $0.runs.contains { $0.field == .number } } } }
    static func number(_ d: Deck) -> Item {
        let h = (d.height * 0.05).rounded(), w = (d.width * 0.1).rounded()
        var i = Item(.text, id: "number", at: CGRect(x: d.width - w - (d.width * 0.02).rounded(), y: d.height - h - (d.height * 0.03).rounded(), width: w, height: h)), s = RunStyle(), p = ParagraphStyle()
        s.size = (d.height * 12 / 540).rounded(); s.colour = Colour(.ink2); p.align = .right
        i.box = TextBox(.middle); i.text = RichText([Paragraph([Run("1", s, field: .number)], p)])
        return i
    }
    /// On every slide where what the theme draws is seen.
    public mutating func setNumbers(_ on: Bool) {
        guard on != hasNumbers else { return }
        change(on ? "Add Slide Numbers" : "Remove Slide Numbers") { e in
            if on { e.deck.theme.behind.append(Self.number(e.deck)) } else { e.deck.theme.behind.removeAll { $0.text.paragraphs.contains { $0.runs.contains { $0.field == .number } } } }
        }
    }

    // MARK: Picking

    /// All that is in the same outermost group.
    public func whole(_ ids: Set<ID>) -> Set<ID> {
        let groups = Set(slide.items.filter { ids.contains($0.id) }.compactMap(\.groups.first))
        return groups.isEmpty ? ids : ids.union(slide.items.filter { $0.groups.first.map(groups.contains) ?? false }.map(\.id))
    }
    /// `alone`: one thing out of its group.
    public mutating func pick(_ id: ID?, adding: Bool = false, alone: Bool = false) {
        guard let id else { if !adding { selection = [] }; return }
        let all = alone ? [id] : whole([id])
        if !adding { selection = all } else if selection.contains(id) { selection.subtract(all) } else { selection.formUnion(all) }
    }
    public mutating func pickAll() { selection = Set(slide.items.map(\.id)) }
    /// The next or the one before, for the Tab key.
    public mutating func pickNext(_ by: Int) {
        let all = Unit.all(slide.items)
        guard !all.isEmpty else { return }
        let now = all.firstIndex { !$0.ids.isDisjoint(with: selection) }
        selection = all[now.map { (($0 + by) % all.count + all.count) % all.count } ?? (by > 0 ? 0 : all.count - 1)].ids
    }
    public func inside(_ r: CGRect) -> Set<ID> {
        let within = Set(slide.items.filter { r.contains($0.bounds) }.map(\.id))
        // A group only as a whole
        return within.filter { whole([$0]).isSubset(of: within) }
    }

    // MARK: Adding and deleting

    public var hasRoom: Bool { slide.items.count < Limits.items }
    @discardableResult private mutating func add(_ i: Item, _ title: String) -> ID {
        change(title) { e in e.edit { $0.items.append(i) }; e.selection = [i.id] }
        return i.id
    }
    /// The unit in which new things are measured: 1 on a slide 540 points high.
    private var k: Double { deck.height / 540 }
    private func middle(_ w: Double, _ h: Double) -> CGRect {
        var r = CGRect(x: ((deck.width - w) / 2).rounded(), y: ((deck.height - h) / 2).rounded(), width: w.rounded(), height: h.rounded())
        // Not exactly on top of another
        for _ in 0..<20 where slide.items.contains(where: { $0.frame.origin == r.origin }) { r.origin.x += 16; r.origin.y += 16 }
        return r
    }
    @discardableResult public mutating func addText(at r: CGRect? = nil) -> ID {
        var i = Item(.text, at: r ?? middle(300 * k, 40 * k))
        i.box.fit = .grow
        return add(Self.fitted(i, slide, deck), "Add Text")
    }
    @discardableResult public mutating func addShape(_ f: Figure, at r: CGRect? = nil) -> ID {
        let size: CGSize = switch f { case .rectangle, .rounded, .speech, .roundSpeech, .cloud, .homePlate, .chevron, .arrowRight, .arrowLeft, .arrowBoth: CGSize(width: 220, height: 130); default: CGSize(width: 150, height: 150) }
        var i = Item(.shape, at: r ?? middle(size.width * k, size.height * k))
        i.form = f; i.fill = Filling(Colour(.accent1)); i.box = TextBox(.middle)
        i.text.paragraphs[0].style.align = .centre
        return add(i, "Add \(f.title)")
    }
    /// Which of the theme's two main colours can be read better on this one.
    public static func readable(on c: Colour, _ t: Theme) -> Colour { let on = t.rgb(c); return t[.paper].contrast(on) >= min(3, t[.ink].contrast(on)) ? Colour(.paper) : Colour(.ink) }
    /// How writing begins in a thing without text: on a colour of its own in the one that can be read there.
    public func startStyle(_ i: Item) -> RunStyle {
        var s = RunStyle()
        if i.place == nil, let c = i.fill?.plain ?? i.fill?.stops.first?.colour, c.opacity > 50, Self.readable(on: c, deck.theme) != Colour(.ink) { s.colour = Self.readable(on: c, deck.theme) }
        return s
    }
    @discardableResult public mutating func addLine(from a: CGPoint? = nil, to b: CGPoint? = nil, tip: Tip = .none) -> ID {
        let r = middle(240 * k, 0)
        var i = Item(.line, at: r)
        i.setEnds(a ?? r.origin, b ?? CGPoint(x: r.maxX, y: r.minY))
        i.stroke = Border(Colour(.ink), (2.5 * k * 2).rounded() / 2, endTip: tip)
        return add(i, tip == .none ? "Add Line" : "Add Arrow")
    }
    /// Into the picked or first empty place for a picture, filling it; otherwise in the middle.
    @discardableResult public mutating func addPicture(_ data: Data, about: String = "", at point: CGPoint? = nil) throws(Trouble) -> ID {
        let p = try Pictures.prepared(data)
        let spot = point == nil ? slide.items.first { $0.isEmptyPlace && (selection.contains($0.id) || deck.place($0, slide)?.kind == .picture) } : slide.items.first { $0.isEmptyPlace && $0.frame.contains(point!) && deck.place($0, slide)?.kind != .title }
        var i: Item
        if let spot {
            i = Item(.picture, id: spot.id, at: spot.frame, place: deck.place(spot, slide)?.kind == .picture ? spot.place : nil)
            i.picture = Self.filling(PictureUse(p.id), p.size, spot.frame.size)
        } else {
            let s = min(1, deck.width * 0.7 / p.size.width, deck.height * 0.7 / p.size.height)
            var r = middle(max(1, p.size.width * s), max(1, p.size.height * s))
            if let point { r.origin = CGPoint(x: point.x - r.width / 2, y: point.y - r.height / 2) }
            i = Item(.picture, at: r)
            i.picture = PictureUse(p.id)
        }
        i.about = about
        change("Add Picture") { e in
            e.deck.pictures[p.id] = p.data
            e.edit { s in if let n = s.items.firstIndex(where: { $0.id == i.id }) { s.items[n] = i } else { s.items.append(i) } }
            e.selection = [i.id]
        }
        return i.id
    }
    /// Cut so that it fills a box without being stretched.
    static func filling(_ use: PictureUse, _ size: CGSize, _ box: CGSize) -> PictureUse {
        var u = PictureUse(use.id)
        guard size.width > 0, size.height > 0, box.width > 0, box.height > 0 else { return u }
        let a = size.width / size.height, b = box.width / box.height
        if a > b { u.left = ((1 - b / a) / 2).rounded(to: 100_000); u.right = u.left } else { u.top = ((1 - a / b) / 2).rounded(to: 100_000); u.bottom = u.top }
        return u
    }
    public mutating func replacePicture(_ id: ID, _ data: Data) throws(Trouble) {
        let p = try Pictures.prepared(data)
        change("Replace Picture") { e in
            e.deck.pictures[p.id] = p.data
            e.editItems([id]) { i in guard i.kind == .picture else { return }; i.picture = Self.filling(PictureUse(p.id), p.size, i.frame.size) }
        }
    }
    /// Tables and charts go where there is an empty place for text.
    private mutating func addBlock(_ i: Item, _ title: String) -> ID {
        var i = i
        let spot = slide.items.first { $0.isEmptyPlace && selection.contains($0.id) && deck.place($0, slide)?.kind != .title } ?? slide.items.first { $0.isEmptyPlace && deck.place($0, slide)?.kind == .text }
        if let spot {
            i.id = spot.id
            if var t = i.table { t.columns = t.columns.map { _ in spot.width / Double(t.columns.count) }; i.table = t; i.frame = CGRect(x: spot.x, y: spot.y, width: spot.width, height: t.rows.reduce(0, +)) } else { i.frame = spot.frame }
        }
        i = Self.fitted(i, slide, deck)
        change(title) { e in
            e.edit { s in if let n = s.items.firstIndex(where: { $0.id == i.id }) { s.items[n] = i } else { s.items.append(i) } }
            e.selection = [i.id]
        }
        return i.id
    }
    @discardableResult public mutating func addTable(rows: Int = 4, columns: Int = 3) -> ID {
        let r = middle(600 * k, Double(rows) * 36 * k)
        var i = Item(.table, at: r)
        i.table = Table(rows: min(max(1, rows), Limits.rows), columns: min(max(1, columns), Limits.columns), width: r.width, rowHeight: 36 * k)
        return addBlock(i, "Add Table")
    }
    @discardableResult public mutating func addChart(_ kind: Chart.Kind) -> ID {
        var i = Item(.chart, at: middle(560 * k, 320 * k))
        i.chart = kind == .pie ? Chart(.pie, labels: ["One", "Two", "Three"], series: [.init("Share", [50, 30, 20])]) : Chart(kind, labels: ["First", "Second", "Third", "Fourth"], series: [.init("This year", [4, 6, 5, 8]), .init("Last year", [3, 4, 5, 6])])
        return addBlock(i, "Add Chart")
    }
    /// A place with something in it becomes empty first; an empty one goes.
    public mutating func delete() {
        guard !selection.isEmpty else { return }
        change("Delete") { e in
            let gone = e.selection, d = e.deck
            e.edit { s in
                let was = s
                s.items = s.items.compactMap { i in
                    guard gone.contains(i.id) else { return i }
                    guard !i.isEmptyPlace, let p = d.place(i, was) else { return nil }
                    var new = p.item
                    new.id = i.id
                    return new
                }
            }
            e.selection = []
        }
    }

    // MARK: Moving

    /// Moves things from where they are in `start`. Called again and again while dragging.
    public mutating func move(_ ids: Set<ID>, from start: Slide, by d: CGVector) {
        guard start.id == slide.id else { return }
        change("Move") { e in e.editItems(ids) { i in if let s = start.items.first(where: { $0.id == i.id }) { i.x = s.x + d.dx; i.y = s.y + d.dy } } }
    }
    public mutating func nudge(_ d: CGVector) {
        guard !selection.isEmpty else { return }
        change("Move", key: "nudge") { e in e.editItems(e.selection) { $0.x += d.dx; $0.y += d.dy } }
    }
    public static let smallest = 4.0
    /// From the rectangle `old` round the things in `start` to `new`.
    public mutating func resize(_ ids: Set<ID>, from start: Slide, _ old: CGRect, to new: CGRect) {
        guard start.id == slide.id else { return }
        let kx = old.width > 0.01 ? new.width / old.width : 1, ky = old.height > 0.01 ? new.height / old.height : 1
        change("Resize") { e in
            let s = e.slide, d = e.deck
            e.editItems(ids) { i in
                guard let was = start.items.first(where: { $0.id == i.id }) else { return }
                func at(_ p: CGPoint) -> CGPoint { CGPoint(x: new.minX + (p.x - old.minX) * kx, y: new.minY + (p.y - old.minY) * ky) }
                i = was
                if was.kind == .line { let (a, b) = was.ends; i.setEnds(at(a), at(b)); return }
                // A thing lying on its side changes its other measure
                let isAcross = abs(sin(was.turn * .pi / 180)) > 0.7, m = at(was.frame.middle), w = max(Self.smallest, was.width * (isAcross ? ky : kx)), h = max(Self.smallest, was.height * (isAcross ? kx : ky))
                i.frame = CGRect(x: m.x - w / 2, y: m.y - h / 2, width: w, height: h)
                Self.sized(&i, was)
                i = Self.fitted(i, s, d)
            }
        }
    }
    /// One thing, which may be turned.
    public mutating func setFrame(_ id: ID, _ r: CGRect, title: String = "Resize", key: String? = nil) {
        change(title, key: key) { e in
            let s = e.slide, d = e.deck
            e.editItems([id]) { i in
                let was = i
                i.frame = CGRect(x: r.minX, y: r.minY, width: i.kind == .line ? r.width : max(Self.smallest, r.width), height: i.kind == .line ? r.height : max(Self.smallest, r.height))
                Self.sized(&i, was)
                i = Self.fitted(i, s, d)
            }
        }
    }
    /// The rows and columns of a table follow its frame.
    private static func sized(_ i: inout Item, _ was: Item) {
        guard var t = i.table, let old = was.table else { return }
        let kx = i.width / max(1, old.columns.reduce(0, +)), ky = i.height / max(1, old.rows.reduce(0, +))
        t.columns = old.columns.map { max(8, $0 * kx) }; t.rows = old.rows.map { max(4, $0 * ky) }
        i.table = t
    }
    public mutating func setEnds(_ id: ID, _ a: CGPoint, _ b: CGPoint) { change("Move Line End") { e in e.editItems([id]) { $0.setEnds(a, b) } } }
    public mutating func turn(_ id: ID, to degrees: Double, key: String? = nil) {
        change("Turn", key: key) { e in e.editItems([id]) { i in guard i.kind != .table, i.kind != .chart else { return }; let t = degrees.truncatingRemainder(dividingBy: 360); i.turn = t < 0 ? t + 360 : t } }
    }
    public mutating func flip(across: Bool) {
        change("Flip") { e in e.editItems(e.selection) { i in
            guard i.kind == .shape || i.kind == .picture || i.kind == .line else { return }
            if across { i.flipX.toggle() } else { i.flipY.toggle() }
        } }
    }

    /// Boxes that grow with their text, and rows of tables, as high as the text needs.
    static func fitted(_ i: Item, _ s: Slide, _ d: Deck) -> Item {
        var i = i
        if i.takesText, i.box.fit == .grow {
            for _ in 0..<4 {
                let room = Painter.room(i), need = TextLayout(i.text, d.levels(i, s), d.theme, width: room.width, wraps: i.box.wraps).size.height
                let more = need - (Forms.room(i).height - i.box.top - i.box.bottom)
                if abs(more) < 0.5 { break }
                i.height = max(Self.smallest, ((i.height + more) * 100).rounded() / 100)
                if i.kind == .text { break }
            }
        }
        if var t = i.table {
            let a = TableArt(t, at: i.frame, d.theme, number: nil)
            t.rows = t.rows.indices.map { max(t.rows[$0], ((a.rows[$0 + 1] - a.rows[$0]) * 100).rounded(.up) / 100) }
            i.table = t
            i.width = t.columns.reduce(0, +); i.height = t.rows.reduce(0, +)
        }
        return i
    }
    private mutating func refit(slides: [Int]) {
        for n in slides { let s = deck.slides[n]; for k in s.items.indices where s.items[k].table != nil || s.items[k].takesText && s.items[k].box.fit == .grow { deck.slides[n].items[k] = Self.fitted(s.items[k], s, deck) } }
    }

    // MARK: Text

    /// Sets a text while it is being written. `key` holds typing together.
    public mutating func setText(_ id: ID, cell: (Int, Int)? = nil, _ t: RichText, title: String = "Typing", key: String? = nil) {
        guard t.length <= Limits.text else { return }
        change(title, key: key) { e in
            let s = e.slide, d = e.deck
            e.editItems([id]) { i in
                if let (r, c) = cell { guard let t0 = i.table, t0.cells.indices.contains(r), t0.cells[r].indices.contains(c) else { return }; i.table!.cells[r][c].text = t } else { i.text = t }
                i = Self.fitted(i, s, d)
            }
        }
    }
    /// Changes the text of the picked things; `body` gets the text and the looks it starts from.
    public mutating func formatText(_ title: String, key: String? = nil, _ body: (inout RichText, [LevelStyle]) -> Void) {
        guard !selection.isEmpty else { return }
        change(title, key: key) { e in
            let s = e.slide, d = e.deck
            e.editItems(e.selection) { i in
                if i.takesText { body(&i.text, d.levels(i, s)) }
                if var t = i.table { for r in t.cells.indices { for c in t.cells[r].indices { body(&t.cells[r][c].text, d.theme.free) } }; i.table = t }
                i = Self.fitted(i, s, d)
            }
        }
    }

    // MARK: Looks

    public mutating func style(_ title: String, key: String? = nil, _ body: (inout Item) -> Void) {
        guard !selection.isEmpty else { return }
        change(title, key: key) { e in
            let s = e.slide, d = e.deck
            e.editItems(e.selection) { body(&$0); $0 = Self.fitted($0, s, d) }
        }
    }

    // MARK: Order and groups

    public enum Order: Sendable { case front, back, forward, backward }
    public mutating func order(_ o: Order) {
        let ids = selection
        guard !ids.isEmpty else { return }
        let title = switch o { case .front: "Bring to Front"; case .back: "Send to Back"; case .forward: "Bring Forward"; case .backward: "Send Backward" }
        change(title) { e in e.edit { s in
            // Groups go as one
            var units = Unit.all(s.items).map { u in (u, s.items.filter { u.ids.contains($0.id) }) }
            let isMine = { (u: Unit) in !u.ids.isDisjoint(with: ids) }
            switch o {
            case .front: units = units.filter { !isMine($0.0) } + units.filter { isMine($0.0) }
            case .back: units = units.filter { isMine($0.0) } + units.filter { !isMine($0.0) }
            case .forward: for n in units.indices.dropLast().reversed() where isMine(units[n].0) && !isMine(units[n + 1].0) { units.swapAt(n, n + 1) }
            case .backward: for n in units.indices.dropFirst() where isMine(units[n].0) && !isMine(units[n - 1].0) { units.swapAt(n, n - 1) }
            }
            s.items = units.flatMap(\.1)
        } }
    }
    /// Places nobody has written in stay out of groups, and stay on the slide.
    public var canGroup: Bool { Unit.all(picked.filter { !$0.isEmptyPlace }).count > 1 && picked.allSatisfy { $0.groups.count < Limits.groups } }
    public mutating func group() {
        guard canGroup else { return }
        let g = freshID()
        change("Group") { e in
            let empty = Set(e.slide.items.filter(\.isEmptyPlace).map(\.id))
            e.selection = e.whole(e.selection).subtracting(empty)
            // A place in a group is no place any more
            let s = e.slide, d = e.deck
            e.editItems(e.selection) { $0 = Self.freed($0, s, d); $0.groups.insert(g, at: 0) }
            e.edit { $0.items = Deck.gathered($0.items) }
        }
    }
    public var canUngroup: Bool { picked.contains { !$0.groups.isEmpty } }
    public mutating func ungroup() {
        guard canUngroup else { return }
        change("Ungroup") { e in e.selection = e.whole(e.selection); e.editItems(e.selection) { if !$0.groups.isEmpty { $0.groups.removeFirst() } } }
    }
    /// The same thing without a place, looking as before.
    static func freed(_ i: Item, _ s: Slide, _ d: Deck) -> Item {
        guard let p = d.place(i, s) else { return i }
        var i = i
        i.place = nil
        if i.takesText { i.text = i.text.kept(p.levels, over: d.theme.free) }
        return i
    }

    // MARK: Align and distribute

    public enum Edge: CaseIterable, Sendable { case left, middle, right, top, centre, bottom }
    /// The picked things, where a group counts as one.
    var units: [Unit] { Unit.all(picked) }

    /// One thing goes to the edge of the slide, several to each other.
    public mutating func align(_ edge: Edge) {
        let all = units
        guard !all.isEmpty else { return }
        let r = all.count == 1 ? deck.bounds : CGRect.around(all.map(\.frame))
        change("Align") { e in
            for u in all {
                let d: CGVector = switch edge {
                case .left: CGVector(dx: r.minX - u.frame.minX, dy: 0)
                case .middle: CGVector(dx: r.midX - u.frame.midX, dy: 0)
                case .right: CGVector(dx: r.maxX - u.frame.maxX, dy: 0)
                case .top: CGVector(dx: 0, dy: r.minY - u.frame.minY)
                case .centre: CGVector(dx: 0, dy: r.midY - u.frame.midY)
                case .bottom: CGVector(dx: 0, dy: r.maxY - u.frame.maxY)
                }
                e.editItems(u.ids) { $0.x += d.dx; $0.y += d.dy }
            }
        }
    }
    public var canDistribute: Bool { units.count > 2 }
    /// The same gap between all; the outermost two stay.
    public mutating func distribute(across: Bool) {
        let all = units.sorted { across ? $0.frame.midX < $1.frame.midX : $0.frame.midY < $1.frame.midY }
        guard all.count > 2 else { return }
        func low(_ r: CGRect) -> CGFloat { across ? r.minX : r.minY }
        func long(_ r: CGRect) -> CGFloat { across ? r.width : r.height }
        let first = all[0].frame, last = all[all.count - 1].frame
        let gap = (low(last) - low(first) - long(first) - all[1..<all.count - 1].reduce(0) { $0 + long($1.frame) }) / CGFloat(all.count - 1)
        change("Distribute") { e in
            var at = low(first) + long(first) + gap
            for u in all[1..<all.count - 1] {
                let d = at - low(u.frame)
                e.editItems(u.ids) { if across { $0.x += d } else { $0.y += d } }
                at += long(u.frame) + gap
            }
        }
    }

    // MARK: Tables and charts

    public mutating func setTable(_ id: ID, _ title: String, key: String? = nil, _ body: (inout Table) -> Void) {
        change(title, key: key) { e in
            let s = e.slide, d = e.deck
            e.editItems([id]) { i in guard var t = i.table else { return }; body(&t); i.table = t; i = Self.fitted(i, s, d) }
        }
    }
    public mutating func setChart(_ id: ID, _ title: String = "Change Chart", key: String? = nil, _ body: (inout Chart) -> Void) {
        change(title, key: key) { e in e.editItems([id]) { i in guard var c = i.chart else { return }; body(&c); i.chart = c } }
    }

    // MARK: Copying

    /// The picked things as a presentation with one slide.
    public var copied: Deck? {
        let all = picked.filter { !$0.isEmptyPlace }.map { Self.freed($0, slide, deck) }
        guard !all.isEmpty else { return nil }
        var d = deck
        var l = SlideLayout(id: "copy", kind: .empty, name: "copy", places: [])
        l.showsTheme = false
        d.theme.layouts = [l]; d.theme.behind = []
        d.slides = [Slide(layout: l.id, items: all)]
        d.properties = [:]
        return d.inOrder()
    }
    /// The picked slides as a presentation of their own.
    public var copiedSlides: Deck { var d = deck; d.slides = pickedIndices.map { deck.slides[$0] }; d.properties = [:]; return d.inOrder() }

    /// Puts things in, with ids of their own.
    @discardableResult public mutating func paste(_ from: Deck, title: String = "Paste") -> Bool {
        guard let all = from.slides.first?.items, !all.isEmpty, slide.items.count + all.count <= Limits.items else { return false }
        change(title) { e in
            var new = Self.renewed(Slide(layout: "", items: all)).items
            // Beside the old ones when they came from here
            var by = 0.0
            while by < 400, e.slide.items.contains(where: { i in new.contains { abs($0.x + by - i.x) < 0.01 && abs($0.y + by - i.y) < 0.01 && $0.kind == i.kind } }) { by += 16 }
            for n in new.indices { new[n].x += by; new[n].y += by; if !from.theme.free.elementsEqual(e.deck.theme.free) { new[n].text = new[n].text.kept(from.theme.free, over: e.deck.theme.free) } }
            e.deck.pictures.merge(from.pictures) { a, _ in a }
            e.edit { $0.items += new }
            e.selection = Set(new.map(\.id))
        }
        return true
    }
    /// After the slide in the window. They take the looks of this presentation.
    @discardableResult public mutating func pasteSlides(_ from: Deck, title: String = "Paste Slides") -> Bool {
        guard deck.slides.count + from.slides.count <= Limits.slides else { return false }
        end()
        change(title) { e in
            e.deck.pictures.merge(from.pictures) { a, _ in a }
            let at = (e.pickedIndices.last ?? e.index) + 1
            e.put(from.slides.map { var s = Self.renewed($0); s.layout = e.deck.theme.layouts[0].id; return s }, at: at)
            for (n, s) in from.slides.enumerated() {
                let l = from.layout(s), same = e.deck.theme.layouts.first { $0 == l }
                e.deck.relay(at + n, from: l, to: same ?? Deck.match(l, in: e.deck.theme))
            }
            e.refit(slides: Array(at..<at + from.slides.count))
        }
        return true
    }
    public mutating func duplicate() { if let d = copied { paste(d, title: "Duplicate") } }

    static func renewed(_ s: Slide) -> Slide {
        var new: [ID: ID] = [:], s = s
        s.id = freshID()
        for i in s.items.indices { s.items[i].id = freshID(); s.items[i].groups = s.items[i].groups.map { g in if let k = new[g] { return k }; let k = freshID(); new[g] = k; return k } }
        return s
    }
}

/// A thing, or all things of an outermost group.
struct Unit {
    var ids: Set<ID>
    var frame: CGRect

    static func all(_ items: [Item]) -> [Unit] {
        var out: [Unit] = [], groups: [ID: Int] = [:]
        for i in items {
            if let g = i.groups.first, let n = groups[g] { out[n].ids.insert(i.id); out[n].frame = out[n].frame.union(i.bounds); continue }
            if let g = i.groups.first { groups[g] = out.count }
            out.append(Unit(ids: [i.id], frame: i.bounds))
        }
        return out
    }
}
