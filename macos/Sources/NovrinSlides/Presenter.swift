import AppKit
import NovrinUI
import Observation
import QuartzCore
import SlidesCore
import SwiftUI

/// A presentation that is running: on a whole screen, with the presenter's view on another one, or both in windows to rehearse.
/// It shows the slides as they were when it began. Drawing happens beside the window, so a key always works at once, above all Esc.
@MainActor @Observable final class Presenter {
    let deck: Deck
    let isRehearsal: Bool
    private(set) var show: Show
    /// Slides that are drawn already, by their number.
    private(set) var images: [Int: CGImage] = [:]
    @ObservationIgnored private var coming: Set<Int> = []
    @ObservationIgnored private weak var model: DeckModel?
    @ObservationIgnored private(set) var stage: StageWindow?
    @ObservationIgnored private(set) var desk: PresenterWindow?
    @ObservationIgnored private var options: NSApplication.PresentationOptions?
    @ObservationIgnored private var awake: (any NSObjectProtocol)?
    @ObservationIgnored private var watchers: [any NSObjectProtocol] = []
    @ObservationIgnored private var monitor: Any?
    /// What the slides' window shows or is about to.
    @ObservationIgnored private var showing: Show.Screen?
    @ObservationIgnored private let width: Int
    private var began = Date()
    private var before = 0.0
    private(set) var isPaused = false

    /// The self-test: covers the screen as in earnest, but nobody sees it, and Dock and menu bar stay.
    static var coversUnseen = false

    /// Only one at a time: Dock, menu bar, screen and Esc belong to it.
    private(set) static weak var running: Presenter?
    /// Draws a slide. The self-test lets it fail.
    static var paint: @Sendable (Slide, Deck, Int, Int) -> CGImage? = { Painter().image($0, $1, number: $2, width: $3) }

    /// Where things go: the slides to a screen on which the window is not, the presenter's view to the one where it is.
    static func places(_ count: Int, window: Int) -> (slides: Int, notes: Int?) { count > 1 ? (window == 0 ? 1 : 0, min(window, count - 1)) : (0, nil) }

    @discardableResult static func start(_ m: DeckModel, fromStart: Bool, rehearse: Bool) -> Presenter? {
        guard m.presenter == nil, !m.isStarting else { return nil }
        guard running == nil else { m.say("Another presentation is running", "Only one can run at a time. End it with Esc first."); return nil }
        m.canvas.finish()
        let hidden = m.deck.slides.map(\.isHidden), show = Show(hidden, from: fromStart ? 0 : m.editor.index)
        guard !show.isOver else { m.say("There is nothing to show", "All slides are hidden. Show one first, in the menu Slide."); return nil }
        let p = Presenter(m, show, rehearse)
        m.presenter = p
        running = p
        p.open(m)
        return p
    }
    private init(_ m: DeckModel, _ s: Show, _ rehearse: Bool) {
        model = m
        deck = m.deck
        show = s
        // A demo or test never takes the screen
        isRehearsal = rehearse || !m.desk.isReal && !Self.coversUnseen
        let screens = NSScreen.screens, at = Self.places(screens.count, window: screens.firstIndex { $0 === m.window?.screen } ?? 0).slides
        width = isRehearsal || screens.isEmpty ? 1_920 : Int(min(3_840, max(640, screens[at].frame.width * screens[at].backingScaleFactor)))
    }

    private func open(_ m: DeckModel) {
        let screens = NSScreen.screens, at = Self.places(screens.count, window: screens.firstIndex { $0 === m.window?.screen } ?? 0)
        let isQuiet = !m.desk.isReal
        if isRehearsal || screens.isEmpty {
            let area = (m.window?.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800), w = min(640, area.width * 0.45), h = w * deck.height / deck.width
            stage = StageWindow(self, NSRect(x: area.maxX - w - 20, y: area.maxY - h - 50, width: w, height: h), isWhole: false)
            desk = PresenterWindow(self, NSRect(x: area.minX + 20, y: area.minY + 20, width: min(1000, area.width - 40), height: min(680, area.height - 60)))
        } else {
            stage = StageWindow(self, screens[at.slides].frame, isWhole: true)
            if let n = at.notes { desk = PresenterWindow(self, screens[n].visibleFrame) }
            if !isQuiet {
                options = NSApp.presentationOptions
                NSApp.presentationOptions = [.autoHideDock, .autoHideMenuBar]
            }
        }
        for w in [stage, desk] as [NSWindow?] {
            guard let w else { continue }
            if isQuiet { w.alphaValue = 0; w.ignoresMouseEvents = true; w.orderFrontRegardless() } else { w.makeKeyAndOrderFront(nil) }
        }
        if !isQuiet { NSCursor.setHiddenUntilMouseMoves(true) }
        awake = ProcessInfo.processInfo.beginActivity(options: [.idleDisplaySleepDisabled, .userInitiated], reason: "A presentation is running")
        let center = NotificationCenter.default
        watchers.append(center.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.screensChanged() } })
        watchers.append(center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { if let self, !self.isRehearsal { (self.desk ?? self.stage as NSWindow?)?.makeKeyAndOrderFront(nil) } } })
        // Esc also when another window of the app has the keyboard
        if !isRehearsal { monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in guard e.keyCode == 53, let self else { return e }; self.end(); return nil } }
        follow()
    }
    /// The screen with the slides is gone, or has another size.
    private func screensChanged() {
        guard !isRehearsal, let stage else { return }
        guard let s = stage.whole, let now = NSScreen.screens.first(where: { $0.deviceDescription[Self.number] as? Int == s }) else { end(); return }
        stage.setFrame(now.frame, display: true)
        if let desk, let other = NSScreen.screens.first(where: { $0 !== now }) { if desk.screen == nil || desk.screen === now { desk.setFrame(other.visibleFrame, display: true) } }
    }
    static let number = NSDeviceDescriptionKey("NSScreenNumber")

    /// Always works, and may be called twice.
    func end() {
        guard model?.presenter === self else { return }
        let at = show.current
        model?.presenter = nil
        if Self.running === self { Self.running = nil }
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        watchers.forEach(NotificationCenter.default.removeObserver)
        watchers = []
        if let options { NSApp.presentationOptions = options }
        options = nil
        if let awake { ProcessInfo.processInfo.endActivity(awake) }
        awake = nil
        for w in [stage, desk] as [NSWindow?] { w?.delegate = nil; w?.orderOut(nil); w?.close() }
        stage = nil; desk = nil
        NSCursor.setHiddenUntilMouseMoves(false)
        guard let m = model, !m.isClosed else { return }
        // Where the presentation was, if that slide is still there
        if let at, let n = m.deck.slides.firstIndex(where: { $0.id == deck.slides[at].id }), n != m.editor.index { m.edit { $0.goTo(n) } }
        if m.desk.isReal { m.window?.makeKeyAndOrderFront(nil) }
    }

    // MARK: Keys

    /// nil: not a key of the presentation.
    static func key(_ e: NSEvent) -> Show.Key? {
        if e.keyCode == 53 { return .escape }
        let flags = e.modifierFlags.intersection([.command, .control, .option])
        if flags == .command, e.charactersIgnoringModifiers == "." { return .escape }
        guard flags.isEmpty else { return nil }
        switch e.keyCode {
        case 124, 125, 121: return .next
        case 123, 126, 116, 51: return .back
        case 49: return e.modifierFlags.contains(.shift) ? .back : .next
        case 36, 76: return .enter
        case 115: return .first
        case 119: return .last
        default: break
        }
        switch e.charactersIgnoringModifiers?.lowercased() {
        case "n": return .next
        case "p": return .back
        case "b", ".": return .black
        case "w", ",": return .white
        case let d?: return d.count == 1 && d.first!.isASCII ? Int(d).map { .digit($0) } : nil
        default: return nil
        }
    }
    func press(_ k: Show.Key) {
        guard model?.presenter === self else { return }
        show.press(k)
        if show.isOver { end() } else { follow() }
        if model?.desk.isReal == true, desk == nil { NSCursor.setHiddenUntilMouseMoves(true) }
    }

    // MARK: Pictures

    private func follow() {
        let near = [show.current, show.next, show.at > 0 ? show.slides[show.at - 1] : nil].compactMap { $0 }
        images = images.filter { near.contains($0.key) || $0.key == lastShown }
        // The one that is needed first
        near.forEach(draw)
        put()
    }
    @ObservationIgnored private var lastShown: Int?
    @ObservationIgnored private var lastAt = -1
    /// Tried again the next time somebody comes by.
    @ObservationIgnored private var failed: Set<Int> = []
    private func draw(_ n: Int) {
        guard images[n] == nil, coming.insert(n).inserted else { return }
        failed.remove(n)
        let deck = deck, width = width, paint = Self.paint
        Task { [weak self] in
            // When there is no room for it, once more and smaller
            let i = try? await Backstage.run { paint(deck.slides[n], deck, n + 1, width) ?? paint(deck.slides[n], deck, n + 1, width / 3) }
            guard let self else { return }
            self.coming.remove(n)
            // Wanted still? The user may be further already.
            if i == nil { self.failed.insert(n) }
            guard n == self.show.current || n == self.show.next || self.show.at > 0 && n == self.show.slides[self.show.at - 1] else { return }
            if let i { self.images[n] = i }
            self.put()
        }
    }
    /// Shows what is to be shown, as soon as it is drawn. Until then the slide before stays.
    private func put() {
        guard let stage, showing != show.screen else { return }
        switch show.screen {
        case .slide(let n):
            guard let i = images[n] else {
                guard failed.contains(n) else { return }
                stage.view.show(.words("This slide cannot be shown. The next key goes on."), .none)
                lastShown = nil; lastAt = show.at
                break
            }
            // Transitions only forwards, and not when a black screen goes away
            stage.view.show(.image(i), show.at > lastAt && n != lastShown ? deck.slides[n].transition : .none)
            lastShown = n; lastAt = show.at
        case .black: stage.view.show(.colour(.black), .none)
        case .white: stage.view.show(.colour(.white), .none)
        case .end: stage.view.show(.words("The end. One more click closes the presentation."), .none); lastAt = show.at
        }
        showing = show.screen
    }

    // MARK: Time

    func elapsed(_ now: Date) -> TimeInterval { before + (isPaused ? 0 : max(0, now.timeIntervalSince(began))) }
    func pause() { if isPaused { began = Date() } else { before = elapsed(Date()) }; isPaused.toggle() }
    func restartClock() { before = 0; began = Date() }
    var noteSize: Double { get { model?.desk.kept.noteSize ?? 18 } set { model?.desk.kept.noteSize = min(48, max(11, newValue)) } }
}

// MARK: The slides' window

/// Keys go to the presentation before anything else in the window sees them.
final class StageWindow: NSWindow, NSWindowDelegate {
    let view = StageView()
    /// The number of the screen it covers.
    let whole: Int?
    private weak var presenter: Presenter?

    init(_ p: Presenter, _ r: NSRect, isWhole: Bool) {
        presenter = p
        whole = isWhole ? NSScreen.screens.first { $0.frame == r }?.deviceDescription[Presenter.number] as? Int : nil
        super.init(contentRect: r, styleMask: isWhole ? [.borderless] : [.titled, .closable, .resizable], backing: .buffered, defer: false)
        title = "Slides"
        isReleasedWhenClosed = false
        isRestorable = false
        backgroundColor = .black
        // An ordinary window: another program can always be brought in front of it
        collectionBehavior = [.fullScreenAuxiliary]
        if !isWhole { contentAspectRatio = NSSize(width: p.deck.width, height: p.deck.height) }
        animationBehavior = .none
        contentView = view
        view.setAccessibilityLabel("Slides")
        delegate = self
    }
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    override func constrainFrameRect(_ r: NSRect, to screen: NSScreen?) -> NSRect { whole == nil ? super.constrainFrameRect(r, to: screen) : r }
    override func sendEvent(_ e: NSEvent) {
        switch e.type {
        case .keyDown: if let k = Presenter.key(e) { presenter?.press(k); return }
        case .leftMouseDown where contentLayoutRect.contains(e.locationInWindow): presenter?.press(.next); return
        case .rightMouseDown: presenter?.press(.back); return
        default: break
        }
        super.sendEvent(e)
    }
    /// ⌘. comes here and not to `sendEvent`.
    override func performKeyEquivalent(with e: NSEvent) -> Bool { if Presenter.key(e) == .escape { presenter?.press(.escape); return true }; return super.performKeyEquivalent(with: e) }
    override func cancelOperation(_ sender: Any?) { presenter?.press(.escape) }
    override func performClose(_ sender: Any?) { presenter?.end() }
    func windowShouldClose(_ sender: NSWindow) -> Bool { presenter?.end(); return false }
}

/// Two layers: the slide that is there and the one that goes.
final class StageView: NSView {
    enum Content { case image(CGImage), colour(NSColor), words(String) }
    private var now: CALayer?
    /// For the tests.
    private(set) var shown = ""

    init() {
        super.init(frame: .zero)
        let l = CALayer()
        l.backgroundColor = .black
        l.masksToBounds = true
        layer = l
        wantsLayer = true
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func layout() { super.layout(); quietly { now?.frame = bounds; now?.sublayers?.forEach { $0.frame = bounds } } }
    private func quietly(_ body: () -> Void) { CATransaction.begin(); CATransaction.setDisableActions(true); body(); CATransaction.commit() }

    static let seconds = 0.5
    func show(_ c: Content, _ t: SlidesCore.Transition) {
        guard let root = layer else { return }
        let new = CALayer(), old = now
        new.frame = bounds
        new.contentsScale = window?.backingScaleFactor ?? 2
        switch c {
        case .image(let i): new.contents = i; new.contentsGravity = .resizeAspect; new.backgroundColor = .black; shown = "slide"
        case .colour(let k): new.backgroundColor = k.cgColor; shown = k == .black ? "black" : "white"
        case .words(let t):
            new.backgroundColor = .black
            shown = t
            let l = CATextLayer()
            l.string = "\n" + t
            l.fontSize = 15; l.alignmentMode = .center; l.foregroundColor = CGColor(gray: 0.55, alpha: 1); l.contentsScale = new.contentsScale; l.frame = bounds
            new.addSublayer(l)
        }
        let t = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || old == nil ? .none : t
        quietly {
            // A transition still running is over now
            root.sublayers?.filter { $0 !== old }.forEach { $0.removeFromSuperlayer() }
            old?.removeAllAnimations(); old?.mask = nil
            root.addSublayer(new)
            now = new
            if t == .none { old?.removeFromSuperlayer() }
        }
        guard t != .none, let old else { return }
        func animate(_ l: CALayer, _ path: String, _ from: Any, _ to: Any, done: (() -> Void)? = nil) {
            let a = CABasicAnimation(keyPath: path)
            a.fromValue = from; a.toValue = to; a.duration = Self.seconds
            a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            a.fillMode = .both
            a.isRemovedOnCompletion = done == nil || l === new
            l.add(a, forKey: path)
        }
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak old] in MainActor.assumeIsolated { CATransaction.begin(); CATransaction.setDisableActions(true); old?.removeFromSuperlayer(); new.mask = nil; CATransaction.commit() } }
        let w = bounds.width, m = CGPoint(x: bounds.midX, y: bounds.midY)
        switch t {
        case .fade: animate(new, "opacity", 0, 1)
        case .push:
            animate(new, "position.x", m.x + w, m.x)
            animate(old, "position.x", m.x, m.x - w) {}
        case .wipe:
            let mask = CALayer()
            mask.backgroundColor = .black
            mask.frame = bounds
            new.mask = mask
            // From left to right
            animate(mask, "position.x", m.x - w, m.x)
        case .none: break
        }
        CATransaction.commit()
    }
}

// MARK: The presenter's view

final class PresenterWindow: NSWindow, NSWindowDelegate {
    private weak var presenter: Presenter?
    init(_ p: Presenter, _ r: NSRect) {
        presenter = p
        super.init(contentRect: r, styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        title = "Presenter’s View"
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        isReleasedWhenClosed = false
        isRestorable = false
        appearance = NSAppearance(named: .darkAqua)
        collectionBehavior = [.fullScreenAuxiliary]
        let host = NSHostingView(rootView: PresenterView(presenter: p))
        host.sizingOptions = []
        contentView = host
        contentMinSize = NSSize(width: 720, height: 460)
        setFrame(r, display: false)
        delegate = self
    }
    override func sendEvent(_ e: NSEvent) { if e.type == .keyDown, let k = Presenter.key(e) { presenter?.press(k); return }; super.sendEvent(e) }
    override func performKeyEquivalent(with e: NSEvent) -> Bool { if Presenter.key(e) == .escape { presenter?.press(.escape); return true }; return super.performKeyEquivalent(with: e) }
    override func cancelOperation(_ sender: Any?) { presenter?.press(.escape) }
    func windowShouldClose(_ sender: NSWindow) -> Bool { presenter?.end(); return false }
}

struct PresenterView: View {
    @Bindable var presenter: Presenter
    var body: some View {
        let show = presenter.show, d = presenter.deck
        ZStack {
            Backdrop(.orange)
            VStack(spacing: 14) {
                TimelineView(.periodic(from: .now, by: 1)) { t in clock(t.date) }
                HStack(alignment: .top, spacing: 18) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(show.current.map { "Slide \($0 + 1) of \(d.slides.count)" } ?? "After the last slide").font(.system(size: 14, weight: .semibold))
                        picture(show.current, dimmed: show.screen == .black || show.screen == .white)
                        if show.screen == .black || show.screen == .white { Text(show.screen == .black ? "The audience sees a black screen." : "The audience sees a white screen.").font(.system(size: 13)).foregroundStyle(Tone.warning) }
                        Spacer(minLength: 0)
                    }
                    .layoutPriority(1)
                    VStack(alignment: .leading, spacing: 8) {
                        Text(show.next == nil ? "Then it is over" : "Next").font(.system(size: 14, weight: .semibold))
                        picture(show.next).frame(maxWidth: 320)
                        notes(show.current.map { d.slides[$0].notes } ?? "")
                    }
                    .frame(minWidth: 260, idealWidth: 380, maxWidth: 480)
                }
                buttons
            }
            .padding(EdgeInsets(top: 36, leading: 20, bottom: 16, trailing: 20))
        }
        .ignoresSafeArea()
        .foregroundStyle(.white).tint(Palette.orange.bright).environment(\.palette, .orange).environment(\.colorScheme, .dark)
    }
    private func clock(_ now: Date) -> some View {
        let s = Int(presenter.elapsed(now))
        return HStack(spacing: 12) {
            Text(String(format: s >= 3600 ? "%d:%02d:%02d" : "%2$02d:%3$02d", s / 3600, s / 60 % 60, s % 60)).font(.system(size: 30, weight: .light)).monospacedDigit().accessibilityLabel("Time gone by: \(s / 60) minutes")
            Button(presenter.isPaused ? "Go On" : "Pause") { presenter.pause() }.buttonStyle(.chip)
            Button("From Zero") { presenter.restartClock() }.buttonStyle(.chip)
            Spacer()
            Text(now, format: .dateTime.hour().minute()).font(.system(size: 30, weight: .light)).monospacedDigit().accessibilityLabel("Time now")
        }
    }
    @ViewBuilder private func picture(_ n: Int?, dimmed: Bool = false) -> some View {
        ZStack {
            Color.black.opacity(0.35)
            if let n, let i = presenter.images[n] { Image(decorative: i, scale: 1).resizable().interpolation(.high) }
        }
        .aspectRatio(presenter.deck.width / presenter.deck.height, contentMode: .fit)
        .opacity(dimmed ? 0.35 : 1)
        .clipShape(.rect(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Tone.edge))
        .accessibilityLabel(n.map { presenter.deck.slides[$0].title } ?? "")
    }
    private func notes(_ t: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Notes").font(.system(size: 14, weight: .semibold))
                Spacer()
                Button { presenter.noteSize -= 2 } label: { Image(systemName: "textformat.size.smaller") }.buttonStyle(.chip).accessibilityLabel("Smaller notes")
                Button { presenter.noteSize += 2 } label: { Image(systemName: "textformat.size.larger") }.buttonStyle(.chip).accessibilityLabel("Larger notes")
            }
            ScrollView { Text(t.isEmpty ? "No notes for this slide." : t).font(.system(size: presenter.noteSize)).foregroundStyle(.white.opacity(t.isEmpty ? 0.5 : 0.95)).frame(maxWidth: .infinity, alignment: .leading).padding(12) }
                .background(.black.opacity(0.25), in: .rect(cornerRadius: 10))
                .id(presenter.show.current)
        }
    }
    private var buttons: some View {
        HStack(spacing: 10) {
            Button { presenter.press(.back) } label: { Label("Back", systemImage: "chevron.left") }.buttonStyle(.chip)
            Button { presenter.press(.next) } label: { Label("Next", systemImage: "chevron.right") }.buttonStyle(.chip)
            Button("Black Screen") { presenter.press(.black) }.buttonStyle(.chip)
            Spacer()
            Text("Arrow keys go on and back. Esc ends.").font(.system(size: 12)).foregroundStyle(Tone.secondary)
            Button("End") { presenter.end() }.buttonStyle(.chip)
        }
    }
}
