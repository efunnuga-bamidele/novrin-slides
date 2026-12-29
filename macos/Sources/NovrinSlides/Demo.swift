#if DEBUG
import AppKit
import NovrinKit
import SlidesCore

/// `NOVRIN_DEMO=1`: everything in a temporary folder of its own. Nothing real is shown or touched.
@MainActor enum Demo {
    private(set) static var root = ""
    static func desk() -> Desk? {
        let e = ProcessInfo.processInfo.environment, test = SelfTest.folder?.path
        guard e["NOVRIN_DEMO"] != nil || e["NOVRIN_SNAPSHOT"] != nil || e["NOVRIN_DATA"] != nil || test != nil else { return nil }
        root = test ?? e["NOVRIN_DATA"] ?? FileManager.default.temporaryDirectory.path + "/novrin-slides-demo-\(getpid())"
        try! FileManager.default.createDirectory(atPath: root + "/trash", withIntermediateDirectories: true)
        let bin = root + "/trash/", data = AppFolder(url: URL(fileURLWithPath: root + "/data"))
        var keeper = Keeper(earlier: data.file("Earlier versions"))
        keeper.trash = { try FileManager.default.moveItem(at: $0, to: URL(fileURLWithPath: bin + UUID().uuidString.prefix(4) + " " + $0.lastPathComponent)) }
        let d = Desk(folder: data, isReal: false, keeper: keeper)
        d.board = NSPasteboard(name: .init("org.novrin.slides.demo.\(getpid())"))
        return d
    }
    /// Only ever the folder made above.
    static func cleanUp() { if SelfTest.folder == nil, root.contains("/novrin-slides-demo-") { try? FileManager.default.removeItem(atPath: root) } }

    /// An invented presentation.
    static func deck(_ name: String = "daylight") -> Deck {
        var d = Deck(theme: Theme.all(CGSize(width: 960, height: 540)).first { $0.id == name } ?? nil)
        let t = d.theme
        func slide(_ k: SlideLayout.Kind, _ texts: [String], _ notes: String = "", _ way: Transition = .fade) -> Slide {
            var s = Deck.newSlide(t.layout(k))
            for (n, w) in texts.enumerated() where n < s.items.count { s.items[n].text = RichText(w) }
            s.notes = notes; s.transition = way
            return s
        }
        d.slides.append(slide(.title, ["A garden for our street", "What we plan, and how you can help"], "Welcome everybody. Ask who has a garden at home.\n\nThen say what the evening is about: the empty corner at the end of the street."))
        var why = slide(.content, ["Why a garden?", ""], "Keep this short. One example for each point.")
        why.items[1].text = RichText([Paragraph("A place to meet"), Paragraph("Vegetables from around the corner"), Paragraph("Beans, tomatoes and pumpkins", ParagraphStyle(level: 1)), Paragraph("Herbs for everybody", ParagraphStyle(level: 1)), Paragraph("Flowers for bees")])
        d.slides.append(why)
        d.slides.append(slide(.section, ["What it takes", "Time, tools and a little money"], "", .push))
        var way = slide(.titleOnly, ["From spring to autumn"], "The dates are not fixed yet.")
        for (n, (w, f)) in [("Dig", Figure.homePlate), ("Sow", .chevron), ("Water", .chevron), ("Harvest", .chevron)].enumerated() {
            var i = Item(.shape, at: CGRect(x: 60 + Double(n) * 206, y: 210, width: 222, height: 110))
            i.form = f; i.fill = Filling(Colour(Slot.accents[n])); i.box = TextBox(.middle)
            var p = ParagraphStyle(), r = RunStyle()
            p.align = .centre; r.bold = true; r.size = 20; r.colour = Editor.readable(on: Colour(Slot.accents[n]), t)
            i.text = RichText([Paragraph([Run(w, r)], p)])
            way.items.append(i)
            var note = Item(.text, at: CGRect(x: 66 + Double(n) * 206, y: 336, width: 190, height: 60))
            var q = RunStyle(); q.size = 16
            note.text = RichText([Paragraph([Run(["March, together", "April and May", "By turns, all summer", "With a feast"][n], q)], p)])
            way.items.append(note)
        }
        d.slides.append(way)
        var cost = slide(.titleOnly, ["What it costs"], "All sums are estimates.")
        var c = Item(.chart, at: CGRect(x: 60, y: 140, width: 440, height: 330))
        c.chart = Chart(.bars, title: "Euros", labels: ["Soil", "Tools", "Plants", "Water"], series: [.init("First year", [420, 310, 180, 90]), .init("Later", [60, 40, 120, 90])])
        var table = Item(.table, at: CGRect(x: 530, y: 160, width: 370, height: 170)), cells = SlidesCore.Table(rows: 5, columns: 2, width: 370)
        for (r, line) in [["What", "Who brings it"], ["Spades", "Number 12"], ["Seeds", "The school"], ["Barrel", "Number 7"], ["Cake", "Everybody"]].enumerated() { for k in 0..<2 { cells.cells[r][k].text = RichText(line[k]); cells.cells[r][k].text.format(nil) { $0.size = 16 } } }
        table.table = cells
        cost.items += [c, table]
        d.slides.append(cost)
        var end = slide(.columns, ["Who joins in?", "Come on Saturday\nat ten o’clock\nto the corner", "Bring gloves\nand good shoes\nand a neighbour"], "Hand round the list.", .wipe)
        end.isHidden = false
        d.slides.append(end)
        var spare = slide(.content, ["If somebody asks about water", "The town pays for the first year"])
        spare.isHidden = true
        d.slides.append(spare)
        return d
    }
    static func big(_ slides: Int, _ items: Int) -> Deck {
        var d = Deck(), one = Deck.newSlide(d.theme.layout(.titleOnly))
        for n in 0..<items { var i = Item(.shape, at: CGRect(x: Double(n % 40) * 23 + 10, y: 100 + Double(n / 40) * 16, width: 20, height: 12)); i.fill = Filling(Colour(Slot.accents[n % 6])); if n % 8 == 0 { i.text = RichText("\(n)") }; one.items.append(i) }
        d.slides = (0..<slides).map { n in var s = n == 0 ? one : Deck.newSlide(d.theme.layout(.content)); s.id = "s\(n)"; if n > 0 { s.items[0].text = RichText("Slide \(n + 1)"); s.items[1].text = RichText("Some words\nand some more") }; return s }
        return d
    }
}

/// `NOVRIN_SNAPSHOT=out.png` draws the window with an invented presentation into a file and quits, without showing it.
/// `NOVRIN_SCENE` is `start`, `slide`, `shapes`, `table`, `writing`, `overview`, `chart`, `export`, `problem`, `presenter` or `stage`;
/// `NOVRIN_THEME` the name of a theme; `NOVRIN_SLIDE` a number; `NOVRIN_SIZE` is `1200x740` or `smallest`.
@MainActor enum Snapshot {
    static func runIfAsked(_ app: AppDelegate) -> Bool {
        let e = ProcessInfo.processInfo.environment
        guard let path = e["NOVRIN_SNAPSHOT"] else { return false }
        Task {
            let d = app.newWindow(shown: false), w = d.window, m = d.model
            w.setFrameAutosaveName("")
            let size = e["NOVRIN_SIZE"] == "smallest" ? [w.contentMinSize.width, w.contentMinSize.height] : (e["NOVRIN_SIZE"] ?? "1200x740").split(separator: "x").compactMap { Double($0) }
            if size.count == 2 { w.setContentSize(NSSize(width: size[0], height: size[1])) }
            w.alphaValue = 0
            w.ignoresMouseEvents = true
            w.orderFrontRegardless()
            let scene = e["NOVRIN_SCENE"] ?? "slide", deck = Demo.deck(e["NOVRIN_THEME"] ?? "daylight")
            if scene != "start" {
                m.start(with: deck.theme)
                m.edit { $0.replaceAll(deck, title: "Demo"); $0.goTo((Int(e["NOVRIN_SLIDE"] ?? "") ?? 1) - 1) }
            }
            try? await Task.sleep(for: .seconds(0.8))
            var target: NSWindow = w
            switch scene {
            case "shapes": m.edit { e in e.goTo(3); e.pick(e.slide.items[3].id) }
            case "table": m.edit { $0.goTo(4) }; if let t = m.slide.items.first(where: { $0.table != nil }) { m.canvas.startText(t.id, cell: Cell(row: 2, column: 1)) }
            case "writing": m.edit { $0.goTo(1) }; m.canvas.startText(m.slide.items[1].id); m.canvas.writer?.view.setSelectedRange(NSRange(location: 2, length: 5))
            case "overview": m.isOverview = true
            case "chart": m.edit { $0.goTo(4) }; if let c = m.slide.items.first(where: { $0.chart != nil }) { m.sheet = .chart(c.id) }
            case "export": m.sheet = .export
            case "problem":
                m.say("Not everything in “Garden.pptx” can be shown", "Novrin Slides does not know: Animations (slides 2–4); Videos (slide 6). The file still has all of it. The app asks before it saves anything over it.")
                m.say("“Garden.novrinslides” was changed by another program", "Your work is in a safety copy. Which one do you want to go on with?", kind: .saving, actions: [.init(title: "Save Mine As…") {}, .init(title: "Show the File’s") {}])
            case "presenter": Presenter.start(m, fromStart: false, rehearse: true); target = m.presenter?.desk ?? w
            default: break
            }
            try? await Task.sleep(for: .seconds(1.2))
            write(w.attachedSheet ?? target, to: path)
            m.presenter?.end()
            await d.model.close()
            Demo.cleanUp()
            exit(0)
        }
        return true
    }
    static func write(_ window: NSWindow, to path: String) {
        guard let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
}

@MainActor enum SelfTest {
    static let folder = ProcessInfo.processInfo.environment["NOVRIN_SELFTEST"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    static func runIfAsked(_ app: AppDelegate) -> Bool { false }
}
#endif
