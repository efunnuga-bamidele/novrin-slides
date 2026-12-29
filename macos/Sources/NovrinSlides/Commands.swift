import AppKit
import NovrinUI
import SlidesCore
import UniformTypeIdentifiers

/// Everything the app can do, once: for the menu bar, the right click, the buttons and the tests.
@MainActor enum Command: Int, CaseIterable {
    case newWindow, open, save, saveAs, goBack, earlier, export, print
    case duplicate, delete
    case text, picture, table, bars, lineChart, pie, line, arrow, numbers
    case bold, italic, underline, larger, smaller, left, centre, right, bullets, numbered, deeper, higher
    case toFront, forward, backward, toBack, group, ungroup, alignLeft, alignMiddle, alignRight, alignTop, alignCentre, alignBottom, spreadAcross, spreadDown, flipAcross, flipDown, snap
    case newSlide, duplicateSlide, deleteSlide, hideSlide, slideUp, slideDown, nextSlide, previousSlide
    case present, presentHere, rehearse
    case overview, notes, zoomIn, zoomOut, actualSize, fit

    var title: String {
        switch self {
        case .newWindow: "New"
        case .open: "Open…"
        case .save: "Save"
        case .saveAs: "Save As…"
        case .goBack: "Go Back to How It Was Opened"
        case .earlier: "Show Earlier Versions"
        case .export: "Export…"
        case .print: "Print…"
        case .duplicate: "Duplicate"
        case .delete: "Delete"
        case .text: "Text Box"
        case .picture: "Picture…"
        case .table: "Table"
        case .bars: "Bar Chart"
        case .lineChart: "Line Chart"
        case .pie: "Pie Chart"
        case .line: "Line"
        case .arrow: "Arrow"
        case .numbers: "Slide Numbers"
        case .bold: "Bold"
        case .italic: "Italic"
        case .underline: "Underlined"
        case .larger: "Larger Text"
        case .smaller: "Smaller Text"
        case .left: "Text Left"
        case .centre: "Text in the Middle"
        case .right: "Text Right"
        case .bullets: "List with Bullets"
        case .numbered: "List with Numbers"
        case .deeper: "One Level Deeper"
        case .higher: "One Level Higher"
        case .toFront: "Bring to Front"
        case .forward: "Bring Forward"
        case .backward: "Send Backward"
        case .toBack: "Send to Back"
        case .group: "Group"
        case .ungroup: "Ungroup"
        case .alignLeft: "Align Left"
        case .alignMiddle: "Align Middles Across"
        case .alignRight: "Align Right"
        case .alignTop: "Align Top"
        case .alignCentre: "Align Middles Down"
        case .alignBottom: "Align Bottom"
        case .spreadAcross: "Same Gaps Across"
        case .spreadDown: "Same Gaps Down"
        case .flipAcross: "Flip Left and Right"
        case .flipDown: "Flip Up and Down"
        case .snap: "Click into Line"
        case .newSlide: "New Slide"
        case .duplicateSlide: "Duplicate Slide"
        case .deleteSlide: "Delete Slide"
        case .hideSlide: "Hide While Presenting"
        case .slideUp: "Move Slide Up"
        case .slideDown: "Move Slide Down"
        case .nextSlide: "Next Slide"
        case .previousSlide: "Previous Slide"
        case .present: "Present from the Start"
        case .presentHere: "Present from This Slide"
        case .rehearse: "Rehearse in Windows"
        case .overview: "All Slides"
        case .notes: "Notes"
        case .zoomIn: "Larger"
        case .zoomOut: "Smaller"
        case .actualSize: "Actual Size"
        case .fit: "Show Whole Slide"
        }
    }
    var shortcut: (String, NSEvent.ModifierFlags)? {
        let up = String(UnicodeScalar(NSUpArrowFunctionKey)!), down = String(UnicodeScalar(NSDownArrowFunctionKey)!)
        return switch self {
        case .newWindow: ("n", .command)
        case .open: ("o", .command)
        case .save: ("s", .command)
        case .saveAs: ("s", [.command, .shift])
        case .export: ("e", .command)
        case .print: ("p", .command)
        case .duplicate: ("d", .command)
        case .bold: ("b", .command)
        case .italic: ("i", .command)
        case .underline: ("u", .command)
        case .larger: ("+", [.command, .shift])
        case .smaller: ("-", [.command, .shift])
        case .text: ("t", .command)
        case .bullets: ("l", .command)
        case .numbered: ("l", [.command, .shift])
        case .toFront: ("f", [.command, .shift])
        case .toBack: ("b", [.command, .shift])
        case .group: ("g", .command)
        case .ungroup: ("g", [.command, .shift])
        case .newSlide: ("n", [.command, .shift])
        case .duplicateSlide: ("d", [.command, .shift])
        case .slideUp: (up, [.command, .option])
        case .slideDown: (down, [.command, .option])
        case .nextSlide: ("]", .command)
        case .previousSlide: ("[", .command)
        case .present: ("\r", [.command, .shift])
        case .presentHere: ("\r", .command)
        case .overview: ("1", .command)
        case .notes: ("2", .command)
        case .zoomIn: ("+", .command)
        case .zoomOut: ("-", .command)
        case .actualSize: ("0", .command)
        case .fit: ("9", .command)
        default: nil
        }
    }

    func isPossible(_ m: DeckModel?) -> Bool {
        switch self {
        case .newWindow, .open, .earlier: return true
        default: break
        }
        guard let m, !m.isStarting, m.sheet == nil, m.window?.attachedSheet == nil, m.presenter == nil else { return false }
        let e = m.editor, picked = e.picked
        switch self {
        case .goBack: return m.canGoBack
        case .duplicate: return m.isListFirst || m.isOverview || picked.contains { !$0.isEmptyPlace }
        case .delete: return m.isListFirst || m.isOverview || !picked.isEmpty
        case .toFront, .forward, .backward, .toBack: return !picked.isEmpty
        case .alignLeft, .alignMiddle, .alignRight, .alignTop, .alignCentre, .alignBottom: return !picked.isEmpty
        case .bold, .italic, .underline, .larger, .smaller, .left, .centre, .right, .bullets, .numbered, .deeper, .higher: return !m.looks.isEmpty
        case .flipAcross, .flipDown: return picked.contains { [.shape, .picture, .line].contains($0.kind) }
        case .group: return e.canGroup
        case .ungroup: return e.canUngroup
        case .spreadAcross, .spreadDown: return e.canDistribute
        case .text, .picture, .table, .bars, .lineChart, .pie, .line, .arrow: return e.hasRoom && !m.isOverview
        case .newSlide, .duplicateSlide: return e.canAddSlide
        case .nextSlide: return e.index < e.deck.slides.count - 1
        case .previousSlide: return e.index > 0
        case .slideUp: return e.pickedIndices.first ?? 0 > 0
        case .slideDown: return e.pickedIndices.last ?? 0 < e.deck.slides.count - 1
        default: return true
        }
    }
    /// These change what is being written, and do not end it.
    private var isForText: Bool { [.bold, .italic, .underline, .larger, .smaller, .left, .centre, .right, .bullets, .numbered, .deeper, .higher].contains(self) }

    func run(_ m: DeckModel) {
        guard isPossible(m) else { return }
        if !isForText, ![.zoomIn, .zoomOut, .actualSize, .fit, .snap, .notes].contains(self) { m.canvas.finish() }
        let looks = m.looks
        switch self {
        case .newWindow: delegate.newWindow()
        case .open: delegate.askToOpen()
        case .earlier: delegate.showEarlier()
        case .save: Task { await m.save() }
        case .saveAs: Task { await m.saveAs() }
        case .goBack: m.goBack()
        case .export: m.sheet = .export
        case .print: m.sheet = .print
        case .duplicate: m.edit { m.isListFirst || m.isOverview ? $0.duplicateSlides() : $0.duplicate() }
        case .delete: m.edit { m.isListFirst || m.isOverview ? $0.deleteSlides() : $0.delete() }

        case .text: m.isListFirst = false; var id = ""; m.edit { id = $0.addText() }; m.canvas.startText(id)
        case .picture: Self.choosePictures(m)
        case .table: m.edit { $0.addTable() }
        case .bars: m.edit { $0.addChart(.bars) }
        case .lineChart: m.edit { $0.addChart(.line) }
        case .pie: m.edit { $0.addChart(.pie) }
        case .line: m.edit { $0.addLine() }
        case .arrow: m.edit { $0.addLine(tip: .arrow) }
        case .numbers: m.edit { $0.setNumbers(!$0.hasNumbers) }

        case .bold: let on = !looks.allSatisfy(\.bold); m.format("Bold") { s, _ in s.bold = on }
        case .italic: let on = !looks.allSatisfy(\.italic); m.format("Italic") { s, _ in s.italic = on }
        case .underline: let on = !looks.allSatisfy(\.underline); m.format("Underline") { s, _ in s.underline = on }
        case .larger: m.format("Text Size", key: "size") { s, l in s.size = Self.step(s.size ?? l.size, 1) }
        case .smaller: m.format("Text Size", key: "size") { s, l in s.size = Self.step(s.size ?? l.size, -1) }
        case .left: m.formatParagraphs("Text Side") { t, r, _ in t.formatParagraphs(r) { $0.align = .left } }
        case .centre: m.formatParagraphs("Text Side") { t, r, _ in t.formatParagraphs(r) { $0.align = .centre } }
        case .right: m.formatParagraphs("Text Side") { t, r, _ in t.formatParagraphs(r) { $0.align = .right } }
        case .bullets: let k: ListKind = looks.allSatisfy { $0.list == .bullet } ? .none : .bullet; m.formatParagraphs("List") { t, r, l in t.setList(k, r, levels: l) }
        case .numbered: let k: ListKind = looks.allSatisfy { $0.list == .number } ? .none : .number; m.formatParagraphs("List") { t, r, l in t.setList(k, r, levels: l) }
        case .deeper: m.formatParagraphs("List Level") { t, r, l in t.shiftLevel(1, r, levels: l) }
        case .higher: m.formatParagraphs("List Level") { t, r, l in t.shiftLevel(-1, r, levels: l) }

        case .toFront: m.edit { $0.order(.front) }
        case .forward: m.edit { $0.order(.forward) }
        case .backward: m.edit { $0.order(.backward) }
        case .toBack: m.edit { $0.order(.back) }
        case .group: m.edit { $0.group() }
        case .ungroup: m.edit { $0.ungroup() }
        case .alignLeft: m.edit { $0.align(.left) }
        case .alignMiddle: m.edit { $0.align(.middle) }
        case .alignRight: m.edit { $0.align(.right) }
        case .alignTop: m.edit { $0.align(.top) }
        case .alignCentre: m.edit { $0.align(.centre) }
        case .alignBottom: m.edit { $0.align(.bottom) }
        case .spreadAcross: m.edit { $0.distribute(across: true) }
        case .spreadDown: m.edit { $0.distribute(across: false) }
        case .flipAcross: m.edit { $0.flip(across: true) }
        case .flipDown: m.edit { $0.flip(across: false) }
        case .snap: m.desk.kept.snaps.toggle()

        case .newSlide: m.edit { $0.addSlide() }
        case .duplicateSlide: m.edit { $0.duplicateSlides() }
        case .deleteSlide: m.edit { $0.deleteSlides() }
        case .hideSlide: let on = !m.slide.isHidden; m.edit { $0.setHidden(on) }
        case .slideUp: m.edit { $0.moveSlides(by: -1) }
        case .slideDown: m.edit { $0.moveSlides(by: 1) }
        case .nextSlide: m.edit { $0.goTo($0.index + 1) }
        case .previousSlide: m.edit { $0.goTo($0.index - 1) }
        case .present: Presenter.start(m, fromStart: true, rehearse: false)
        case .presentHere: Presenter.start(m, fromStart: false, rehearse: false)
        case .rehearse: Presenter.start(m, fromStart: false, rehearse: true)
        case .overview: m.isOverview.toggle()
        case .notes: m.desk.kept.showsNotes.toggle()
        case .zoomIn: m.canvas.zoom(to: m.canvas.zoom * 1.25)
        case .zoomOut: m.canvas.zoom(to: m.canvas.zoom / 1.25)
        case .actualSize: m.canvas.zoom(to: 1)
        case .fit: m.canvas.fit()
        }
    }
    static let sizes: [Double] = [8, 9, 10, 11, 12, 14, 16, 18, 20, 24, 28, 32, 36, 40, 44, 48, 54, 60, 66, 72, 80, 96, 120, 160, 200, 300, 400]
    private static func step(_ s: Double, _ by: Int) -> Double { by > 0 ? sizes.first { $0 > s + 0.01 } ?? s : sizes.last { $0 < s - 0.01 } ?? s }

    static func choosePictures(_ m: DeckModel, replacing id: ID? = nil) {
        guard let w = m.window, m.desk.isReal else { return }
        let p = NSOpenPanel()
        p.allowedContentTypes = [.image]
        p.allowsMultipleSelection = id == nil
        p.beginSheetModal(for: w) { a in
            guard a == .OK else { return }
            for f in p.urls {
                guard let d = CanvasView.contents(f) else { m.say("“\(f.lastPathComponent)” cannot be added", "It is not a picture, or it is larger than 200 MB."); continue }
                if let id { m.attempt("The picture cannot be added") { try $0.replacePicture(id, d) } } else { m.canvas.add(picture: d) }
            }
        }
    }

    func isOn(_ m: DeckModel) -> Bool? {
        switch self {
        case .snap: m.desk.kept.snaps
        case .notes: m.desk.kept.showsNotes
        case .overview: m.isOverview
        case .numbers: m.editor.hasNumbers
        case .hideSlide: m.slide.isHidden
        case .bold: Self.all(m) { $0.bold }
        case .italic: Self.all(m) { $0.italic }
        case .underline: Self.all(m) { $0.underline }
        case .left: Self.all(m) { $0.align == .left }
        case .centre: Self.all(m) { $0.align == .centre }
        case .right: Self.all(m) { $0.align == .right }
        case .bullets: Self.all(m) { $0.list == .bullet }
        case .numbered: Self.all(m) { $0.list == .number }
        default: nil
        }
    }
    private static func all(_ m: DeckModel, _ f: (Look) -> Bool) -> Bool { let l = m.looks; return !l.isEmpty && l.allSatisfy(f) }

    func item() -> NSMenuItem {
        // With ⇧ a capital letter: the self-test’s made-up key events only match those
        let key = shortcut?.0 ?? "", i = NSMenuItem(title: title, action: #selector(AppDelegate.command(_:)), keyEquivalent: shortcut?.1.contains(.shift) == true ? key.uppercased() : key)
        i.keyEquivalentModifierMask = shortcut?.1 ?? []
        i.target = delegate
        i.tag = rawValue
        return i
    }

    static func menus(recent: NSMenu) -> [NSMenuItem] {
        func menu(_ title: String, _ all: [Command?]) -> NSMenuItem {
            let m = NSMenu(title: title), holder = NSMenuItem()
            all.forEach { m.addItem($0?.item() ?? .separator()) }
            holder.submenu = m
            return holder
        }
        let file = menu("File", [.newWindow, .open, nil, .save, .saveAs, .goBack, .earlier, nil, .export, .print])
        let last = NSMenuItem(title: "Open Recent", action: nil, keyEquivalent: "")
        last.submenu = recent
        file.submenu!.insertItem(last, at: 2)
        let insert = menu("Insert", [.text, .picture, .table, nil, .bars, .lineChart, .pie, nil, .line, .arrow, nil, .numbers]), shapes = NSMenuItem(title: "Shape", action: nil, keyEquivalent: "")
        shapes.submenu = NSMenu(title: "Shape")
        for (n, f) in Figure.offered.enumerated() {
            let i = NSMenuItem(title: f.title, action: #selector(AppDelegate.addShape(_:)), keyEquivalent: "")
            i.target = delegate; i.tag = n
            shapes.submenu!.addItem(i)
        }
        insert.submenu!.insertItem(shapes, at: 1)
        return [file, insert,
                menu("Format", [.bold, .italic, .underline, nil, .larger, .smaller, nil, .left, .centre, .right, nil, .bullets, .numbered, .deeper, .higher]),
                menu("Arrange", [.toFront, .forward, .backward, .toBack, nil, .group, .ungroup, nil, .alignLeft, .alignMiddle, .alignRight, nil, .alignTop, .alignCentre, .alignBottom, nil, .spreadAcross, .spreadDown, nil, .flipAcross, .flipDown, nil, .snap]),
                menu("Slide", [.newSlide, .duplicateSlide, .deleteSlide, nil, .slideUp, .slideDown, .hideSlide, nil, .nextSlide, .previousSlide]),
                menu("Present", [.present, .presentHere, .rehearse]),
                menu("View", [.overview, .notes, nil, .zoomIn, .zoomOut, .actualSize, .fit])]
    }
    static func context(for m: DeckModel) -> NSMenu {
        let menu = NSMenu(), isEmpty = m.editor.selection.isEmpty
        let all: [Command?] = isEmpty ? [.text, .picture, .table, .bars, nil, .newSlide, .fit] : [.duplicate, .delete, nil, .group, .ungroup, nil, .toFront, .forward, .backward, .toBack]
        for c in all { menu.addItem(c?.item() ?? .separator()) }
        menu.insertItem(NSMenuItem(title: "Paste", action: #selector(CanvasView.paste(_:)), keyEquivalent: ""), at: 0)
        if !isEmpty { menu.insertItem(NSMenuItem(title: "Copy", action: #selector(CanvasView.copy(_:)), keyEquivalent: ""), at: 0) }
        return menu
    }
}
