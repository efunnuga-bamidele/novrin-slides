import AppKit
import NovrinKit
import Observation
import SlidesCore

/// One presentation in one window: the editor, its file, and saving by itself.
@MainActor @Observable final class DeckModel {
    enum SheetKind: Identifiable, Equatable { case export, print, chart(ID); var id: String { "\(self)" } }

    @ObservationIgnored let desk: Desk
    @ObservationIgnored let id = UUID().uuidString
    private(set) var editor: Editor { didSet { if editor.deck != oldValue.deck { changed() }; canvas.refresh() } }
    /// The start page with the themes is shown.
    private(set) var isStarting = true
    var isOverview = false { didSet { if isOverview { canvas.finish(); isListFirst = true; window?.makeFirstResponder(canvas) } } }
    /// Copy, delete and so on mean the slides in the list, not the things on the slide.
    var isListFirst = false
    /// Where writing goes on; nil when nothing is being written.
    var caret: Caret?
    var notices: [Notice] = []
    var sheet: SheetKind?
    /// Shown in the toolbar; the canvas keeps the truth.
    var zoom: CGFloat = 1
    var presenter: Presenter?
    @ObservationIgnored let thumbs = Thumbs()

    private(set) var file: URL?
    private(set) var title = "Untitled"
    /// What the file is. Only one of our own is written by itself.
    private(set) var kind = Opened.Kind.own
    /// Whether ⌘S may write into the file. Not into one with macros, and not into templates and the like: they would become something else.
    private var isWritable: Bool { kind == .own || kind == .powerPoint && file?.pathExtension.lowercased() == "pptx" }
    /// What the PowerPoint file has that would be gone after saving.
    private(set) var losses: [Loss] = []
    @ObservationIgnored private var stamp: Stamp?
    @ObservationIgnored private var bookmark: Data?
    /// Our changes must not go into the file until the user has decided.
    @ObservationIgnored private var isBlocked = false
    @ObservationIgnored private var keepOld = true
    @ObservationIgnored private var opened: Deck?
    /// Brought back after a crash: it is nowhere else, even without a change.
    @ObservationIgnored private var isRescued = false

    /// Counts changes. `saved` is the last one in the file, `safe` the last one in the file or in a safety copy.
    private(set) var revision = 0
    private(set) var saved = 0
    private(set) var safe = 0
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var running: Task<Void, Never>?
    @ObservationIgnored private var hasSafetyCopy = false
    @ObservationIgnored private(set) var isClosed = false

    @ObservationIgnored lazy var canvas = CanvasView(self)
    /// The field with the notes, while it is there.
    @ObservationIgnored weak var notes: NotesKeeper?
    /// The window for questions. Tests answer in place of the panels and questions.
    @ObservationIgnored weak var window: NSWindow?
    @ObservationIgnored var choosePlace: (@MainActor (_ name: String, _ endings: [String]) async -> URL?)?
    @ObservationIgnored var answerClosing: (@MainActor () -> NSApplication.ModalResponse)?
    @ObservationIgnored var answerLosses: (@MainActor ([Loss]) -> NSApplication.ModalResponse)?
    /// Files that are being written because somebody asked. The app must not quit in the middle of one.
    @ObservationIgnored private var jobs = 0
    /// Another window that has this file open.
    @ObservationIgnored var isOpenElsewhere: @MainActor (URL) -> Bool = { _ in false }

    init(_ desk: Desk) {
        self.desk = desk
        editor = Editor(Deck())
        if desk.safety == nil { say("Safety copies cannot be written", "The app cannot write into its own folder. Save your presentation in a file, and save often.") }
    }

    /// A file is being read for this window. Another one must not take it meanwhile.
    @ObservationIgnored private var isExpecting = false
    var isUntouched: Bool { isStarting && !isExpecting && !isClosed }
    var deck: Deck { editor.deck }
    var slide: Slide { editor.slide }
    /// For the title: what is with the file.
    var state: String {
        if file == nil { return revision == 0 ? "" : "Not in a file yet" }
        if saved == revision { return "Saved" }
        return kind == .own ? "Saving…" : "Changed. Save with ⌘S"
    }

    func edit(_ body: (inout Editor) -> Void) {
        var e = editor
        body(&e)
        editor = e
    }
    func say(_ title: String, _ text: String, kind: Notice.Kind = .info, actions: [Notice.Action] = []) {
        if kind == .saving { notices.removeAll { $0.kind == .saving } }
        guard !notices.contains(where: { $0.title == title && $0.text == text }) else { return }
        notices.append(Notice(kind: kind, title: title, text: text, actions: actions))
    }
    /// For changes that can be refused, such as adding a picture.
    func attempt(_ what: String, _ body: (inout Editor) throws -> Void) {
        var e = editor
        do { try body(&e); editor = e } catch { say(what, Self.text(error)) }
    }
    static func text(_ e: any Error) -> String { (e as? Trouble)?.text ?? e.localizedDescription }

    // MARK: Starting and opening

    func start(with t: Theme) {
        guard isStarting else { return }
        editor = Editor(Deck(theme: t, slides: [Deck.newSlide(t.layout(.title))]))
        begun(revision: 0)
    }
    private func begun(revision r: Int) {
        revision = r; saved = 0; safe = 0
        isStarting = false
        opened = editor.deck
        canvas.slideChanged()
        if r > 0 { schedule() }
    }

    /// Throws what is wrong; nothing is changed then.
    func open(_ url: URL) async throws {
        let keeper = desk.keeper
        isExpecting = true
        defer { isExpecting = false }
        let (o, s) = try await Backstage.run { try keeper.open(url) }
        // A theme may have been clicked while a slow disk was read
        guard !isClosed else { throw CancellationError() }
        guard !isOpenElsewhere(url) else { throw Trouble.refused("It is open in another window.") }
        guard isStarting else { throw Trouble.refused("Another presentation was started in this window meanwhile. Open the file again.") }
        editor = Editor(o.deck)
        if o.isWhole {
            belongs(to: url, s, o.kind, o.losses)
            begun(revision: 0)
        } else {
            title = url.deletingPathExtension().lastPathComponent + " copy"
            begun(revision: 1)
            say("This is a copy", "“\(url.lastPathComponent)” has something in it that this version of the app does not know. It would be lost by saving, so the file stays as it is and you work on a copy.")
        }
        tell(o)
    }
    /// What of a PowerPoint file cannot be shown.
    private func tell(_ o: Opened) {
        let name = file?.lastPathComponent ?? title
        if !o.losses.isEmpty {
            say("Not everything in “\(name)” can be shown", "Novrin Slides does not know: \(Self.list(o.losses)). The file still has all of it. The app asks before it saves anything over it.")
        }
        if o.kind == .powerPointWithMacros { say("The macros were not run", "Novrin Slides never runs macros. A file with macros stays as it is: your changes are saved as another file.") }
        if !o.hints.isEmpty { say("Good to know", o.hints.joined(separator: " ")) }
        let missing = Set([o.deck.theme.headFont, o.deck.theme.bodyFont] + o.deck.slides.flatMap { $0.items.flatMap { $0.text.paragraphs.flatMap { $0.runs.compactMap(\.style.font) } } }).filter { !$0.hasPrefix("+") && !Fonts.isHere($0) }.sorted()
        if !missing.isEmpty { say("Some fonts are not on this Mac", "\(missing.prefix(6).joined(separator: ", "))\(missing.count > 6 ? " and \(missing.count - 6) more" : ""). Similar ones are shown in their place. The file keeps the names.") }
    }
    static func list(_ all: [Loss]) -> String {
        let t = all.prefix(12).map(\.text).joined(separator: "; ")
        return all.count > 12 ? t + "; and \(all.count - 12) more" : t
    }

    /// Brings back what a crash left. Its own safety copy is written before the old one goes.
    /// False when it could not be made safe here; the old copy has to stay then.
    func restore(_ copy: SafetyCopy) async -> Bool {
        let keeper = desk.keeper
        isExpecting = true
        defer { isExpecting = false }
        // First what takes time, then everything in one go: a window with half of it must never be seen or used
        var there: Opened?
        if let f = copy.file, let s = copy.stamp, let (o, now) = try? await Backstage.run({ try keeper.open(f) }), now == s, o.isWhole { there = o }
        guard isStarting, !isClosed else { return false }
        editor = Editor(copy.deck)
        title = copy.title
        isRescued = true
        if let f = copy.file, let s = copy.stamp {
            if let there, !isOpenElsewhere(f) { belongs(to: f, s, there.kind, there.losses) } else {
                title = f.deletingPathExtension().lastPathComponent + " (brought back)"
                say("The file is different now", "“\(f.lastPathComponent)” was changed or moved after the app stopped. Your last work is here as a new presentation; the file was not touched.")
            }
        }
        begun(revision: 1)
        _ = await inTurn { await self.putSafetyCopy() }
        // The first revision is what was brought back; the user may be further already
        return safe >= 1
    }

    private func belongs(to url: URL, _ s: Stamp, _ k: Opened.Kind, _ l: [Loss]) {
        file = url
        stamp = s
        kind = k
        losses = l
        title = url.deletingPathExtension().lastPathComponent
        bookmark = try? url.bookmarkData()
        isBlocked = false
        keepOld = true
        desk.note(url)
        window?.representedURL = url
        window?.title = title
    }

    // MARK: Saving by itself

    private func changed() {
        guard !isStarting else { return }
        revision += 1
        schedule()
    }
    /// Not put off by further changes: two seconds after the first one it is written.
    private func schedule() {
        guard timer == nil, !isClosed else { return }
        timer = Task { [weak self, delay = desk.saveDelay] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, !Task.isCancelled else { return }
            self.timer = nil
            await self.saveNow()
        }
    }

    /// Writes the last change into our own file, or else into a safety copy. One at a time.
    func saveNow() async { await inTurn { await self.write() } }
    /// Everything that touches the file or the safety copy waits for what is running.
    private func inTurn<T: Sendable>(_ body: @escaping @MainActor () async -> T) async -> T {
        let before = running
        let mine = Task { await before?.value; return await body() }
        running = Task { _ = await mine.value }
        return await mine.value
    }

    /// `asked`: the user pressed ⌘S, so a PowerPoint file may be written too.
    private func write(asked: Bool = false) async {
        guard !isClosed, revision > saved else { return }
        guard file != nil, !isBlocked, kind == .own || asked && isWritable else { await putSafetyCopy(); return }
        let r = revision, deck = editor.deck
        do {
            try await put(deck)
            saved = max(saved, r); safe = max(safe, r)
            // The file holds only what we know from now on
            losses = []
            notices.removeAll { $0.kind == .saving }
            if safe == revision { dropSafetyCopy() }
            if revision > r { schedule() }
        } catch {
            let isSafe = await putSafetyCopy()
            guard !isClosed else { return }
            explain(error as? Trouble ?? .refused(error.localizedDescription), isSafe)
        }
    }

    private func put(_ deck: Deck) async throws {
        guard let url = file, let known = stamp else { return }
        let keeper = desk.keeper, keep = keepOld, isOwn = kind == .own
        let data = try await Backstage.run { isOwn ? try FileFormat.encode(deck) : try PptxWriter.write(deck) }
        do {
            stamp = try await Backstage.run { try keeper.save(data, to: url, before: .this(known), keepOld: keep) }
        } catch Trouble.missing {
            // Moved or renamed in the Finder: go after it, but not into the Trash
            guard let now = follow(), now != url else { throw Trouble.missing }
            stamp = try await Backstage.run { try keeper.save(data, to: now, before: .this(known), keepOld: keep) }
            moved(to: now)
        }
        keepOld = false
        bookmark = file.flatMap { try? $0.bookmarkData() }
    }
    private func follow() -> URL? {
        var stale = false
        guard let bookmark, let now = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting], bookmarkDataIsStale: &stale),
              !now.pathComponents.contains(".Trash"), !now.pathComponents.contains(".Trashes"), !isOpenElsewhere(now) else { return nil }
        return now
    }
    private func moved(to url: URL) {
        file = url
        title = url.deletingPathExtension().lastPathComponent
        window?.representedURL = url
        window?.title = title
        desk.note(url)
    }

    private func explain(_ t: Trouble, _ isSafe: Bool) {
        let place = isSafe ? "Your work is in a safety copy." : "A safety copy could not be written either: your work is only in this window. Save it in another place now."
        let name = file?.lastPathComponent ?? title
        let saveAs = Notice.Action(title: "Save As…") { [weak self] in Task { await self?.saveAs() } }
        switch t {
        case .changed:
            isBlocked = true
            say("“\(name)” was changed by another program", "\(place) Which one do you want to go on with?", kind: .saving,
                actions: [.init(title: "Save Mine As…", run: saveAs.run), .init(title: "Show the File’s") { [weak self] in Task { await self?.loadFile() } }])
        case .missing:
            isBlocked = true
            say("“\(name)” is not there any more", "It was deleted, or its disk is not connected. \(place)\(isSafe ? " Save it in a new place." : "")", kind: .saving, actions: [saveAs])
        default:
            say("“\(name)” cannot be saved", "\(t.text) \(place)\(kind == .own ? " The app tries again with every change." : "")", kind: .saving, actions: [saveAs])
        }
    }

    /// False when the last change is safe nowhere.
    @discardableResult private func putSafetyCopy() async -> Bool {
        guard revision > safe else { return true }
        guard let box = desk.safety, !isClosed else { return false }
        let r = revision, id = id, copy = SafetyCopy(file: file, stamp: stamp, title: title, deck: editor.deck)
        do {
            hasSafetyCopy = true
            try await Backstage.run { try box.put(copy, for: id) }
            safe = max(safe, r)
            if revision > r { schedule() }
            return true
        } catch {
            say("The safety copy cannot be written", "\(Self.text(error)) Save your presentation in a file.", kind: .saving, actions: [.init(title: "Save As…") { [weak self] in Task { await self?.saveAs() } }])
            schedule()
            return false
        }
    }
    private func dropSafetyCopy() {
        guard hasSafetyCopy else { return }
        desk.safety?.remove(id)
        hasSafetyCopy = false
    }

    // MARK: Asked to save

    /// ⌘S: into the file, or asks where. A PowerPoint file that would lose something is only written after a yes.
    @discardableResult func save() async -> Bool {
        canvas.finish()
        guard !isStarting else { return false }
        if file == nil || isBlocked || !isWritable { return await saveAs() }
        if kind == .powerPoint, revision > saved, !losses.isEmpty {
            switch await askLosses() {
            case .alertFirstButtonReturn: return await saveAs(FileFormat.ending)
            case .alertThirdButtonReturn: break
            default: return false
            }
        }
        jobs += 1
        defer { jobs -= 1 }
        await inTurn { await self.write(asked: true) }
        return saved == revision
    }
    private func askLosses() async -> NSApplication.ModalResponse {
        if let answerLosses { return answerLosses(losses) }
        guard let window else { return .cancel }
        let a = NSAlert()
        a.messageText = "“\(file?.lastPathComponent ?? title)” would lose something"
        a.informativeText = "Novrin Slides does not know these things, and they would be gone from the PowerPoint file:\n\n\(losses.prefix(14).map { "• " + $0.text }.joined(separator: "\n"))\(losses.count > 14 ? "\n• and \(losses.count - 14) more" : "")\n\nSaving as a Novrin presentation leaves the PowerPoint file as it is. If you replace it, the file as it is now is kept in “Earlier Versions”."
        a.addButton(withTitle: "Save as Novrin Presentation…")
        a.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        a.addButton(withTitle: "Replace PowerPoint File").hasDestructiveAction = true
        return await a.beginSheetModal(for: window)
    }

    @discardableResult func saveAs(_ only: String? = nil) async -> Bool {
        canvas.finish()
        let pptx = "pptx", first = kind == .own ? FileFormat.ending : pptx
        guard !isStarting, let place = await ask(title, only.map { [$0] } ?? [first, first == pptx ? FileFormat.ending : pptx]) else { return false }
        if place.standardizedFileURL == file?.standardizedFileURL, !isBlocked, isWritable { return await save() }
        guard !isOpenElsewhere(place) else {
            say("“\(place.lastPathComponent)” is open", "It is open in another window. Choose another name, or close that window first.")
            return false
        }
        jobs += 1
        defer { jobs -= 1 }
        return await inTurn { await self.write(as: place) }
    }
    private func write(as place: URL) async -> Bool {
        let r = revision, deck = editor.deck, keeper = desk.keeper, isPptx = place.pathExtension.lowercased() == "pptx"
        do {
            let s = try await Backstage.run { try keeper.save(isPptx ? PptxWriter.write(deck) : FileFormat.encode(deck), to: place, before: .replace) }
            belongs(to: place, s, isPptx ? .powerPoint : .own, [])
            // The file holds our own work from the start
            keepOld = false
            saved = r; safe = max(safe, r)
            notices.removeAll { $0.kind == .saving }
            if revision == r { dropSafetyCopy() } else { schedule() }
            return true
        } catch {
            say("“\(place.lastPathComponent)” cannot be saved", Self.text(error))
            return false
        }
    }

    /// Asks for a place. With several endings the user chooses one below the name.
    func ask(_ name: String, _ endings: [String]) async -> URL? {
        if let choosePlace { return await choosePlace(name, endings) }
        guard let window else { return nil }
        let p = NSSavePanel(), chooser = EndingChooser(p, endings)
        p.nameFieldStringValue = name
        p.canCreateDirectories = true
        let answer = await p.beginSheetModal(for: window)
        withExtendedLifetime(chooser) {}
        return answer == .OK ? p.url : nil
    }

    /// Shows what is in the file instead of ours. ⌘Z brings ours back.
    /// With `only` not when something was changed since then.
    @discardableResult func loadFile(only expected: Int? = nil) async -> Bool {
        if expected == nil { canvas.finish() }
        return await inTurn { await self.takeFile(expected) }
    }
    private func takeFile(_ expected: Int?) async -> Bool {
        guard let url = file else { return false }
        let keeper = desk.keeper
        do {
            let (o, s) = try await Backstage.run { try keeper.open(url) }
            guard o.isWhole else { throw Trouble.refused("It has something in it that this version of the app does not know.") }
            guard !isClosed, file == url, expected == nil || expected == revision && caret == nil && !canvas.isBusy else { return false }
            canvas.finish()
            edit { $0.replaceAll(o.deck, title: "Show the File’s") }
            stamp = s
            kind = o.kind; losses = o.losses
            bookmark = try? url.bookmarkData()
            isBlocked = false
            keepOld = true
            saved = revision; safe = revision
            timer?.cancel(); timer = nil
            notices.removeAll { $0.kind == .saving }
            dropSafetyCopy()
            tell(o)
            return true
        } catch {
            say("“\(url.lastPathComponent)” was changed and cannot be shown", "\(Self.text(error)) What you see here is as it was before.")
            return false
        }
    }

    /// When the app comes to the front: somebody else may have changed the file.
    func look() async {
        guard let url = file, let known = stamp, !isBlocked, saved == revision, presenter == nil else { return }
        let keeper = desk.keeper
        do {
            let same = try await Backstage.run { try keeper.isUnchanged(url, known) }
            guard !same, saved == revision, stamp == known, file == url, !isClosed else { return }
            guard await loadFile(only: saved) else { return }
            say("“\(url.lastPathComponent)” was changed by another program", "The new contents are shown. ⌘Z brings back what was here.")
        } catch {
            guard case .missing? = error as? Trouble, let now = follow(), now != url else { return }
            moved(to: now)
        }
    }

    var canGoBack: Bool { !isStarting && revision > 0 && opened != nil && opened != editor.deck }
    /// As it was when it was opened. Can be undone.
    func goBack() { canvas.finish(); if let opened { edit { $0.replaceAll(opened, title: "Go Back") } } }

    // MARK: Closing

    /// The revision the user agreed to lose.
    @ObservationIgnored private var givenUp: Int?
    /// Nothing was done with it: a new one without a change, or a file only looked at.
    private var isNothing: Bool { file == nil && !isRescued && opened == editor.deck }
    /// Whether closing at this moment loses nothing the user has not agreed to. Work may have gone on since `readyToClose`.
    var mayGo: Bool { jobs == 0 && (isStarting || caret == nil && !canvas.isBusy && notes?.isComposing != true && (saved == revision || givenUp == revision || isNothing)) }
    /// The closing was called off, and with it what was agreed.
    func staysOpen() { givenUp = nil }

    /// Asks when something would be lost. True when the window may go, if `mayGo` still says so.
    func readyToClose() async -> Bool {
        presenter?.end()
        canvas.finish()
        await running?.value
        while jobs > 0 { try? await Task.sleep(for: .milliseconds(30)) }
        guard !isStarting, revision > saved, !isNothing else { return true }
        if file != nil, !isBlocked, kind == .own { await saveNow(); if saved == revision { return true } }
        if let answerClosing { return await closing(answerClosing()) }
        guard let window else { return false }
        let a = NSAlert(), isPptx = file != nil && kind != .own && !isBlocked
        a.messageText = file == nil ? "Save “\(title)” in a file?" : isPptx ? "Save your changes to “\(title)”?" : "“\(title)” is not saved"
        a.informativeText = file == nil ? "Without a file this presentation is gone when you close it." : isPptx ? "They are not in the PowerPoint file yet, and are gone when you close it without saving." : "Your last changes could not be written into its file. They are gone when you close it without saving."
        a.addButton(withTitle: isPptx && losses.isEmpty && isWritable ? "Save" : "Save…")
        a.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
        let away = a.addButton(withTitle: "Don’t Save")
        away.hasDestructiveAction = true
        away.keyEquivalent = "d"
        away.keyEquivalentModifierMask = .command
        window.makeKeyAndOrderFront(nil)
        return await closing(a.beginSheetModal(for: window))
    }
    private func closing(_ answer: NSApplication.ModalResponse) async -> Bool {
        switch answer {
        case .alertFirstButtonReturn: return await save()
        case .alertThirdButtonReturn: givenUp = revision; return true
        default: return false
        }
    }
    /// Nothing to ask and nothing to write: the app may quit at once, also when the Mac shuts down.
    var isAtRest: Bool { jobs == 0 && (isStarting || saved == revision && !hasSafetyCopy && caret == nil && notes?.isComposing != true) }
    /// Only when `mayGo`, with no wait in between. The safety copy is gone when this returns; otherwise one that was given up would come back at the next start.
    func close() async {
        isClosed = true
        timer?.cancel()
        await running?.value
        dropSafetyCopy()
    }

    // MARK: Export

    struct ExportChoice: Equatable {
        enum Format: String, CaseIterable { case pdf = "PDF", png = "Pictures", pptx = "PowerPoint" }
        var format = Format.pdf, page = Export.Page.slide, onlyThis = false, hidden = false, width = 1_920
    }
    var exportChoice = ExportChoice()

    func export(_ c: ExportChoice) async {
        canvas.finish()
        let deck = editor.deck, title = title, index = editor.index, numbers = c.onlyThis ? [index] : Export.numbers(deck, hidden: c.hidden)
        guard !numbers.isEmpty else { say("There is nothing to export", "All slides are hidden. Show one, or export the hidden ones too."); return }
        let isMany = c.format == .png && !c.onlyThis
        guard let place = await ask(c.format == .png && c.onlyThis ? "\(title) \(index + 1)" : title, isMany ? [] : [c.format == .pdf ? "pdf" : c.format == .png ? "png" : "pptx"]) else { return }
        jobs += 1
        defer { jobs -= 1 }
        do {
            let keeper = desk.keeper
            if c.format == .pptx, isOpenElsewhere(place) || place.standardizedFileURL == file?.standardizedFileURL { throw Trouble.refused("This file is open. Choose another name.") }
            try await Backstage.run {
                switch c.format {
                case .pdf: try Export.pdf(deck, numbers, c.page, title: title).write(to: place, options: .atomic)
                case .pptx: _ = try keeper.save(PptxWriter.write(deck), to: place, before: .replace)
                case .png where !isMany: try Export.png(deck, index, width: c.width).write(to: place, options: .atomic)
                case .png:
                    // A folder of its own. One that is there already is not touched.
                    do { try FileManager.default.createDirectory(at: place, withIntermediateDirectories: false) } catch CocoaError.fileWriteFileExists { throw Trouble.refused("There is something with this name already. Choose another name for the folder.") }
                    let digits = max(2, String(deck.slides.count).count)
                    for n in numbers { try autoreleasepool { try Export.png(deck, n, width: c.width).write(to: place.appendingPathComponent("Slide \(String(format: "%0\(digits)d", n + 1)).png"), options: .atomic) } }
                }
            }
        } catch { say("“\(place.lastPathComponent)” could not be written", Self.text(error)) }
    }

    // MARK: Text of what is picked

    /// The things whose text the buttons change: the one being written, or all that are picked.
    var looks: [Look] {
        if let k = caret, let i = editor.item(k.item) {
            let (t, levels, fixed) = text(of: i, k.cell)
            return t.looks(k.range, levels, fixed: fixed, caret: k.range.isEmpty ? k.style : nil)
        }
        return editor.picked.flatMap { i -> [Look] in
            if let t = i.table { return t.cells.indices.flatMap { r in t.cells[r].flatMap { $0.text.looks(nil, deck.theme.free, fixed: TableArt.look(t, r, deck.theme)) } } }
            return i.takesText ? i.text.looks(nil, deck.levels(i, slide), caret: i.text.isEmpty ? editor.startStyle(i) : nil) : []
        }
    }
    func text(of i: Item, _ cell: Cell?) -> (RichText, [LevelStyle], (Colour, Bool)?) {
        if let c = cell, let t = i.table, t.cells.indices.contains(c.row), t.cells[c.row].indices.contains(c.column) { return (t.cells[c.row][c.column].text, deck.theme.free, TableArt.look(t, c.row, deck.theme)) }
        return (i.text, deck.levels(i, slide), nil)
    }
    func format(_ title: String, key: String? = nil, _ body: @escaping (inout RunStyle, LevelStyle) -> Void) {
        if canvas.writer != nil { canvas.writer!.format(title, key: key, body) } else { edit { $0.formatText(title, key: key) { t, l in t.format(nil, l, body) } } }
    }
    func formatParagraphs(_ title: String, _ body: @escaping (inout RichText, Range<Int>?, [LevelStyle]) -> Void) {
        if canvas.writer != nil { canvas.writer!.formatParagraphs(title, body) } else { edit { $0.formatText(title) { t, l in body(&t, nil, l) } } }
    }
}

struct Cell: Equatable { var row, column: Int }
/// Where something is being written.
struct Caret: Equatable { var item: ID; var cell: Cell?; var range: Range<Int>; var style: RunStyle }

/// The choice of format below the name in the save panel.
@MainActor private final class EndingChooser: NSObject {
    let panel: NSSavePanel, endings: [String]
    init(_ p: NSSavePanel, _ e: [String]) {
        panel = p; endings = e
        super.init()
        if let first = e.first { p.allowedContentTypes = [.init(filenameExtension: first) ?? .data] }
        guard e.count > 1 else { return }
        let b = NSPopUpButton(frame: NSRect(x: 70, y: 10, width: 250, height: 26))
        b.addItems(withTitles: e.map { $0 == "pptx" ? "PowerPoint (.pptx)" : "Novrin presentation" })
        b.target = self
        b.action = #selector(choose(_:))
        let label = NSTextField(labelWithString: "Format:")
        label.frame = NSRect(x: 12, y: 15, width: 56, height: 17)
        label.alignment = .right
        let v = NSView(frame: NSRect(x: 0, y: 0, width: 340, height: 46))
        v.addSubview(label); v.addSubview(b)
        p.accessoryView = v
    }
    @objc func choose(_ b: NSPopUpButton) { panel.allowedContentTypes = [.init(filenameExtension: endings[b.indexOfSelectedItem]) ?? .data] }
}
