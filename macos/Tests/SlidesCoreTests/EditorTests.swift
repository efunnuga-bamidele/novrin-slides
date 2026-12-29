import CoreGraphics
import Foundation
import Testing
@testable import SlidesCore

@Suite struct Editing {
    /// Everything the editor can do, one after the other. Undoing all gives the first presentation again, redoing all the last.
    @Test func everythingCanBeUndone() throws {
        let first = Sample.full()
        var e = Editor(first)
        func check(_ what: String) throws { do { try FileFormat.check(e.deck.inOrder()) } catch { Issue.record("\(what): \(error)") } }
        let steps: [(String, (inout Editor) throws -> Void)] = [
            ("text", { let id = $0.addText(); $0.setText(id, RichText("Hello\nthere")) }), ("shape", { $0.addShape(.star) }), ("turn", { $0.turn($0.selection.first!, to: 33) }), ("flip", { $0.flip(across: true) }),
            ("line", { $0.addLine(tip: .arrow) }), ("all", { $0.pickAll() }), ("align", { $0.align(.middle) }), ("distribute", { $0.distribute(across: false) }), ("group", { $0.group() }), ("order", { $0.order(.back) }), ("nudge", { $0.nudge(CGVector(dx: 5, dy: -3)) }),
            ("resize", { let s = $0.slide, ids = $0.selection, old = CGRect.around(s.items.map(\.bounds)); $0.resize(ids, from: s, old, to: CGRect(x: 10, y: 10, width: old.width * 0.5, height: old.height * 0.7)) }), ("ungroup", { $0.ungroup() }),
            ("format", { $0.formatText("Bold") { t, _ in t.format(nil) { $0.bold = true } } }), ("list", { $0.formatText("List") { t, l in t.setList(.number, nil, levels: l) } }), ("duplicate", { $0.duplicate() }), ("delete", { $0.delete() }),
            ("add slide", { $0.addSlide() }), ("table", { $0.addTable() }), ("cell", { $0.setText($0.selection.first!, cell: (1, 1), RichText("cell")) }), ("rows", { $0.setTable($0.selection.first!, "Add Row") { $0.rows.append(30); $0.cells.append($0.cells[0]) } }),
            ("chart", { $0.addChart(.pie) }), ("chart kind", { $0.setChart($0.selection.first!) { $0.kind = .bars } }), ("picture", { try $0.addPicture(Sample.picture(300, 20, 0xAA0000)) }), ("notes", { $0.setNotes("My notes") }), ("hide", { $0.setHidden(true) }), ("transition", { $0.setTransition(.push, all: true) }),
            ("background", { $0.setBackground(Filling(Colour(.accent2))) }), ("numbers", { $0.setNumbers(true) }), ("layout", { $0.setLayout($0.deck.theme.layout(.columns)) }), ("theme", { let s = $0.deck.size; $0.use(Theme.midnight(s)) }),
            ("slides", { $0.duplicateSlides(); $0.moveSlides(to: 0) }), ("paste slides", { let c = $0.copiedSlides; $0.pasteSlides(c) }), ("theme again", { let s = $0.deck.size; $0.use(Theme.paper(s)) }), ("delete slides", { $0.deleteSlides() }),
        ]
        for (what, body) in steps { try body(&e); e.end(); try check(what) }
        let last = e.deck, count = e.undos.count
        #expect(count >= 30)
        #expect(try Opened.read(PptxWriter.write(last)).losses.isEmpty)
        while !e.undos.isEmpty { e.undo() }
        #expect(e.deck.slides == first.slides && e.deck.theme == first.theme)
        while !e.redos.isEmpty { e.redo() }
        #expect(e.deck == last && e.undos.count == count)
    }
    @Test func typingIsOneStep() {
        var e = Editor(Sample.full())
        let id = e.slide.items[0].id
        for t in ["A", "AB", "ABC"] { e.setText(id, RichText(t), key: "typing") }
        #expect(e.undos.count == 1)
        e.pause(); e.setText(id, RichText("ABCD"), key: "typing")
        #expect(e.undos.count == 2)
        e.undo()
        #expect(e.slide.items[0].text.plain == "ABC")
    }
    @Test func themeChangesAllSlidesAndKeepsWhatIsOnThem() {
        var e = Editor(Sample.full())
        let texts = e.deck.slides.map { $0.items.map(\.text.plain) }, old = e.deck
        e.use(Theme.forest(e.deck.size))
        #expect(e.deck.slides.map { $0.items.map(\.text.plain) } == texts)
        #expect(e.deck.theme.id == "forest")
        for (a, b) in zip(old.slides, e.deck.slides) { #expect(old.layout(a).kind == e.deck.layout(b).kind) }
        // Places go where the new layout has them
        #expect(e.deck.slides[0].items[0].frame == e.deck.layout(e.deck.slides[0]).places[0].frame)
    }
    @Test func layoutsKeepText() {
        var e = Editor(Sample.full())
        e.goTo(1)
        let words = e.slide.items.map(\.text.plain)
        for k in SlideLayout.Kind.allCases where k != .other { e.setLayout(e.deck.theme.layout(k)); for w in words where !w.isEmpty { #expect(e.slide.items.contains { $0.text.plain == w }) } }
    }
    @Test func readableInShapes() {
        for t in Theme.all(CGSize(width: 960, height: 540)) {
            var e = Editor(Deck(theme: t, slides: [Deck.newSlide(t.layout(.empty))]))
            let id = e.addShape(.rectangle), i = e.item(id)!, c = e.startStyle(i).colour ?? Colour(.ink)
            #expect(t.rgb(c).contrast(t[.accent1]) >= 3, "\(t.id)")
            #expect(t[.ink].contrast(t[.paper]) >= 7 && t[.link].contrast(t[.paper]) >= 4.5, "\(t.id)")
        }
    }
    @Test func clipboardGoesToOtherPresentations() {
        var a = Editor(Sample.full()), b = Editor(Deck(theme: Theme.slate(CGSize(width: 960, height: 540)), slides: [Slide(layout: Theme.slate(CGSize(width: 960, height: 540)).layouts[0].id)]))
        a.goTo(3); a.pickAll()
        let isIn = b.paste(a.copied!)
        #expect(isIn)
        #expect(b.deck.usedPictures.isSubset(of: Set(b.deck.pictures.keys)) && b.slide.items.count == 3)
        a.pickAllSlides()
        let areIn = b.pasteSlides(a.copiedSlides)
        #expect(areIn)
        #expect(b.deck.slides.count == 7 && trouble { try FileFormat.check(b.deck.inOrder()) } == nil)
    }
    @Test func snaps() {
        var s = Slide(layout: "")
        s.items = [Item(.shape, id: "a", at: CGRect(x: 100, y: 100, width: 50, height: 50))]
        let (v, guides) = Snapping(s, CGSize(width: 960, height: 540), without: []).snap(CGRect(x: 103, y: 300, width: 10, height: 10), reach: 5)
        #expect(v.dx == -3 && v.dy == 0 && !guides.isEmpty)
    }
}

@Suite struct Showing {
    @Test func keys() {
        var s = Show([false, true, false, false])
        #expect(s.screen == .slide(0) && s.next == 2)
        s.press(.next); #expect(s.screen == .slide(2))
        s.press(.black); #expect(s.screen == .black)
        s.press(.next); #expect(s.screen == .slide(2))
        s.press(.digit(4)); s.press(.enter); #expect(s.screen == .slide(3))
        s.press(.next); #expect(s.screen == .end && !s.isOver)
        s.press(.back); #expect(s.screen == .slide(3))
        s.press(.last); s.press(.next); s.press(.next); #expect(s.isOver)
    }
    @Test func escapeAlwaysEnds() {
        for before in [[Show.Key](), [.black], [.white], [.digit(3)], [.last, .next], [.first, .back]] { var s = Show([false, false]); before.forEach { s.press($0) }; s.press(.escape); #expect(s.isOver) }
        #expect(Show([true, true]).isOver == true && Show([]).isOver)
        #expect(Show([false, true, false], from: 1).screen == .slide(1))
    }
}

@Suite struct Exporting {
    @Test func pages() throws {
        var d = Sample.full()
        d.slides[0].notes = String(repeating: "A long line of notes that goes on. ", count: 300)
        func count(_ k: Export.Page, hidden: Bool = false) throws -> Int { try #require(CGPDFDocument(CGDataProvider(data: Export.pdf(d, Export.numbers(d, hidden: hidden), k, title: "T") as CFData)!)).numberOfPages }
        #expect(try count(.slide) == 5 && count(.slide, hidden: true) == 6 && count(.three) == 2 && count(.six) == 1)
        #expect(try count(.notes) > 6)
        let png = try Export.png(d, 0, width: 800)
        #expect(try Pictures.facts(png).width == 800 && Pictures.facts(png).height == 450)
        for n in d.slides.indices { d.slides[n].isHidden = true }
        #expect(trouble { _ = try Export.pdf(d, Export.numbers(d, hidden: false), title: "") } != nil)
    }
    /// macOS stops answering when several threads ask for stand-in fonts at once. Saving beside drawing did that.
    @Test func manyThreadsLayOutText() {
        let signs = ["漢字かな", "한국어", "עברית", "ไทย", "हिन्दी", "ქართული", "\u{1F33B}\u{1F355}", "∑∮⟁"], done = DispatchSemaphore(value: 0), theme = Theme.daylight(CGSize(width: 960, height: 540))
        for n in 0..<8 { Thread.detachNewThread { for k in 0..<40 { _ = TextLayout(RichText(signs[(n + k) % 8] + " \(k)"), theme.free, theme, width: 300, height: 20) }; done.signal() } }
        for _ in 0..<8 { #expect(done.wait(timeout: .now() + 20) == .success) }
    }

    @Test func groupingLeavesEmptyPlacesAlone() {
        var e = Editor(Deck())
        e.addSlide(e.deck.theme.layout(.content))
        e.addShape(.star); e.addShape(.heart)
        e.pickAll()
        e.group()
        #expect(e.slide.items.filter(\.isEmptyPlace).count == 2)
        #expect(e.slide.items.filter { $0.groups.count == 1 }.count == 2)
        #expect(e.selection.count == 2)
        // Two empty places and nothing else are no group
        e.selection = Set(e.slide.items.filter(\.isEmptyPlace).map(\.id))
        #expect(!e.canGroup)
    }

    @Test func undoAndRedoShowTheSlideTheyChange() {
        var e = Editor(Deck())
        e.addSlide(); e.addSlide()
        e.goTo(2)
        e.setNotes("x")
        e.goTo(0)
        e.undo()
        #expect(e.index == 2 && e.slide.notes.isEmpty)
        e.goTo(0)
        e.undo()
        #expect(e.deck.slides.count == 2)
        e.goTo(0)
        e.redo()
        #expect(e.deck.slides.count == 3)
        e.goTo(0)
        e.redo()
        #expect(e.index == 2 && e.slide.notes == "x")
        // Seen from another slide, and there and back again
        e.goTo(0)
        e.undo(); e.redo()
        #expect(e.index == 2 && e.slide.notes == "x" && e.pickedIndices == [2])
    }
}
