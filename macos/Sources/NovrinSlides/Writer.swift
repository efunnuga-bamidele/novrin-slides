import AppKit
import SlidesCore

/// Writing in a text box, shape or table cell. Every key goes into the presentation at once, so nothing typed can be lost.
/// The presentation is the truth; the field only follows it.
@MainActor final class Writer {
    let item: ID, cell: Cell?
    let view: SlideText
    private unowned let canvas: CanvasView
    private var model: DeckModel { canvas.model }
    /// The look of the last paragraph while it is empty: there is no sign in the field that could carry it.
    private var last: ParagraphStyle?
    private var isSyncing = false
    private var key: String { "typing \(item) \(cell?.row ?? -1) \(cell?.column ?? -1)" }

    init?(_ canvas: CanvasView, _ id: ID, _ cell: Cell?) {
        guard let i = canvas.model.editor.item(id), cell != nil ? i.table != nil : i.takesText else { return nil }
        self.canvas = canvas
        item = id
        self.cell = cell
        view = SlideText.make()
        view.writer = self
        view.setAccessibilityLabel(cell.map { "Row \($0.row + 1), column \($0.column + 1)" } ?? "Text of \(i.name.lowercased())")
        let (t, _, _) = canvas.model.text(of: i, cell)
        last = t.paragraphs.last!.style
        sync()
        view.typingAttributes = attributes(t.styles(t.length..<t.length)[0], last!)
        if t.isEmpty { view.typingAttributes = attributes(cell == nil ? canvas.model.editor.startStyle(i) : RunStyle(), last!) }
    }

    private var now: (Item, RichText, [LevelStyle], (Colour, Bool)?)? {
        model.editor.item(item).map { i in
            var (t, l, f) = model.text(of: i, cell)
            // The number as the field shows it, so that every letter has the same place in both
            for p in t.paragraphs.indices { for r in t.paragraphs[p].runs.indices where t.paragraphs[p].runs[r].field == .number { t.paragraphs[p].runs[r].text = String(model.editor.index + 1) } }
            return (i, t, l, f)
        }
    }
    private func attributes(_ s: RunStyle, _ p: ParagraphStyle) -> TextArt.Attributes { TextArt.attributes(s, p, now?.2 ?? model.deck.theme.free, model.deck.theme, fixed: now?.3) }
    private var length: Int { view.textStorage!.length }
    var range: Range<Int> { let r = view.selectedRange(); return r.location..<r.location + r.length }
    private var caretStyle: RunStyle { TextArt.run(view.typingAttributes) }

    // MARK: From the field to the presentation

    func typed() {
        guard !isSyncing else { return }
        // While letters are being put together (accents, Chinese) they are not text yet
        guard !view.hasMarkedText() else { place(); return }
        if range.lowerBound == length { last = TextArt.paragraph(view.typingAttributes) ?? last }
        take()
    }
    private func take() {
        let t = TextArt.text(view.textStorage!, last: last)
        if let old = now?.1, old != t { model.edit { $0.setText(item, cell: cell.map { ($0.row, $0.column) }, t, key: key) } } else { sync() }
        tell()
    }
    /// Tells the buttons where the caret is.
    func tell() {
        guard !isSyncing else { return }
        let c = Caret(item: item, cell: cell, range: range, style: caretStyle)
        if model.caret != c { model.caret = c }
    }

    // MARK: From the presentation to the field

    /// False when what was written in is gone.
    @discardableResult func sync() -> Bool {
        guard let (i, t, levels, fixed) = now, cell == nil || i.table.map({ $0.cells.indices.contains(cell!.row) && $0.cells[cell!.row].indices.contains(cell!.column) }) == true else { return false }
        guard !view.hasMarkedText() else { place(); return true }
        isSyncing = true
        defer { isSyncing = false }
        let store = view.textStorage!, scale = layout(i, t, levels, fixed).scale
        let new = TextArt.attributed(t, levels, model.deck.theme, scale: scale, number: model.editor.index + 1, fixed: fixed)
        if store.string == new.string {
            if !store.isEqual(to: new) {
                store.beginEditing()
                new.enumerateAttributes(in: NSRange(location: 0, length: new.length)) { a, r, _ in store.setAttributes(a, range: r) }
                store.endEditing()
            }
        } else {
            let at = min(view.selectedRange().location, new.length)
            store.setAttributedString(new)
            view.setSelectedRange(NSRange(location: at, length: 0))
        }
        last = t.paragraphs.last!.style
        place()
        return true
    }
    private func room(_ i: Item) -> CGRect {
        if let c = cell { return canvas.painter.table(i, model.deck, model.editor.index + 1).cell(c.row, c.column).insetBy(dx: TableArt.margin.width, dy: TableArt.margin.height) }
        return Painter.room(i)
    }
    /// An empty text is as high as one line of what would be written.
    private func layout(_ i: Item, _ t: RichText, _ levels: [LevelStyle], _ fixed: (Colour, Bool)?) -> TextLayout {
        var t = t
        if t.isEmpty { t = RichText([Paragraph([Run("x", caretStyle)], t.paragraphs[0].style)]) }
        let r = room(i)
        return TextLayout(t, levels, model.deck.theme, width: r.width, height: cell == nil && i.box.fit == .shrink ? r.height : nil, wraps: cell != nil || i.box.wraps, number: model.editor.index + 1, fixed: fixed)
    }
    static let edge = CGSize(width: 4, height: 2)
    /// Puts the field exactly where the text is drawn otherwise. A turned text stands upright while it is written.
    func place() {
        guard let (i, t, levels, fixed) = now else { return }
        let r = room(i), l = layout(i, t, levels, fixed), y = cell == nil ? Painter.top(l.size.height, i.box.anchor, r) : r.minY
        let box = CGRect(x: r.minX + l.shift, y: y, width: l.wide, height: max(l.size.height, 4)).insetBy(dx: -Self.edge.width, dy: -Self.edge.height), v = canvas.toView(box)
        view.textContainer!.size = CGSize(width: l.wide, height: 1e7)
        if view.frame != v || view.bounds.size != box.size { view.frame = v; view.setBoundsSize(box.size) }
        view.insertionPointColor = view.typingAttributes[.foregroundColor] as? NSColor ?? .black
        view.needsDisplay = true
    }

    // MARK: Looks

    func format(_ title: String, key: String?, _ body: (inout RunStyle, LevelStyle) -> Void) {
        guard let (_, old, levels, _) = now else { return }
        var t = old
        let r = range
        if r.isEmpty {
            // For what is written next
            var s = caretStyle
            let p = TextArt.paragraph(view.typingAttributes) ?? last ?? ParagraphStyle()
            body(&s, levels[min(max(p.level, 0), levels.count - 1)])
            view.typingAttributes = attributes(s, p)
            place()
        } else {
            t.format(r, levels, body)
            put(t, title, key)
            keep(r)
        }
        tell()
    }
    func formatParagraphs(_ title: String, _ body: (inout RichText, Range<Int>?, [LevelStyle]) -> Void) {
        guard let (_, old, levels, _) = now else { return }
        var t = old
        let r = range, s = caretStyle
        body(&t, r, levels)
        let p = t.paragraphs[t.touched(r).lowerBound].style
        put(t, title, nil)
        keep(r)
        view.typingAttributes = attributes(s, p)
        place()
        tell()
    }
    private func put(_ t: RichText, _ title: String, _ key: String?) { model.edit { $0.pause(); $0.setText(item, cell: cell.map { ($0.row, $0.column) }, t, title: title, key: key); if key == nil { $0.pause() } } }
    private func keep(_ r: Range<Int>) { if r.upperBound <= length { view.setSelectedRange(NSRange(location: r.lowerBound, length: r.count)) } }

    // MARK: Lists

    private func paragraph() -> (Paragraph, LevelStyle, Int)? {
        guard let (_, t, levels, _) = now else { return nil }
        let n = t.touched(range).lowerBound, p = t.paragraphs[n]
        return (p, levels[min(max(p.style.level, 0), levels.count - 1)], range.lowerBound - t.paragraphs[..<n].reduce(0) { $0 + $1.plain.utf16.count + 1 })
    }
    /// ↩ in an empty line of a list: one level up, and out of the list from the first.
    func endsList() -> Bool {
        guard range.isEmpty, let (p, l, _) = paragraph(), p.plain.isEmpty, (p.style.list ?? l.list) != .none, now?.1.isEmpty == false else { return false }
        formatParagraphs("List") { t, r, levels in if p.style.level > 0 { t.shiftLevel(-1, r, levels: levels) } else { t.setList(.none, r, levels: levels) } }
        return true
    }
    /// ⌫ at the start of a line of a list takes the bullet away.
    func dropsBullet() -> Bool {
        guard range.isEmpty, let (p, l, at) = paragraph(), at == 0, (p.style.list ?? l.list) != .none else { return false }
        formatParagraphs("List") { t, r, levels in t.setList(.none, r, levels: levels) }
        return true
    }
    /// ⇥ in a table goes to the next cell, in a list a level deeper.
    func tab(back: Bool) -> Bool {
        if let c = cell { canvas.nextCell(c, back: back); return true }
        guard let (p, l, _) = paragraph(), (p.style.list ?? l.list) != .none else { return back }
        formatParagraphs("List Level") { t, r, levels in t.shiftLevel(back ? -1 : 1, r, levels: levels) }
        return true
    }
    func end() { canvas.endText(); canvas.window?.makeFirstResponder(canvas) }
    func endedElsewhere() { if canvas.writer === self { canvas.endText() } }
    var board: NSPasteboard { model.desk.board }
    func full() { model.say("The text is too long", "One text can hold 20,000 characters. What you typed or pasted last was not added.") }
}

/// The field for writing. Undo belongs to the presentation, not to the field.
final class SlideText: NSTextView {
    weak var writer: Writer?
    private var store: NSTextStorage?

    static func make() -> SlideText {
        let s = NSTextStorage(), m = MarkerLayoutManager(), c = NSTextContainer(size: CGSize(width: 100, height: 1e7))
        c.lineFragmentPadding = 0
        m.usesFontLeading = true
        m.addTextContainer(c); s.addLayoutManager(m)
        let v = SlideText(frame: .zero, textContainer: c)
        v.store = s
        v.isRichText = true
        v.importsGraphics = false
        v.allowsUndo = false
        v.drawsBackground = false
        v.usesFontPanel = false
        v.usesRuler = false
        v.isVerticallyResizable = false
        v.isHorizontallyResizable = false
        v.textContainerInset = Writer.edge
        // What is written stays as it was written
        v.isAutomaticQuoteSubstitutionEnabled = false
        v.isAutomaticDashSubstitutionEnabled = false
        v.isAutomaticTextReplacementEnabled = false
        v.isAutomaticLinkDetectionEnabled = false
        v.isAutomaticDataDetectionEnabled = false
        v.smartInsertDeleteEnabled = false
        return v
    }

    private func clean() { typingAttributes = TextArt.cleaned(typingAttributes) }
    override func insertText(_ s: Any, replacementRange r: NSRange) { clean(); super.insertText((s as? NSAttributedString)?.string ?? s, replacementRange: r) }
    override func setMarkedText(_ s: Any, selectedRange: NSRange, replacementRange: NSRange) { clean(); super.setMarkedText(s, selectedRange: selectedRange, replacementRange: replacementRange) }
    override func shouldChangeText(in r: NSRange, replacementString s: String?) -> Bool {
        let now = (string as NSString).length, new = now - r.length + ((s ?? "") as NSString).length
        guard s == nil || new <= Limits.text || new < now else { NSSound.beep(); writer?.full(); return false }
        return super.shouldChangeText(in: r, replacementString: s)
    }
    override func didChangeText() { super.didChangeText(); writer?.typed() }
    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) { super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting); if !stillSelecting { writer?.tell() } }

    /// Other programs' looks stay outside.
    override func paste(_ sender: Any?) { pasteAsPlainText(sender) }
    override func pasteAsPlainText(_ sender: Any?) {
        guard let t = writer?.board.string(forType: .string) else { return }
        insertText(t.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").filter { $0 == "\n" || $0 == "\t" || $0 == "\u{2028}" || $0.unicodeScalars.first!.value >= 0x20 }, replacementRange: selectedRange())
    }
    override func copy(_ sender: Any?) {
        guard selectedRange().length > 0, let b = writer?.board else { return }
        b.clearContents()
        b.setString((string as NSString).substring(with: selectedRange()).replacingOccurrences(of: "\u{2028}", with: "\n"), forType: .string)
    }
    override func cut(_ sender: Any?) { guard selectedRange().length > 0 else { return }; copy(sender); insertText("", replacementRange: selectedRange()) }
    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }

    override func insertNewline(_ sender: Any?) { if writer?.endsList() != true { insertText("\n", replacementRange: selectedRange()) } }
    override func insertLineBreak(_ sender: Any?) { insertText("\u{2028}", replacementRange: selectedRange()) }
    override func insertTab(_ sender: Any?) { if writer?.tab(back: false) != true { insertText("\t", replacementRange: selectedRange()) } }
    override func insertBacktab(_ sender: Any?) { _ = writer?.tab(back: true) }
    override func deleteBackward(_ sender: Any?) { if writer?.dropsBullet() != true { super.deleteBackward(sender) } }
    override func cancelOperation(_ sender: Any?) { writer?.end() }
    override func keyDown(with e: NSEvent) {
        if e.keyCode == 36 || e.keyCode == 76, !hasMarkedText() {
            // ⇧↩ breaks the line inside the paragraph
            if e.modifierFlags.contains(.shift) { insertLineBreak(nil); return }
        }
        super.keyDown(with: e)
    }
    override func resignFirstResponder() -> Bool {
        let fine = super.resignFirstResponder()
        // Buttons beside the slide leave the writing as it is; another field ends it
        if fine { DispatchQueue.main.async { [weak self] in guard let self, let w = writer, let r = window?.firstResponder, r !== self, r is NSText || r is CanvasView else { return }; w.endedElsewhere() } }
        return fine
    }
    override func menu(for event: NSEvent) -> NSMenu? {
        let m = NSMenu()
        for (t, a) in [("Cut", #selector(cut(_:))), ("Copy", #selector(copy(_:))), ("Paste", #selector(paste(_:)))] { m.addItem(NSMenuItem(title: t, action: a, keyEquivalent: "")) }
        return m
    }
}
