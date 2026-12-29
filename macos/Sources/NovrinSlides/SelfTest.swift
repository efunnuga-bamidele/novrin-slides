#if DEBUG
import AppKit
import PDFKit
@testable import SlidesCore

/// `NOVRIN_SELFTEST=<empty folder>` drives the app through its own keys, menu, slide and files, with an invented presentation in that folder.
/// Nothing is shown, and the real files, Trash and clipboard are not touched. Exit code 0 when everything was right.
/// macOS ignores made-up mouse events in a window that is not in front, so the slide's own `press`, `pull` and `release` stand in for the mouse.
/// `NOVRIN_PART` is `edit`, `files` or `show`; without it all of them run.
@MainActor enum SelfTest {
    static let folder = ProcessInfo.processInfo.environment["NOVRIN_SELFTEST"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    private static var bad = 0, checks = 0

    static func runIfAsked(_ app: AppDelegate) -> Bool {
        guard let folder else { return false }
        if ProcessInfo.processInfo.environment["NOVRIN_CRASH"] != nil { Task { await crash(app) }; return true }
        Task { try? await Task.sleep(for: .seconds(58)); say("done within a minute", false); exit(1) }
        Task {
            app.desk.saveDelay = 0.3
            say("nothing real is touched", app.desk.folder.file("x").path.hasPrefix(folder.path) && app.desk.board != .general && !app.desk.isReal)
            let part = ProcessInfo.processInfo.environment["NOVRIN_PART"]
            if part == nil || part == "edit" { await edit(app) }
            if part == nil || part == "files" { await files(app, folder.appendingPathComponent("files", isDirectory: true)) }
            if part == nil || part == "show" { await show(app) }
            print(bad == 0 ? "ok   all \(checks) checks" : "BAD  \(bad) of \(checks) wrong")
            exit(bad == 0 ? 0 : 1)
        }
        return true
    }
    private static func say(_ what: String, _ ok: Bool) { checks += 1; if !ok { bad += 1 }; print(ok ? "ok  " : "BAD ", what); fflush(stdout); if bad == 4 { print("BAD  stopped after four"); exit(1) } }
    private static func expect(_ what: String, within seconds: Double = 4, _ check: () -> Bool) async {
        let end = Date().addingTimeInterval(seconds)
        while !check(), Date() < end { try? await Task.sleep(for: .milliseconds(20)) }
        say(what, check())
    }
    private static func rest(_ s: Double = 0.06) async { try? await Task.sleep(for: .seconds(s)) }

    /// As the keyboard: the menu first with ⌘, then the window.
    private static func press(_ code: UInt16, _ text: String, _ flags: NSEvent.ModifierFlags = [], in w: NSWindow) async {
        let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil,
                                 characters: text, charactersIgnoringModifiers: flags.contains(.shift) ? text.uppercased() : text, isARepeat: false, keyCode: code)!
        if flags.contains(.command) { if !w.performKeyEquivalent(with: e), NSApp.mainMenu?.performKeyEquivalent(with: e) != true { w.sendEvent(e) } } else { w.sendEvent(e) }
        await rest()
    }
    private static func write(_ t: String, in w: NSWindow) async { for c in t { if c == "\n" { await press(36, "\r", in: w) } else if c == "\t" { await press(48, "\t", in: w) } else { await press(0, String(c), in: w) } } }
    private static let down = String(UnicodeScalar(NSDownArrowFunctionKey)!), right = String(UnicodeScalar(NSRightArrowFunctionKey)!)

    private static func window(_ app: AppDelegate) async -> (DeckWindow, DeckModel, CanvasView) {
        let d = app.newWindow(shown: false), w = d.window
        w.setFrameAutosaveName("")
        w.setContentSize(NSSize(width: 1200, height: 740))
        w.alphaValue = 0
        w.ignoresMouseEvents = true
        w.orderFrontRegardless()
        await rest(0.2)
        return (d, d.model, d.model.canvas)
    }

    /// A second app that works on something and is then killed without warning.
    private static func crash(_ app: AppDelegate) async {
        app.desk.saveDelay = 0.2
        let m = app.newWindow(shown: false).model
        m.start(with: Demo.deck().theme)
        m.edit { $0.setText($0.slide.items[0].id, RichText("Before the crash")) }
        while m.safe < m.revision { await rest(0.02) }
        kill(getpid(), SIGKILL)
    }

    // MARK: Editing

    private static func edit(_ app: AppDelegate) async {
        let (d, m, c) = await window(app), w = d.window
        func item(_ n: Int) -> Item { m.slide.items[n] }
        func middle(_ i: Item) -> NSPoint { c.toView(i.frame.middle) }
        func drag(_ a: NSPoint, _ b: NSPoint, straight: Bool = false, free: Bool = false) { c.press(a); for n in 1...6 { c.pull(NSPoint(x: a.x + (b.x - a.x) * Double(n) / 6, y: a.y + (b.y - a.y) * Double(n) / 6), straight: straight, free: free) }; c.release() }
        func click(_ p: NSPoint, clicks: Int = 1, adding: Bool = false) { c.press(p, clicks: clicks, adding: adding); c.release() }
        func command(_ x: Command) { app.command(x.item()) }
        let empty = NSPoint(x: 6, y: 6)

        say("it starts with the themes", m.isStarting && !Command.save.isPossible(m) && !Command.newSlide.isPossible(m))
        m.start(with: Demo.deck().theme)
        await expect("a theme opens a title slide") { c.window === w && c.bounds.width > 400 && m.deck.slides.count == 1 && m.slide.items.count == 2 }
        w.makeFirstResponder(c)
        await rest(0.3)

        // Writing
        click(middle(item(0)))
        say("a click in an empty title writes", c.writer != nil && w.firstResponder is SlideText)
        await write("Garden", in: w)
        say("what is typed is in the presentation at once", item(0).text.plain == "Garden")
        await press(0, "a", .command, in: w)
        await press(11, "b", .command, in: w)
        say("⌘B changes what is picked in the text", item(0).text.paragraphs[0].runs.allSatisfy { $0.style.bold == true || m.deck.levels(item(0), m.slide)[0].bold } || item(0).text.paragraphs[0].runs.contains { $0.style.bold == false })
        await press(53, "\u{1b}", in: w)
        say("Esc ends writing", c.writer == nil && w.firstResponder === c && m.editor.selection == [item(0).id])
        await press(6, "z", .command, in: w)
        await press(6, "z", .command, in: w)
        say("⌘Z takes back the look, then the words", item(0).text.isEmpty)
        await press(6, "z", [.command, .shift], in: w)
        say("⇧⌘Z brings the words again", item(0).text.plain == "Garden")

        // A list
        command(.newSlide)
        say("a new slide has a title and a text", m.deck.slides.count == 2 && m.editor.index == 1 && m.slide.items.count == 2)
        click(middle(item(1)))
        await write("Beans\n\tPole beans\nBush beans\n\n\nEnd", in: w)
        let p = item(1).text.paragraphs, levels = m.deck.levels(item(1), m.slide)
        func list(_ p: Paragraph) -> ListKind { p.style.list ?? levels[p.style.level].list }
        say("Tab goes deeper, an empty line comes back out of the list", p.map(\.plain) == ["Beans", "Pole beans", "Bush beans", "End"] && p.map(\.style.level) == [0, 1, 1, 0] && list(p[0]) == .bullet && list(p[3]) == .none)
        await press(36, "\r", .shift, in: w)
        await write("x", in: w)
        say("⇧↩ breaks the line inside", item(1).text.paragraphs.last?.plain == "End\u{2028}x" && item(1).text.paragraphs.count == 4)
        let same = c.writer!.view.string == item(1).text.plain
        say("the field shows what is in the presentation", same)
        // Exactly where it is drawn otherwise
        let field = c.writer!.view
        c.endText()
        let art = TextLayout(item(1).text, levels, m.deck.theme, width: Painter.room(item(1)).width, height: nil, wraps: true, number: 2, fixed: nil)
        say("and as high as it is drawn", abs(field.bounds.height - Writer.edge.height * 2 - art.size.height) < 0.6)

        // Undo with the slide it belongs to
        command(.previousSlide)
        await press(6, "z", .command, in: w)
        say("undo shows the slide it changes", m.editor.index == 1)
        command(.previousSlide)
        await press(6, "z", [.command, .shift], in: w)
        say("redo too", m.editor.index == 1)

        // Shapes
        click(empty)
        m.edit { $0.addShape(.rounded) }
        let shape = m.editor.picked[0].id
        func now() -> Item { m.editor.item(shape)! }
        let old = now().frame
        drag(middle(now()), NSPoint(x: middle(now()).x + 61, y: middle(now()).y + 43), free: true)
        say("a drag moves it", now().x > old.minX + 20 && now().y > old.minY + 20)
        await press(6, "z", .command, in: w)
        say("⌘Z puts it back", now().frame == old)
        // Its left edge almost at the title's
        let toTitle = item(0).x - now().x, from = middle(now())
        drag(from, NSPoint(x: from.x + (toTitle + 3) * c.zoom, y: from.y + 30))
        say("it clicks into line with the title", abs(now().x - item(0).x) < 0.02)
        let corner = c.toView(CGPoint(x: now().frame.maxX, y: now().frame.maxY)), size = now().frame.size
        drag(corner, NSPoint(x: corner.x + 60, y: corner.y + 20), straight: true, free: true)
        say("⇧ at a corner keeps the shape", now().width > size.width && abs(now().width / now().height - size.width / size.height) < 0.01)
        let top = c.toView(CGPoint(x: now().frame.midX, y: now().y - 24 / c.zoom)), m2 = middle(now())
        drag(top, NSPoint(x: m2.x + 80, y: m2.y))
        say("the round handle turns it", now().turn == 90)
        await press(0, "S", in: w)
        await write("oil", in: w)
        await press(53, "\u{1b}", in: w)
        say("typing writes in what is picked", now().text.plain == "Soil")
        await press(125, down, [.numericPad, .function], in: w)
        await press(2, "d", .command, in: w)
        say("⌘D duplicates", m.slide.items.count == 4 && m.editor.selection.count == 1 && m.editor.selection != [shape])
        click(empty)
        c.selectAll(nil)
        say("⌘A picks everything", m.editor.selection.count == 4)
        m.edit { $0.selection = Set($0.slide.items.suffix(2).map(\.id)) }
        command(.alignTop)
        await press(5, "g", .command, in: w)
        click(empty)
        m.edit { $0.pick(shape) }
        say("a group is picked together", m.editor.selection.count == 2 && m.editor.picked[0].bounds.minY == m.editor.picked[1].bounds.minY)
        await press(51, "\u{7f}", in: w)
        say("⌫ deletes it", m.slide.items.count == 2 && m.slide.items.allSatisfy { $0.place != nil })
        command(.text)
        say("a text box is written in at once", c.writer != nil && m.slide.items.count == 3)
        await press(53, "\u{1b}", in: w)
        say("an empty one leaves nothing", m.slide.items.count == 2)

        // Lines, a table, a chart, a picture
        command(.arrow)
        let l = m.editor.picked[0], tip = c.toView(l.ends.1)
        drag(tip, NSPoint(x: tip.x + 30, y: tip.y + 50), free: true)
        say("the end of a line is moved", m.editor.item(l.id)!.ends.0 == l.ends.0 && m.editor.item(l.id)!.ends.1.y > l.ends.1.y + 20)
        command(.table)
        let t = m.editor.picked[0].id
        func table() -> SlidesCore.Table { m.editor.item(t)!.table! }
        let rows = table().rows.count
        c.startText(t, cell: Cell(row: rows - 1, column: table().columns.count - 1))
        await write("last\tnew", in: w)
        say("Tab in the last cell adds a row", table().rows.count == rows + 1 && table().cells[rows - 1].last!.text.plain == "last" && table().cells[rows][0].text.plain == "new")
        c.endText()
        command(.bars)
        let chart = m.editor.picked[0].id
        var draft = ChartDraft(m.editor.item(chart)!.chart!)
        draft.cells[0][0] = "1,5"
        say("numbers may have a comma", draft.isFine)
        m.edit { $0.setChart(chart) { draft.put(into: &$0) } }
        say("a chart takes new numbers", m.editor.item(chart)!.chart!.series[0].values[0] == 1.5)
        app.desk.board.clearContents()
        app.desk.board.setData(try! Export.png(m.deck, 0, width: 200), forType: .png)
        c.paste(nil)
        say("a picture is pasted", m.editor.picked.first?.picture != nil && m.deck.pictures.count == 1)
        say("VoiceOver finds everything on the slide", c.accessibilityChildren()?.count == m.slide.items.count)
        c.display()

        // Slides
        let whole = m.slide.items.count
        m.isListFirst = true
        await press(8, "c", .command, in: w)
        c.copy(nil)
        c.paste(nil)
        say("a slide is copied", m.deck.slides.count == 3 && m.editor.index == 2 && m.slide.items.count == whole)
        command(.slideUp); command(.slideUp)
        say("and moved to the front", m.editor.index == 0 && m.slide.items.count == whole)
        command(.hideSlide)
        say("and hidden", m.slide.isHidden)
        c.delete(nil)
        say("and deleted", m.deck.slides.count == 2 && !m.deck.slides.contains(where: \.isHidden))
        command(.overview)
        await rest(0.4)
        say("all slides are shown", m.isOverview && !Command.text.isPossible(m) && w.firstResponder === c)
        await press(115, "", in: w)
        await press(125, down, [.numericPad, .function], in: w)
        say("the keys go through them", m.editor.index == 1)
        await press(2, "d", .command, in: w)
        let copies = m.deck.slides.count
        await press(51, "\u{7f}", in: w)
        say("and ⌘D and ⌫ mean slides there", copies == 3 && m.deck.slides.count == 2)
        command(.overview)
        await rest(0.2)
        m.edit { $0.goTo(1) }
        m.edit { $0.setNotes("Say hello") }
        let texts = m.deck.slides.map { $0.items.map(\.text) }
        for theme in Theme.all(m.deck.size) { m.edit { $0.use(theme) }; c.display() }
        say("all themes keep the words", m.deck.theme.id == "slate" && m.deck.slides.map { $0.items.map(\.text) } == texts)
        command(.numbers)
        say("slide numbers", m.editor.hasNumbers)
        while !m.editor.undos.isEmpty { m.edit { $0.undo() } }
        say("everything can be undone to the start", m.deck.slides.count == 1 && m.slide.items.allSatisfy(\.isEmptyPlace) && m.deck.pictures.isEmpty)
        while !m.editor.redos.isEmpty { m.edit { $0.redo() } }
        say("and done again", m.deck.slides.count == 2 && m.deck.theme.id == "slate")

        // Big
        m.edit { $0.replaceAll(Demo.big(200, 400), title: "Big"); $0.goTo(0) }
        // Really drawn, which macOS does not do for a window nobody sees
        let sheet = c.bitmapImageRepForCachingDisplay(in: c.bounds)!
        let one = m.slide.items[200].id, at = middle(m.editor.item(one)!)
        c.press(at)
        let start = Date()
        for n in 1...30 { c.pull(NSPoint(x: at.x + Double(n) * 3, y: at.y + Double(n))); c.cacheDisplay(in: c.bounds, to: sheet) }
        let each = Date().timeIntervalSince(start) / 30 * 1000
        c.release()
        say("400 things on one of 200 slides: moving one takes \(Int(each.rounded())) ms for each picture", each < 40)
        m.edit { $0.goTo(100) }
        click(middle(item(1)), clicks: 2)
        let typing = Date()
        for _ in 0..<30 { c.writer!.view.insertText("a", replacementRange: c.writer!.view.selectedRange()); c.cacheDisplay(in: c.bounds, to: sheet) }
        let key = Date().timeIntervalSince(typing) / 30 * 1000
        c.endText()
        say("a letter takes \(Int(key.rounded())) ms", key < 25)
        m.answerClosing = { .alertThirdButtonReturn }
        say("given up when asked", await m.readyToClose() && m.mayGo)
        await d.shut()
    }

    // MARK: Files

    /// As another program would have written it: with an animation we do not know.
    private static func animated(_ d: Deck) -> Data {
        var z = try! Zip(PptxWriter.write(d)), parts: [String: Data] = [:]
        for n in z.names { parts[n] = try! z.read(n) }
        let name = parts.keys.first { $0.hasSuffix("slides/slide1.xml") }!
        parts[name] = Data(String(decoding: parts[name]!, as: UTF8.self).replacingOccurrences(of: "</p:sld>", with: "<p:timing><p:tnLst><p:par><p:cTn id=\"1\" dur=\"indefinite\" restart=\"never\" nodeType=\"tmRoot\"><p:childTnLst><p:seq><p:cTn id=\"2\"/></p:seq></p:childTnLst></p:cTn></p:par></p:tnLst></p:timing></p:sld>").utf8)
        return try! Zip.write(z.names.map { ($0, parts[$0]!) })
    }

    private static func files(_ app: AppDelegate, _ files: URL) async {
        try! FileManager.default.createDirectory(at: files, withIntermediateDirectories: true)
        let (d, m, c) = await window(app), w = d.window
        let earlier = app.desk.folder.file("Earlier versions")
        func kept() -> Int { (try? FileManager.default.contentsOfDirectory(atPath: earlier.path))?.count ?? 0 }
        func deck(_ f: URL) -> Deck? { try? Keeper().open(f).0.deck }
        func change(_ t: String) { m.edit { $0.setNotes(t) } }
        m.start(with: Demo.deck().theme)
        await rest(0.2)
        m.edit { $0.replaceAll(Demo.deck(), title: "Demo") }
        await expect("without a file there is a safety copy") { m.safe == m.revision && m.saved < m.revision }
        let file = files.appendingPathComponent("Garden.\(FileFormat.ending)")
        m.choosePlace = { _, _ in file }
        w.makeFirstResponder(c)
        await press(1, "s", .command, in: w)
        await expect("⌘S saves in a file") { m.file == file && deck(file) == m.deck.inOrder() }
        change("Later")
        await expect("later changes are saved by themselves") { m.saved == m.revision && deck(file)?.slides[0].notes == "Later" }
        // Letters being put together in the notes, as in Japanese
        if let t = m.notes?.view {
            func compose(_ x: String) { t.setMarkedText(x, selectedRange: NSRange(location: (x as NSString).length, length: 0), replacementRange: NSRange(location: 0, length: (t.string as NSString).length)) }
            compose("かな")
            say("half-made letters in the notes keep the window open", !m.mayGo && !m.isAtRest && m.slide.notes == "Later")
            let isKept = await m.save()
            say("and saving takes them along", isKept && m.slide.notes == "かな" && deck(file)?.slides[0].notes == "かな")
            compose("い")
            m.edit { $0.goTo(1) }
            await rest(0.1)
            say("they never end up on another slide", m.slide.notes == m.deck.slides[1].notes && !m.slide.notes.contains("い") && t.string == m.slide.notes)
            m.edit { $0.goTo(0) }
        } else { say("the notes are there", false) }
        try! FileFormat.encode(Demo.deck("forest")).write(to: file)
        change("Mine")
        await expect("a file changed by another program is not overwritten") { m.notices.contains { $0.kind == .saving } && deck(file)?.theme.id == "forest" }
        let mine = m.deck
        await m.loadFile()
        say("its contents can be shown", m.deck.theme.id == "forest")
        await press(6, "z", .command, in: w)
        say("⌘Z brings mine back", m.deck == mine)
        await expect("and saves it, with the other one kept") { deck(file) == mine.inOrder() && kept() > 0 }

        for (name, data) in [("Broken", { let d = try! Data(contentsOf: file); return Data(d.prefix(d.count / 2)) }()), ("Words", Data("hello".utf8))] {
            let f = files.appendingPathComponent("\(name).pptx")
            try! data.write(to: f)
            await app.open([f])
            say("\(name): says so and leaves the file alone", m.notices.contains { $0.title.contains(name) } && (try? Data(contentsOf: f)) == data && app.windows.count == 1)
        }
        m.notices = []

        // PowerPoint
        let foreign = files.appendingPathComponent("Foreign.pptx"), before = animated(Demo.deck("sunrise"))
        try! before.write(to: foreign)
        await app.open([foreign])
        let p = app.windows.last!, x = p.model
        p.window.alphaValue = 0
        say("a PowerPoint file opens, and what is not known is named", app.windows.count == 2 && x.file == foreign && !x.losses.isEmpty && x.notices.contains { $0.text.lowercased().contains("animation") })
        say("a file only looked at closes without a question", x.mayGo)
        x.edit { $0.setNotes("Changed") }
        await expect("a change goes to a safety copy, not into the file") { x.safe == x.revision && x.saved < x.revision && (try? Data(contentsOf: foreign)) == before }
        say("it says that it is not saved", x.state.contains("⌘S") && !x.mayGo)
        x.answerLosses = { _ in .alertSecondButtonReturn }
        let isCancelled = await !x.save()
        say("saving asks because something would be lost; Cancel changes nothing", isCancelled && (try? Data(contentsOf: foreign)) == before)
        x.answerClosing = { .alertSecondButtonReturn }
        let isStaying = await !x.readyToClose()
        say("closing asks too", isStaying)
        let count = kept()
        x.answerLosses = { _ in .alertThirdButtonReturn }
        let isReplaced = await x.save()
        say("a yes replaces it, and the old one is kept", isReplaced && kept() == count + 1 && deck(foreign)?.slides[0].notes == "Changed" && (try? FileManager.default.contentsOfDirectory(at: earlier, includingPropertiesForKeys: nil).contains { (try? Data(contentsOf: $0)) == before }) == true)
        x.edit { $0.setNotes("Again") }
        x.answerLosses = { _ in say("not asked again: nothing more to lose", false); return .cancel }
        let isAgain = await x.save()
        say("the next ⌘S saves without a question", isAgain && deck(foreign)?.slides[0].notes == "Again" && x.saved == x.revision)
        await p.shut()
        // With macros
        let macros = files.appendingPathComponent("Macros.pptm")
        var z = try! Zip(PptxWriter.write(Demo.deck())), parts = z.names.map { n in (name: n, data: try! z.read(n)!) }
        parts.append((name: "ppt/vbaProject.bin", data: Data([1, 2, 3])))
        if let n = parts.firstIndex(where: { $0.name == "[Content_Types].xml" }) { parts[n].data = Data(String(decoding: parts[n].data, as: UTF8.self).replacingOccurrences(of: "presentationml.presentation.main+xml", with: "x").replacingOccurrences(of: "application/vnd.openxmlformats-officedocument.x", with: "application/vnd.ms-powerpoint.presentation.macroEnabled.main+xml").utf8) }
        let withMacros = try! Zip.write(parts)
        try! withMacros.write(to: macros)
        await app.open([macros])
        let q = app.windows.last!, y = q.model
        q.window.alphaValue = 0
        var asked: [String] = []
        let other = files.appendingPathComponent("Without.pptx")
        y.choosePlace = { _, e in asked = e; return other }
        y.edit { $0.setNotes("New") }
        let isElsewhere = await y.save()
        say("a file with macros is never written; it is saved as another one", y.kind == .powerPoint && isElsewhere && !asked.isEmpty && (try? Data(contentsOf: macros)) == withMacros && deck(other)?.slides[0].notes == "New")
        await q.shut()

        // Export and print
        w.makeKeyAndOrderFront(nil)
        let all = m.deck.slides.count
        for f in DeckModel.ExportChoice.Format.allCases {
            let place = files.appendingPathComponent(f == .png ? "Pictures" : "Export.\(f == .pdf ? "pdf" : "pptx")")
            m.choosePlace = { _, _ in place }
            await m.export(.init(format: f, width: 1_280))
            let fine = switch f {
            case .pdf: PDFDocument(url: place).map { $0.pageCount == all - 1 && $0.string?.contains("Vegetables") == true } ?? false
            case .png: (try? FileManager.default.contentsOfDirectory(atPath: place.path).count) == all - 1 && NSBitmapImageRep(data: (try? Data(contentsOf: place.appendingPathComponent("Slide 01.png"))) ?? Data())?.pixelsWide == 1_280
            case .pptx: deck(place)?.slides.count == all && m.file == file
            }
            say("\(f.rawValue) can be read again", fine)
        }
        m.choosePlace = { _, _ in files.appendingPathComponent("Pictures") }
        await m.export(.init(format: .png))
        say("pictures never go into a folder that is there already", m.notices.contains { $0.text.contains("another name") })
        m.notices = []
        for (kind, pages) in [(Export.Page.slide, all - 1), (.notes, all - 1), (.three, 2)] {
            let paper = files.appendingPathComponent("Printed \(kind).pdf"), info = NSPrintInfo()
            info.jobDisposition = .save
            info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = paper
            let print = Printing.operation(m, .init(page: kind), info)!
            print.showsPrintPanel = false
            print.showsProgressPanel = false
            let isDone = print.run(), pdf = PDFDocument(url: paper)
            say("printing: \(kind.title)", isDone && pdf?.pageCount == pages && pdf?.string?.contains("Vegetables") == true && (kind != .notes || pdf?.string?.contains("Keep this short") == true))
        }

        // A crash
        let crashed = Process()
        crashed.executableURL = Bundle.main.executableURL
        crashed.environment = ProcessInfo.processInfo.environment.merging(["NOVRIN_CRASH": "1"]) { $1 }
        try! crashed.run()
        await expect("a second app is killed at work", within: 10) { !crashed.isRunning && crashed.terminationReason == .uncaughtSignal }
        await app.bringBack()
        for x in app.windows { x.window.alphaValue = 0 }
        let back = app.windows.last!
        say("its presentation is brought back", app.windows.count == 2 && back.model.slide.items[0].text.plain == "Before the crash" && !back.model.mayGo)
        await back.shut()
        await app.bringBack()
        say("and is gone after it was given up", app.windows.count == 1)

        say("a saved presentation closes without a question", await m.readyToClose() && m.isAtRest)
        let new = app.newWindow(shown: false).model
        new.start(with: Demo.deck().theme)
        say("a new one without a change too", new.mayGo)
        new.edit { $0.setNotes("x") }
        new.answerClosing = { .alertSecondButtonReturn }
        change("Last")
        let isCalledOff = await !DeckWindow.ready(app.windows)
        say("a quit that is called off gives nothing up", isCalledOff && !new.mayGo)
        new.answerClosing = { .alertThirdButtonReturn }
        change("Very last")
        let isReady = await DeckWindow.ready(app.windows)
        say("before quitting the last change is saved and the windows are gone", isReady && deck(file)?.slides[0].notes == "Very last" && app.windows.allSatisfy { !$0.window.isVisible })
        for w in app.windows { await w.shut() }
    }

    // MARK: Presenting

    private static func show(_ app: AppDelegate) async {
        let (d, m, c) = await window(app)
        m.start(with: Demo.deck().theme)
        m.edit { $0.replaceAll(Demo.deck(), title: "Demo") }
        await rest(0.2)
        for isWhole in [false, true] {
            Presenter.coversUnseen = isWhole
            let how = isWhole ? "Whole screen" : "Rehearsal", options = NSApp.presentationOptions
            m.edit { $0.goTo(0) }
            c.startText(m.slide.items[0].id)
            app.command(Command.present.item())
            guard let p = m.presenter, let stage = p.stage else { say("\(how) starts", false); return }
            say("\(how) starts, and writing has ended", c.writer == nil && stage.isVisible && stage.alphaValue == 0 && stage.styleMask.contains(.titled) != isWhole && (!isWhole || stage.frame == stage.screen?.frame))
            await expect("the first slide is there") { stage.view.shown == "slide" && p.show.current == 0 }
            await press(124, right, [.numericPad, .function], in: stage)
            await press(49, " ", in: stage)
            say("→ and the space bar go on", p.show.current == 2)
            await press(51, "\u{7f}", in: stage)
            say("⌫ goes back", p.show.current == 1)
            await press(11, "b", in: stage)
            say("B makes the screen black", stage.view.shown == "black")
            await press(11, "b", in: stage)
            await expect("and shows the slide again") { stage.view.shown == "slide" && p.show.current == 1 }
            await press(21, "4", in: stage); await press(36, "\r", in: stage)
            say("a number and ↩ go to that slide", p.show.current == 3)
            say("the menus are asleep meanwhile", !Command.newSlide.isPossible(m) && !Command.save.isPossible(m) && !Command.present.isPossible(m))
            // Faster than anything can be drawn
            for _ in 0..<20 { stage.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: stage.windowNumber, context: nil, characters: right, charactersIgnoringModifiers: right, isARepeat: true, keyCode: isWhole ? 123 : 115)!) }
            say("many keys at once", p.show.current == 0)
            await press(119, "", in: stage)
            say("End goes to the last one that is not hidden", p.show.current == 5)
            await press(124, right, in: stage)
            say("after the last slide comes a black page", stage.view.shown.hasPrefix("The end") && m.presenter != nil)
            await press(123, "", in: stage)
            let start = Date()
            if isWhole { p.stage!.cancelOperation(nil) } else { await press(53, "\u{1b}", in: p.desk ?? stage) }
            say("Esc ends it at once", m.presenter == nil && Date().timeIntervalSince(start) < 0.5 && !stage.isVisible && NSApp.presentationOptions == options)
            say("and shows the slide where it was", m.editor.index == 5)
        }
        // Each of the other ways out
        for (what, end) in [("⌘.", { (p: Presenter) in _ = p.stage!.performKeyEquivalent(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0, context: nil, characters: ".", charactersIgnoringModifiers: ".", isARepeat: false, keyCode: 47)!) }),
                            ("a closed window", { p in p.stage!.performClose(nil) }),
                            ("Esc before the first slide is drawn", { p in p.press(.escape) }),
                            ("a click after the end", { p in p.press(.last); p.press(.next); p.press(.next) })] as [(String, (Presenter) -> Void)] {
            guard let p = Presenter.start(m, fromStart: true, rehearse: false) else { say("starts again", false); continue }
            end(p)
            say("\(what) ends it", m.presenter == nil && p.stage == nil && p.desk == nil)
        }
        // A second one, from another window
        let (d2, m2, _) = await window(app)
        m2.start(with: Demo.deck().theme)
        if let p = Presenter.start(m, fromStart: true, rehearse: false) {
            say("a second presentation does not start beside the first", Presenter.start(m2, fromStart: true, rehearse: false) == nil && m2.presenter == nil && m2.notices.contains { $0.title.contains("is running") } && m.presenter === p)
            p.press(.escape)
        } else { say("starts before the second", false) }
        let second = Presenter.start(m2, fromStart: true, rehearse: false)
        say("and does when the first is over", second != nil && m.presenter == nil)
        second?.end()
        await d2.shut()
        // Slides for which there is no memory
        let paint = Presenter.paint
        Presenter.paint = { s, d, n, w in n == 2 ? nil : paint(s, d, n, w) }
        if let p = Presenter.start(m, fromStart: true, rehearse: false), let stage = p.stage {
            await expect("the slide before one that fails") { stage.view.shown == "slide" }
            p.press(.next)
            await expect("a slide that cannot be drawn says so") { stage.view.shown.contains("cannot be shown") }
            p.press(.next)
            await expect("and the next one is there again") { stage.view.shown == "slide" && p.show.current == 2 }
            Presenter.paint = paint
            p.press(.back)
            await expect("going back tries it again") { stage.view.shown == "slide" && p.show.current == 1 }
            p.end()
        }
        Presenter.paint = paint
        Presenter.coversUnseen = false
        m.edit { $0.pickAllSlides(); $0.setHidden(true) }
        say("with all slides hidden it says so", Presenter.start(m, fromStart: true, rehearse: false) == nil && m.notices.contains { $0.title.contains("nothing to show") })
        m.edit { $0.undo() }
        Presenter.start(m, fromStart: true, rehearse: false)
        m.answerClosing = { .alertThirdButtonReturn }
        let isReady = await m.readyToClose()
        say("closing the presentation ends the show first", isReady && m.presenter == nil)
        await d.shut()
    }
}
#endif
