import AppKit
import NovrinKit
import NovrinUI
import SlidesCore
import UniformTypeIdentifiers

/// One window with one presentation.
@MainActor final class DeckWindow: NSObject, NSWindowDelegate {
    let model: DeckModel
    let window: NSWindow
    /// Its question is on the screen, or its answer is being carried out.
    private var isAsking = false

    init(_ model: DeckModel) {
        self.model = model
        window = AppWindow.make(title: "Novrin Slides", minimum: NSSize(width: 1040, height: 640), content: RootView(model: model))
        super.init()
        window.isRestorable = false
        window.title = model.title
        window.delegate = self
        model.window = window
    }
    /// The red button and ⌘W: first the question, then it closes.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard !isAsking else { return false }
        Task { if await Self.ready([self]) { await shut() } }
        return false
    }
    /// Asks each window until none has anything that would be lost: while one asks, work can go on in the others.
    static func ready(_ all: @autoclosure () -> [DeckWindow]) async -> Bool {
        while let w = all().first(where: { !$0.model.mayGo }) {
            // Asked already, by its own red button
            if w.isAsking { try? await Task.sleep(for: .milliseconds(50)); continue }
            w.isAsking = true
            let isFine = await w.model.readyToClose()
            w.isAsking = false
            guard isFine else { all().forEach { $0.model.staysOpen() }; return false }
        }
        // Out of reach from now on
        all().forEach { $0.window.orderOut(nil) }
        return true
    }
    func shut() async {
        model.presenter?.end()
        await model.close()
        window.close()
        delegate.windows.removeAll { $0 === self }
    }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation, NSMenuDelegate {
    private(set) var desk: Desk!
    var windows: [DeckWindow] = []
    private var waiting: [URL] = []
    private let recentMenu = NSMenu(title: "Open Recent")
    private var isQuitting = false
    private var opening: Task<Void, Never>?

    /// The one in front, or the one a sheet belongs to.
    var front: DeckModel? {
        let key = NSApp.keyWindow?.sheetParent ?? NSApp.keyWindow ?? NSApp.mainWindow
        return (windows.first { $0.window === key } ?? (windows.count == 1 ? windows.first : nil))?.model
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        desk = Demo.desk() ?? Desk(folder: AppFolder(app: "Novrin Slides"))
        #else
        desk = Desk(folder: AppFolder(app: "Novrin Slides"))
        #endif
        recentMenu.delegate = self
        NSApp.mainMenu = menu()
        #if DEBUG
        if Snapshot.runIfAsked(self) || SelfTest.runIfAsked(self) { return }
        #endif
        Task {
            await bringBack()
            await open(waiting)
            waiting = []
            if windows.isEmpty { newWindow() }
            NSApp.activate()
        }
    }

    // MARK: Windows

    @discardableResult func newWindow(shown: Bool = true) -> DeckWindow {
        let m = DeckModel(desk), w = DeckWindow(m)
        m.isOpenElsewhere = { [weak self, weak m] url in self?.windows.contains { $0.model !== m && $0.model.file.map { Self.isSame($0, url) } == true } == true }
        if let last = windows.last?.window { w.window.setFrameTopLeftPoint(NSPoint(x: last.frame.minX + 24, y: last.frame.maxY - 24)) }
        windows.append(w)
        if shown { w.window.makeKeyAndOrderFront(nil) }
        return w
    }
    private static func isSame(_ a: URL, _ b: URL) -> Bool {
        let x = a.resolvingSymlinksInPath(), y = b.resolvingSymlinksInPath()
        if x.path == y.path { return true }
        func number(_ u: URL) -> (any NSObjectProtocol)? { try? u.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier }
        return number(x).map { $0.isEqual(number(y)) } ?? false
    }

    /// One after the other, so that a file asked for twice does not get two windows.
    func open(_ files: [URL]) async {
        let before = opening
        let mine = Task { await before?.value; await self.openNow(files) }
        opening = mine
        await mine.value
    }
    private func openNow(_ files: [URL]) async {
        for f in files where f.isFileURL {
            if let there = windows.first(where: { $0.model.file.map { Self.isSame($0, f) } == true }) { there.window.makeKeyAndOrderFront(nil); continue }
            let isFree = windows.last?.model.isUntouched == true
            let w = isFree ? windows.last! : newWindow(shown: false)
            do {
                try await w.model.open(f)
                w.window.title = w.model.title
                w.window.makeKeyAndOrderFront(nil)
            } catch is CancellationError {
                // Its window was closed meanwhile
            } catch {
                if !isFree { await w.shut() }
                let host = isFree ? w : windows.last ?? newWindow()
                host.window.makeKeyAndOrderFront(nil)
                host.model.say("“\(f.lastPathComponent)” cannot be opened", "\((error as? Trouble)?.text ?? error.localizedDescription) The file was not touched.")
            }
        }
    }
    func application(_ application: NSApplication, open urls: [URL]) {
        guard desk != nil, !windows.isEmpty else { waiting += urls; return }
        Task { await open(urls) }
    }
    func askToOpen() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [FileFormat.ending, "pptx", "pptm"].compactMap { UTType(filenameExtension: $0) }
        p.allowsMultipleSelection = true
        p.begin { [weak self] answer in if answer == .OK { let all = p.urls; Task { await self?.open(all) } } }
    }
    func showEarlier() {
        let folder = desk.folder.file("Earlier versions")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if desk.isReal { NSWorkspace.shared.open(folder) }
    }

    /// What a crash left is opened again.
    func bringBack() async {
        guard let box = desk.safety else { return }
        for found in box.leftBehind() {
            // Shown only when everything is in it
            let w = newWindow(shown: false)
            defer { if windows.contains(where: { $0 === w }) { w.window.makeKeyAndOrderFront(nil) } }
            switch found.content {
            case .success(let copy):
                if await w.model.restore(copy) { box.discard(found) }
                w.window.title = w.model.title
                w.model.say("Brought back", "The app did not close properly last time. This is your presentation as it was then.")
            case .failure(let t):
                let place = (try? box.setAside(found, in: desk.folder.file("Unreadable"))) ?? found.url
                w.model.say("A safety copy cannot be read", "\(t.text) It is kept at \(place.path(percentEncoded: false)).", actions: [.init(title: "Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([place]) }])
            }
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) { for w in windows { Task { await w.model.look() } } }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool { if !hasVisibleWindows, desk != nil, windows.isEmpty { newWindow() }; return true }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !windows.isEmpty else { return .terminateNow }
        guard !isQuitting else { return .terminateCancel }
        // A question behind a presentation could not be seen
        windows.forEach { $0.model.presenter?.end() }
        if windows.allSatisfy(\.model.isAtRest) { return .terminateNow }
        isQuitting = true
        // Not terminateLater: that would stop the windows' own questions from being drawn on some systems
        Task {
            // Only when every window said yes is anything given up
            if await DeckWindow.ready(self.windows) {
                for w in windows { await w.shut() }
                isQuitting = false
                // A window opened in the last moment is asked again
                NSApp.terminate(nil)
            } else { isQuitting = false }
        }
        return .terminateCancel
    }

    // MARK: Menu

    private func menu() -> NSMenu {
        let main = MainMenu.make(app: "Novrin Slides", extra: Command.menus(recent: recentMenu))
        guard let edit = main.items.first(where: { $0.submenu?.title == "Edit" }), let e = edit.submenu else { return main }
        // File, Edit, then ours
        main.removeItem(edit)
        main.insertItem(edit, at: 2)
        e.item(withTitle: "Undo")?.action = #selector(undoSlides(_:))
        e.item(withTitle: "Redo")?.action = #selector(redoSlides(_:))
        e.item(withTitle: "Redo")?.keyEquivalent = "Z"
        if let n = e.items.firstIndex(where: { $0.title == "Paste" }) {
            e.insertItem(Command.duplicate.item(), at: n + 1)
            e.insertItem(Command.delete.item(), at: n + 2)
        }
        return main
    }
    private var isTyping: Bool { NSApp.keyWindow?.firstResponder is NSText }

    @objc func command(_ sender: NSMenuItem) {
        guard let c = Command(rawValue: sender.tag) else { return }
        switch c {
        case .newWindow: newWindow()
        case .open: askToOpen()
        case .earlier: showEarlier()
        default: if let m = front { c.run(m) }
        }
    }
    @objc func addShape(_ sender: NSMenuItem) {
        guard let m = front, Command.text.isPossible(m), Figure.offered.indices.contains(sender.tag) else { return }
        m.canvas.finish()
        m.edit { $0.addShape(Figure.offered[sender.tag]) }
    }
    /// The text on the slide and the notes belong to the presentation's own undo. Only other fields have one of their own.
    private var field: UndoManager? {
        guard let t = NSApp.keyWindow?.firstResponder as? NSTextView, t.allowsUndo else { return nil }
        return t.undoManager
    }
    @objc func undoSlides(_ sender: Any?) {
        if let field { field.undo(); return }
        guard let m = front, m.sheet == nil, m.presenter == nil else { return }
        if m.canvas.isBusy { m.canvas.finish() }
        m.edit { $0.undo() }
    }
    @objc func redoSlides(_ sender: Any?) {
        if let field { field.redo(); return }
        guard let m = front, m.sheet == nil, m.presenter == nil else { return }
        if m.canvas.isBusy { m.canvas.finish() }
        m.edit { $0.redo() }
    }
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(undoSlides(_:)):
            item.title = field != nil ? "Undo" : front?.editor.undos.last.map { "Undo \($0.title)" } ?? "Undo"
            return field?.canUndo == true || field == nil && front?.presenter == nil && front?.editor.undos.isEmpty == false
        case #selector(redoSlides(_:)):
            item.title = field != nil ? "Redo" : front?.editor.redos.last.map { "Redo \($0.title)" } ?? "Redo"
            return field?.canRedo == true || field == nil && front?.presenter == nil && front?.editor.redos.isEmpty == false
        case #selector(command(_:)):
            guard let c = Command(rawValue: item.tag) else { return false }
            if let m = front, let on = c.isOn(m) { item.state = on ? .on : .off }
            if c == .delete, isTyping { return false }
            return c.isPossible(front)
        case #selector(addShape(_:)): return Command.text.isPossible(front)
        default: return true
        }
    }
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        for f in desk?.recent ?? [] {
            let i = NSMenuItem(title: f.deletingPathExtension().lastPathComponent, action: #selector(openRecent(_:)), keyEquivalent: "")
            i.target = self
            i.representedObject = f
            i.toolTip = f.path
            menu.addItem(i)
        }
        if menu.items.isEmpty { menu.addItem(NSMenuItem(title: "Nothing yet", action: nil, keyEquivalent: "")) }
    }
    @objc private func openRecent(_ sender: NSMenuItem) { if let f = sender.representedObject as? URL { Task { await open([f]) } } }
}

IconExport.runIfAsked(emblem: .slides, palette: .orange)
let delegate = AppDelegate()
NSApplication.shared.delegate = delegate
NSApp.setActivationPolicy(.regular)
NSApp.run()
