import AppKit
import SlidesCore
import UniformTypeIdentifiers

/// The slide: draws it and lets the mouse and the keyboard change it.
final class CanvasView: NSView, NSMenuItemValidation {
    /// −1, 0 or 1 across and down: which edges a handle moves.
    struct Handle: Equatable { let x, y: Int }
    static let handles = [Handle(x: -1, y: -1), Handle(x: 0, y: -1), Handle(x: 1, y: -1), Handle(x: 1, y: 0), Handle(x: 1, y: 1), Handle(x: 0, y: 1), Handle(x: -1, y: 1), Handle(x: -1, y: 0)]

    private enum Drag {
        case none
        case pan(NSPoint)
        case marquee(CGPoint, Set<ID>)
        /// Pressed on something, not moved yet. `writes`: it was picked already, so letting go begins writing.
        case pressed(CGPoint, ID, writes: Bool)
        case move(CGPoint, Set<ID>, Slide, Snapping, CGRect)
        case resize(Set<ID>, Handle, Slide, CGRect, Snapping)
        case turn(ID)
        case end(ID, isStart: Bool, other: CGPoint, Snapping)
        case column(ID, Int, [Double], CGFloat)
    }

    unowned let model: DeckModel
    let painter = Painter()
    /// The place of the slide in the upper left corner.
    private(set) var origin = CGPoint.zero
    private(set) var zoom: CGFloat = 1 { didSet { if model.zoom != zoom { model.zoom = zoom } } }
    /// Follows the size of the window until the user zooms.
    private var isFitting = true
    private var shown: ID?

    private var drag = Drag.none { didSet { if case .none = drag { guides = []; marquee = nil } } }
    private var guides: [Snapping.Guide] = []
    private var marquee: CGRect?
    private var isSpaceDown = false
    private(set) var writer: Writer?

    static let zooms: ClosedRange<CGFloat> = 0.1...8

    init(_ model: DeckModel) {
        self.model = model
        super.init(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        clipsToBounds = true
        registerForDraggedTypes([.fileURL, .png, .tiff])
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Slide")
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private var editor: Editor { model.editor }
    /// Something is held with the mouse.
    var isBusy: Bool { editor.isOpen }

    // MARK: Following the model

    func refresh() {
        if editor.slide.id != shown { return slideChanged() }
        if let w = writer, !w.sync() { dropText() }
        needsDisplay = true
    }
    func slideChanged() {
        // Neither a drag nor a text goes on from one slide to another
        drag = .none
        dropText()
        shown = editor.slide.id
        fitIfWanted()
        needsDisplay = true
    }

    // MARK: Looking around

    func toSlide(_ p: NSPoint) -> CGPoint { CGPoint(x: p.x / zoom + origin.x, y: p.y / zoom + origin.y) }
    func toView(_ p: CGPoint) -> NSPoint { NSPoint(x: (p.x - origin.x) * zoom, y: (p.y - origin.y) * zoom) }
    func toView(_ r: CGRect) -> NSRect { NSRect(origin: toView(r.origin), size: CGSize(width: r.width * zoom, height: r.height * zoom)) }

    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        if isFitting { fitIfWanted() } else { settle() }
        needsDisplay = true
    }
    private func fitIfWanted() { if isFitting, bounds.width > 60, bounds.height > 60 { fit() } }
    func fit() {
        isFitting = true
        let d = editor.deck.size
        zoom = min(max(min((bounds.width - 44) / d.width, (bounds.height - 44) / d.height), Self.zooms.lowerBound), Self.zooms.upperBound)
        settle()
    }
    func zoom(to z: CGFloat, at p: NSPoint? = nil) {
        let p = p ?? NSPoint(x: bounds.midX, y: bounds.midY), before = toSlide(p)
        isFitting = false
        zoom = min(max(z, Self.zooms.lowerBound), Self.zooms.upperBound)
        origin = CGPoint(x: before.x - p.x / zoom, y: before.y - p.y / zoom)
        settle()
    }
    /// A slide smaller than the view stands in the middle, a larger one never leaves it.
    private func settle() {
        let d = editor.deck.size, edge = 22 / zoom
        func one(_ at: CGFloat, _ long: CGFloat, _ room: CGFloat) -> CGFloat { room >= long + 2 * edge ? (long - room) / 2 : min(max(at, -edge), long + edge - room) }
        origin = CGPoint(x: one(origin.x, d.width, bounds.width / zoom), y: one(origin.y, d.height, bounds.height / zoom))
        writer?.place()
        needsDisplay = true
    }
    private func pan(_ dx: CGFloat, _ dy: CGFloat) { origin.x -= dx / zoom; origin.y -= dy / zoom; settle() }

    override func scrollWheel(with e: NSEvent) {
        if e.modifierFlags.contains(.command) {
            zoom(to: zoom * exp(e.scrollingDeltaY * (e.hasPreciseScrollingDeltas ? 0.01 : 0.1)), at: convert(e.locationInWindow, from: nil))
        } else {
            let k: CGFloat = e.hasPreciseScrollingDeltas ? 1 : 12
            pan(e.scrollingDeltaX * k, e.scrollingDeltaY * k)
        }
    }
    override func magnify(with e: NSEvent) { zoom(to: zoom * (1 + e.magnification), at: convert(e.locationInWindow, from: nil)) }
    override func smartMagnify(with e: NSEvent) { if isFitting { zoom(to: zoom * 2, at: convert(e.locationInWindow, from: nil)) } else { fit() } }

    // MARK: Drawing

    private let accent = NSColor(srgbRed: 0.95, green: 0.45, blue: 0.1, alpha: 1)

    override func draw(_ dirty: NSRect) {
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        let d = editor.deck, page = toView(d.bounds)
        c.saveGState()
        c.setShadow(offset: CGSize(width: 0, height: -5), blur: 18, color: CGColor(gray: 0, alpha: 0.45))
        c.setFillColor(d.theme.cg(Colour(.paper))); c.fill(page)
        c.restoreGState()
        c.saveGState()
        c.translateBy(x: page.minX, y: page.minY)
        c.scaleBy(x: zoom, y: zoom)
        var o = Painter.Options(prompts: true, scale: zoom * (window?.backingScaleFactor ?? 2))
        if let w = writer { o.writing = (w.item, w.cell.map { ($0.row, $0.column) }) }
        painter.draw(editor.slide, d, number: editor.index + 1, in: c, o)
        c.restoreGState()
        drawPicked(c)
    }

    private func outline(_ r: CGRect, _ turn: Double) -> [CGPoint] { [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)].map { toView($0.turned(turn, round: r.middle)) } }

    private func drawPicked(_ c: CGContext) {
        c.setStrokeColor(accent.cgColor)
        c.setLineWidth(1.5)
        func dot(_ q: CGPoint, round: Bool = false, full: Bool = false) {
            let r = CGRect(x: q.x - 4.5, y: q.y - 4.5, width: 9, height: 9)
            c.setFillColor(full ? accent.cgColor : .white)
            if round { c.fillEllipse(in: r); c.strokeEllipse(in: r) } else { c.fill(r); c.stroke(r) }
        }
        for i in editor.picked {
            if i.kind == .line { if editor.selection.count > 1 { c.addLines(between: [toView(i.ends.0), toView(i.ends.1)]); c.strokePath() }; continue }
            if writer?.item == i.id { c.saveGState(); c.setLineDash(phase: 0, lengths: [4, 3]) }
            c.addLines(between: outline(i.frame, i.turn)); c.closePath(); c.strokePath()
            if writer?.item == i.id { c.restoreGState() }
        }
        if let l = singleLine { dot(toView(l.ends.0), round: true); dot(toView(l.ends.1), round: true) } else if let f = box {
            if editor.selection.count > 1 { c.saveGState(); c.setLineDash(phase: 0, lengths: [3, 3]); c.setLineWidth(1); c.stroke(toView(f.rect)); c.restoreGState() }
            for h in Self.handles where writer == nil && fits(h, f.rect) { dot(toView(spot(h, f.rect, f.turn))) }
            if let p = turner { let top = toView(spot(Handle(x: 0, y: -1), f.rect, f.turn)); c.move(to: top); c.addLine(to: p); c.strokePath(); dot(p, round: true, full: true) }
        }
        c.setLineWidth(1)
        for g in guides { c.move(to: toView(g.from)); c.addLine(to: toView(g.to)) }
        c.strokePath()
        if let m = marquee { c.setFillColor(accent.withAlphaComponent(0.12).cgColor); c.fill(toView(m)); c.stroke(toView(m)) }
    }

    // MARK: What is under the mouse

    private var single: Item? { editor.selection.count == 1 ? editor.picked.first : nil }
    private var singleLine: Item? { single.flatMap { $0.kind == .line ? $0 : nil } }
    /// The rectangle with the handles.
    private var box: (rect: CGRect, turn: Double)? {
        let all = editor.picked
        guard !all.isEmpty, singleLine == nil else { return nil }
        return all.count == 1 ? (all[0].frame, all[0].turn) : (CGRect.around(all.map(\.bounds)), 0)
    }
    private func spot(_ h: Handle, _ r: CGRect, _ turn: Double) -> CGPoint { CGPoint(x: r.midX + r.width / 2 * Double(h.x), y: r.midY + r.height / 2 * Double(h.y)).turned(turn, round: r.middle) }
    /// Small things have only the corners.
    private func fits(_ h: Handle, _ r: CGRect) -> Bool { h.x != 0 && h.y != 0 || (h.x == 0 ? r.width : r.height) * zoom > 34 }
    /// The round handle above, for turning. In the view.
    private var turner: NSPoint? {
        guard writer == nil, let i = single, ![.line, .table, .chart].contains(i.kind) else { return nil }
        let r = i.frame
        return toView(CGPoint(x: r.midX, y: r.minY - 24 / zoom).turned(i.turn, round: r.middle))
    }
    private func handle(at v: NSPoint) -> Handle? { box.flatMap { b in Self.handles.first { fits($0, b.rect) && toView(spot($0, b.rect, b.turn)).distance(to: v) <= 8 } } }
    /// The line between two columns of the picked table.
    private func column(at p: CGPoint) -> (Item, Int)? {
        guard let i = single, i.table != nil else { return nil }
        let a = painter.table(i, model.deck, editor.index + 1)
        guard a.frame.contains(p), let n = a.columns.indices.dropFirst().dropLast().first(where: { abs(a.columns[$0] - p.x) * zoom <= 4 }) else { return nil }
        return (i, n - 1)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect, .cursorUpdate], owner: self))
    }
    override func mouseMoved(with e: NSEvent) { cursor(at: convert(e.locationInWindow, from: nil)).set() }
    override func cursorUpdate(with e: NSEvent) { cursor(at: convert(e.locationInWindow, from: nil)).set() }
    private func cursor(at v: NSPoint) -> NSCursor {
        if isSpaceDown { return .openHand }
        if let w = writer, w.view.frame.contains(v) { return .iBeam }
        if turner?.distance(to: v) ?? 99 <= 8 { return .openHand }
        if let h = handle(at: v) { return h.y == 0 ? .resizeLeftRight : h.x == 0 ? .resizeUpDown : .crosshair }
        if column(at: toSlide(v)) != nil { return .resizeLeftRight }
        if let i = editor.slide.thing(at: toSlide(v), within: 4 / zoom), i.isEmptyPlace, editor.deck.place(i, editor.slide)?.kind != .picture { return .iBeam }
        return .arrow
    }

    // MARK: Mouse

    override func mouseDown(with e: NSEvent) {
        press(convert(e.locationInWindow, from: nil), clicks: e.clickCount, adding: e.modifierFlags.contains(.shift), copying: e.modifierFlags.contains(.option), alone: e.modifierFlags.contains(.command))
    }
    /// The same as a mouse press; the self-test calls it.
    func press(_ v: NSPoint, clicks: Int = 1, adding: Bool = false, copying: Bool = false, alone: Bool = false) {
        endText()
        window?.makeFirstResponder(self)
        model.isListFirst = false
        let p = toSlide(v)
        if isSpaceDown { drag = .pan(v); NSCursor.closedHand.set(); return }
        if clicks == 1, !adding {
            if let l = singleLine {
                let (a, b) = l.ends
                for (isStart, q, other) in [(true, a, b), (false, b, a)] where toView(q).distance(to: v) <= 9 {
                    model.edit { $0.begin("Move Line End") }
                    drag = .end(l.id, isStart: isStart, other: other, Snapping(editor.slide, model.deck.size, without: [l.id]))
                    return
                }
            }
            if let t = turner, t.distance(to: v) <= 9 { model.edit { $0.begin("Turn") }; drag = .turn(single!.id); return }
            if let h = handle(at: v), let b = box {
                model.edit { $0.begin("Resize") }
                drag = .resize(editor.selection, h, editor.slide, b.rect, Snapping(editor.slide, model.deck.size, without: editor.selection))
                return
            }
            if let (i, n) = column(at: p) { model.edit { $0.begin("Column Width") }; drag = .column(i.id, n, i.table!.columns, p.x); return }
        }
        guard let i = editor.slide.thing(at: p, within: 4 / zoom) else {
            if !adding { model.edit { $0.selection = [] } }
            drag = .marquee(p, editor.selection)
            return
        }
        if clicks == 2, !adding { open(i, at: p); return }
        if adding { model.edit { $0.pick(i.id, adding: true) }; return }
        let was = editor.selection == [i.id]
        if alone { model.edit { $0.pick(i.id, alone: true) } } else if !editor.selection.contains(i.id) { model.edit { $0.pick(i.id) } }
        if copying { model.edit { $0.duplicate() } }
        // An empty place is there to be written in; a picked text or table takes a second click
        let isEmpty = i.isEmptyPlace && model.deck.place(i, editor.slide)?.kind != .picture
        drag = .pressed(p, i.id, writes: !copying && (isEmpty || was && (i.kind == .text || i.kind == .table)))
    }
    /// Two clicks: writing, the numbers of a chart, or another picture.
    private func open(_ i: Item, at p: CGPoint) {
        model.edit { $0.pick(i.id, alone: true) }
        if i.isEmptyPlace, model.deck.place(i, editor.slide)?.kind == .picture { Command.picture.run(model); return }
        if i.kind == .chart { model.sheet = .chart(i.id) } else { startText(i.id, at: p) }
    }

    override func mouseDragged(with e: NSEvent) { pull(convert(e.locationInWindow, from: nil), straight: e.modifierFlags.contains(.shift), free: e.modifierFlags.contains(.command), centred: e.modifierFlags.contains(.option)) }
    func pull(_ v: NSPoint, straight: Bool = false, free: Bool = false, centred: Bool = false) {
        let p = toSlide(v), snaps = model.desk.kept.snaps && !free, reach = 6 / zoom
        switch drag {
        case .none: return
        case .pan(let last): pan(v.x - last.x, v.y - last.y); drag = .pan(v)
        case .marquee(let from, let before):
            let r = CGRect(x: min(from.x, p.x), y: min(from.y, p.y), width: abs(p.x - from.x), height: abs(p.y - from.y))
            marquee = r
            let inside = editor.inside(r).union(before)
            if inside != editor.selection { model.edit { $0.selection = inside } }
            needsDisplay = true
        case .pressed(let from, _, _):
            guard from.distance(to: p) * zoom > 3 else { return }
            let ids = editor.selection
            drag = .move(from, ids, editor.slide, Snapping(editor.slide, model.deck.size, without: ids), CGRect.around(editor.picked.map(\.bounds)))
            model.edit { $0.begin("Move") }
            pull(v, straight: straight, free: free)
        case .move(let from, let ids, let start, let snapping, let frame):
            var d = CGVector(dx: p.x - from.x, dy: p.y - from.y)
            if straight { if abs(d.dx) > abs(d.dy) { d.dy = 0 } else { d.dx = 0 } }
            guides = []
            if snaps {
                let (more, g) = snapping.snap(frame.offsetBy(dx: d.dx, dy: d.dy), reach: reach)
                if !straight || d.dx != 0 { d.dx += more.dx }
                if !straight || d.dy != 0 { d.dy += more.dy }
                guides = g
            }
            model.edit { $0.move(ids, from: start, by: CGVector(dx: Self.round(d.dx), dy: Self.round(d.dy))) }
        case .resize(let ids, let h, let start, let old, let snapping): resize(ids, h, start, old, snapping, p, straight: straight, centred: centred, snaps: snaps, reach)
        case .turn(let id):
            guard let m = editor.item(id)?.frame.middle else { return }
            var a = atan2(p.x - m.x, m.y - p.y) * 180 / .pi
            // Into the upright and the quarters by itself, with ⇧ in steps of 15
            let near = (a / 45).rounded() * 45
            if straight { a = (a / 15).rounded() * 15 } else if snaps, abs(a - near) < 3 { a = near } else { a = a.rounded() }
            model.edit { $0.turn(id, to: a) }
        case .end(let id, let isStart, let other, let snapping):
            var q = p
            guides = []
            if straight {
                // Level, upright or in the exact middle between
                let long = other.distance(to: q), a = (atan2(q.y - other.y, q.x - other.x) / (.pi / 4)).rounded() * .pi / 4
                q = CGPoint(x: other.x + cos(a) * long, y: other.y + sin(a) * long)
            } else if snaps {
                let (more, g) = snapping.snap(CGRect(origin: q, size: .zero), reach: reach, across: [q.x], down: [q.y])
                q = CGPoint(x: q.x + more.dx, y: q.y + more.dy); guides = g
                // Nearly level or upright
                if abs(q.y - other.y) < reach { q.y = other.y }
                if abs(q.x - other.x) < reach { q.x = other.x }
            }
            q = CGPoint(x: Self.round(q.x), y: Self.round(q.y))
            model.edit { isStart ? $0.setEnds(id, q, other) : $0.setEnds(id, other, q) }
        case .column(let id, let n, let was, let from):
            // What one gets the other loses; the table keeps its width
            let by = min(max(p.x - from, 16 - was[n]), was[n + 1] - 16)
            guard was[n] + was[n + 1] >= 32 else { return }
            model.edit { $0.setTable(id, "Column Width") { t in t.columns = was; t.columns[n] += by; t.columns[n + 1] -= by } }
        }
    }
    private static func round(_ x: CGFloat) -> CGFloat { (x * 100).rounded() / 100 }

    private func resize(_ ids: Set<ID>, _ h: Handle, _ start: Slide, _ old: CGRect, _ snapping: Snapping, _ p: CGPoint, straight: Bool, centred: Bool, snaps: Bool, _ reach: CGFloat) {
        let one = ids.count == 1 ? start.items.first { ids.contains($0.id) } : nil, turn = one?.turn ?? 0
        // Measured along the thing's own edges
        var q = turn == 0 ? p : p.turned(-turn, round: old.middle)
        guides = []
        if snaps, turn == 0 {
            let (more, g) = snapping.snap(CGRect(origin: q, size: .zero), reach: reach, across: h.x == 0 ? [] : [q.x], down: h.y == 0 ? [] : [q.y])
            q = CGPoint(x: q.x + more.dx, y: q.y + more.dy); guides = g
        }
        let least = Editor.smallest
        var w = old.width, height = old.height
        if h.x != 0 { w = max(least, (centred ? 2 : 1) * (centred ? abs(q.x - old.midX) : h.x > 0 ? q.x - old.minX : old.maxX - q.x)) }
        if h.y != 0 { height = max(least, (centred ? 2 : 1) * (centred ? abs(q.y - old.midY) : h.y > 0 ? q.y - old.minY : old.maxY - q.y)) }
        // Pictures keep their shape at the corners, everything else with ⇧
        if h.x != 0, h.y != 0, (one?.kind == .picture) != straight, old.width > 0, old.height > 0 { let k = max(w / old.width, height / old.height); w = old.width * k; height = old.height * k; guides = [] }
        w = Self.round(w); height = Self.round(height)
        var new = CGRect(x: centred ? old.midX - w / 2 : h.x < 0 ? old.maxX - w : old.minX, y: centred ? old.midY - height / 2 : h.y < 0 ? old.maxY - height : old.minY, width: w, height: height)
        if let one {
            if turn != 0, !centred {
                // The opposite corner stays where it is on the slide
                let fixed = Handle(x: -h.x, y: -h.y), a = spot(fixed, old, turn), b = spot(fixed, new, turn)
                new.origin.x += a.x - b.x; new.origin.y += a.y - b.y
            }
            // From how it was, so that rows and columns do not creep
            model.edit { e in e.resize(ids, from: start, old, to: old); e.setFrame(one.id, new) }
        } else { model.edit { $0.resize(ids, from: start, old, to: new) } }
    }

    override func mouseUp(with e: NSEvent) { release() }
    func release() {
        let was = drag
        drag = .none
        switch was {
        case .move, .resize, .turn, .end, .column: model.edit { $0.end() }
        case .pressed(let p, let id, writes: true): startText(id, at: p)
        case .pan: NSCursor.arrow.set()
        default: break
        }
        needsDisplay = true
    }

    override func menu(for e: NSEvent) -> NSMenu? {
        endText()
        window?.makeFirstResponder(self)
        model.isListFirst = false
        if let i = editor.slide.thing(at: toSlide(convert(e.locationInWindow, from: nil)), within: 4 / zoom) { if !editor.selection.contains(i.id) { model.edit { $0.pick(i.id) } } } else { model.edit { $0.selection = [] } }
        return Command.context(for: model)
    }

    // MARK: Pictures from outside

    /// Of a file only the contents are taken; the name is not kept.
    private func pictures(_ b: NSPasteboard) -> [Data] {
        let files = (b.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        if !files.isEmpty { return files.prefix(20).compactMap(Self.contents) }
        return (b.data(forType: .png) ?? b.data(forType: .tiff)).map { [$0] } ?? []
    }
    static func contents(_ f: URL) -> Data? {
        guard UTType(filenameExtension: f.pathExtension)?.conforms(to: .image) == true, let s = try? f.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]), s.isRegularFile == true, s.fileSize ?? 0 <= Pictures.mostBytes else { return nil }
        return try? Data(contentsOf: f)
    }
    override func draggingEntered(_ i: any NSDraggingInfo) -> NSDragOperation { .copy }
    override func performDragOperation(_ i: any NSDraggingInfo) -> Bool {
        let all = pictures(i.draggingPasteboard)
        guard !all.isEmpty else { model.say("This cannot be put on a slide", "Pictures can be dropped here: PNG, JPEG, HEIC, GIF and TIFF, up to 200 MB."); return false }
        finish()
        let p = toSlide(convert(i.draggingLocation, from: nil))
        for d in all { add(picture: d, at: p) }
        return true
    }
    func add(picture d: Data, at p: CGPoint? = nil) { model.attempt("The picture cannot be added") { try $0.addPicture(d, at: p) }; window?.makeFirstResponder(self) }

    // MARK: Keyboard

    override func keyDown(with e: NSEvent) {
        let flags = e.modifierFlags.intersection([.command, .control, .option, .shift]), step: CGFloat = flags.contains(.shift) ? 10 : 1
        // While something is held only Esc does anything
        if isBusy, e.keyCode != 53 { return }
        switch e.keyCode {
        case 123: arrow(-step, 0)
        case 124: arrow(step, 0)
        case 125: arrow(0, step)
        case 126: arrow(0, -step)
        case 115: if model.isListFirst { model.edit { $0.goTo(0) }; model.isListFirst = true }
        case 119: if model.isListFirst { model.edit { $0.goTo($0.deck.slides.count - 1) }; model.isListFirst = true }
        case 116: go(-1)
        case 121: go(1)
        case 51, 117: delete(nil)
        case 36, 76: if model.isOverview { model.isOverview = false } else if let i = single { startText(i.id) }
        case 53: escape()
        case 48: if !model.isOverview { model.isListFirst = false; model.edit { $0.pickNext(flags.contains(.shift) ? -1 : 1) } }
        case 49 where single == nil: isSpaceDown = true; NSCursor.openHand.set()
        default:
            guard !model.isListFirst, flags.isDisjoint(with: [.command, .control]), let t = e.characters, let u = t.unicodeScalars.first, u.value >= 0x20, u.value < 0xF700 || u.value > 0xF8FF, u.value != 0x7F, let i = single, i.takesText else { return super.keyDown(with: e) }
            // Writing starts at once, and replaces nothing: it goes after what is there
            startText(i.id)
            writer?.view.interpretKeyEvents([e])
        }
    }
    override func keyUp(with e: NSEvent) { if e.keyCode == 49 { isSpaceDown = false; NSCursor.arrow.set() } }
    override func resignFirstResponder() -> Bool { isSpaceDown = false; return super.resignFirstResponder() }
    private func arrow(_ x: CGFloat, _ y: CGFloat) {
        if editor.selection.isEmpty || meansSlides { go(x + y > 0 ? 1 : -1) } else { model.edit { $0.nudge(CGVector(dx: x, dy: y)) } }
    }
    private func go(_ by: Int) { let first = model.isListFirst; model.edit { $0.goTo($0.index + by) }; model.isListFirst = first }
    private func escape() {
        if isBusy { drag = .none; model.edit { $0.cancel() } } else if model.isOverview { model.isOverview = false } else { drag = .none; model.edit { $0.selection = [] } }
        needsDisplay = true
    }

    // MARK: Edit menu

    static let things = NSPasteboard.PasteboardType("org.novrin.slides.things"), slides = NSPasteboard.PasteboardType("org.novrin.slides.slides")
    private var meansSlides: Bool { model.isListFirst || model.isOverview }

    @objc func copy(_ sender: Any?) {
        let b = model.desk.board
        if meansSlides {
            guard let data = try? FileFormat.encode(editor.copiedSlides) else { return }
            b.clearContents()
            b.setData(data, forType: Self.slides)
            // For other programs: a picture, and the words
            if let png = try? Export.png(model.deck, editor.index) { b.setData(png, forType: .png) }
            return
        }
        guard let part = editor.copied, let data = try? FileFormat.encode(part) else { return }
        b.clearContents()
        b.setData(data, forType: Self.things)
        let words = part.slides[0].items.map(\.text.plain).filter { !$0.isEmpty }.joined(separator: "\n")
        if !words.isEmpty { b.setString(words, forType: .string) }
        if part.slides[0].items.count == 1, let p = part.slides[0].items[0].picture, let d = part.pictures[p.id], Pictures.ending(d) == "png" { b.setData(d, forType: .png) }
    }
    @objc func cut(_ sender: Any?) { guard meansSlides || editor.copied != nil else { return }; copy(sender); delete(sender) }
    @objc func paste(_ sender: Any?) {
        finish()
        let b = model.desk.board
        func deck(_ t: NSPasteboard.PasteboardType) -> Deck? { b.data(forType: t).flatMap { try? Opened.read($0).deck } }
        var isFine = true
        if let d = deck(Self.slides) { model.edit { isFine = $0.pasteSlides(d) } } else if let d = deck(Self.things) { model.edit { isFine = $0.paste(d) } } else if case let all = pictures(b), !all.isEmpty { all.forEach { add(picture: $0) } } else if let t = b.string(forType: .string), !t.isEmpty {
            guard t.utf16.count <= Limits.text else { model.say("The text is too long", "One text can hold 20,000 characters."); return }
            model.edit { e in e.begin("Paste"); let id = e.addText(at: CGRect(x: e.deck.width * 0.2, y: e.deck.height * 0.3, width: e.deck.width * 0.6, height: 40)); e.setText(id, RichText(t.replacingOccurrences(of: "\r\n", with: "\n"))); e.end() }
        }
        if !isFine { model.say("There is no more room", "A presentation can have \(Limits.slides) slides, and a slide \(Limits.items) things.") }
    }
    @objc func delete(_ sender: Any?) { finish(); model.edit { meansSlides ? $0.deleteSlides() : $0.delete() } }
    override func selectAll(_ sender: Any?) { model.edit { meansSlides ? $0.pickAllSlides() : $0.pickAll() } }
    func validateMenuItem(_ i: NSMenuItem) -> Bool {
        guard !model.isStarting, model.sheet == nil else { return false }
        return switch i.action {
        case #selector(copy(_:)), #selector(cut(_:)): meansSlides || editor.picked.contains { !$0.isEmptyPlace }
        case #selector(paste(_:)): model.desk.board.availableType(from: [Self.slides, Self.things, .png, .tiff, .string, .fileURL]) != nil
        default: true
        }
    }

    // MARK: Writing

    /// `at` puts the caret where the mouse is, or picks the cell of a table.
    func startText(_ id: ID, cell: Cell? = nil, at p: CGPoint? = nil) {
        endText()
        guard let i = editor.item(id), model.sheet == nil else { return }
        var cell = cell
        if i.table != nil, cell == nil { let q = p.flatMap { painter.table(i, model.deck, editor.index + 1).cell(at: $0) } ?? (0, 0); cell = Cell(row: q.0, column: q.1) }
        if i.isEmptyPlace, model.deck.place(i, editor.slide)?.kind == .picture, p != nil { return }
        model.isListFirst = false
        model.edit { $0.selection = [id]; $0.pause() }
        guard let w = Writer(self, id, cell) else { return }
        writer = w
        addSubview(w.view)
        w.place()
        window?.makeFirstResponder(w.view)
        let end = w.view.textStorage!.length
        if let p, i.turn == 0, end > 0 { w.view.setSelectedRange(NSRange(location: min(end, w.view.characterIndexForInsertion(at: w.view.convert(toView(p), from: self))), length: 0)) } else { w.view.setSelectedRange(NSRange(location: end, length: 0)) }
        if end == 0, cell == nil { w.view.typingAttributes = TextArt.attributes(model.editor.startStyle(i), i.text.paragraphs[0].style, model.deck.levels(i, editor.slide), model.deck.theme) }
        w.place()
        w.tell()
        needsDisplay = true
    }
    /// The next cell; after the last one a new row.
    func nextCell(_ c: Cell, back: Bool) {
        guard let w = writer, let i = editor.item(w.item), let t = i.table else { return }
        var n = c.row * t.columns.count + c.column + (back ? -1 : 1)
        if n < 0 { n = 0 }
        if n >= t.rows.count * t.columns.count {
            guard t.rows.count < Limits.rows else { return }
            let id = i.id
            endText()
            model.edit { $0.setTable(id, "Add Row") { $0.insertRow(at: $0.rows.count) } }
        }
        startText(i.id, cell: Cell(row: n / t.columns.count, column: n % t.columns.count))
    }
    /// Before anything else is done with the presentation: ends writing and dragging.
    func finish() {
        endText()
        model.notes?.finish()
        if isBusy { release() } else { drag = .none }
    }
    private func dropText() {
        guard let w = writer else { return }
        writer = nil
        model.caret = nil
        w.view.writer = nil
        if window?.firstResponder === w.view { window?.makeFirstResponder(self) }
        w.view.removeFromSuperview()
        needsDisplay = true
    }
    /// What was typed is in the presentation already.
    func endText() {
        guard let w = writer else { return }
        if w.view.hasMarkedText() { w.view.unmarkText(); w.typed() }
        dropText()
        // A text box without text would be something nobody can see
        if let i = editor.item(w.item), i.kind == .text, i.place == nil, i.text.isEmpty, i.fill == nil, i.stroke == nil { model.edit { let s = $0.selection; $0.selection = [i.id]; $0.delete(); $0.selection = s.subtracting([i.id]) } } else { model.edit { $0.pause() } }
    }

    // MARK: VoiceOver

    override func accessibilityChildren() -> [Any]? {
        let all = editor.slide.items.prefix(500).map { i -> Spoken in
            let words = i.isEmptyPlace ? model.deck.place(i, editor.slide)?.prompt ?? "" : i.about.isEmpty ? i.text.plain : i.about
            return Spoken(self, i.id, words.isEmpty ? i.name : "\(i.name): \(words)", i.bounds)
        }
        return all + (writer.map { [$0.view] } ?? [])
    }
    private final class Spoken: NSAccessibilityElement {
        weak var canvas: CanvasView?
        let id: ID
        @MainActor init(_ c: CanvasView, _ id: ID, _ label: String, _ r: CGRect) {
            canvas = c
            self.id = id
            super.init()
            setAccessibilityRole(.button)
            setAccessibilityLabel(label)
            setAccessibilityParent(c)
            setAccessibilitySelected(c.model.editor.selection.contains(id))
            var v = c.toView(r)
            v.origin.y = c.bounds.height - v.maxY
            setAccessibilityFrameInParentSpace(v)
        }
        override func accessibilityPerformPress() -> Bool {
            let canvas = canvas, id = id
            MainActor.assumeIsolated { canvas?.model.edit { $0.pick(id) } }
            return true
        }
    }
}
