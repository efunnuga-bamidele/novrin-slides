import NovrinUI
import SlidesCore
import SwiftUI

struct RootView: View {
    @Bindable var model: DeckModel

    var body: some View {
        ZStack(alignment: .top) {
            Backdrop(.orange)
            VStack(spacing: 10) {
                ForEach(model.notices) { n in NoticeView(notice: n) { model.notices.removeAll { $0.id == n.id } } }
                if model.isStarting { StartView(model: model) } else { working }
            }
            .padding(EdgeInsets(top: 44, leading: 14, bottom: 12, trailing: 14))
        }
        .ignoresSafeArea()
        .foregroundStyle(.white)
        .tint(Palette.orange.bright)
        .environment(\.palette, .orange)
        .environment(\.colorScheme, .dark)
        .sheet(item: $model.sheet) { s in
            switch s {
            case .export: ExportView(model: model)
            case .print: PrintSheet(model: model)
            case .chart(let id): ChartSheet(model: model, id: id)
            }
        }
    }

    private var working: some View {
        VStack(spacing: 10) {
            Toolbar(model: model)
            HStack(spacing: 12) {
                if !model.isOverview { SlideList(model: model, isWide: false).frame(width: 178) }
                ZStack {
                    // Stays in the window behind the overview: the keys and the menu go to it
                    VStack(spacing: 8) {
                        CanvasHolder(model: model)
                            .background(.black.opacity(0.28))
                            .clipShape(.rect(cornerRadius: 14, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Tone.edge))
                        if model.desk.kept.showsNotes, !model.isOverview { NotesField(model: model).frame(height: 84) }
                    }
                    .opacity(model.isOverview ? 0.001 : 1).allowsHitTesting(!model.isOverview).accessibilityHidden(model.isOverview)
                    if model.isOverview { SlideList(model: model, isWide: true) }
                }
                Inspector(model: model).frame(width: 236)
            }
        }
    }
}

private struct CanvasHolder: NSViewRepresentable {
    let model: DeckModel
    func makeNSView(context: Context) -> CanvasView {
        let v = model.canvas
        DispatchQueue.main.async { v.window?.makeFirstResponder(v) }
        return v
    }
    func updateNSView(_ view: CanvasView, context: Context) {}
}

/// What the user should know. Stays until it is dismissed or solved.
private struct NoticeView: View {
    let notice: Notice
    let dismiss: () -> Void
    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            Image(systemName: notice.kind == .saving ? "exclamationmark.triangle.fill" : "info.circle.fill").foregroundStyle(notice.kind == .saving ? Tone.warning : Palette.orange.bright).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(notice.title).font(.system(size: 13, weight: .semibold))
                Text(notice.text).font(.system(size: 12)).foregroundStyle(.white.opacity(0.85)).textSelection(.enabled).lineLimit(5)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            ForEach(notice.actions) { a in Button(a.title, action: a.run).buttonStyle(.chip) }
            if notice.kind != .saving { Button("OK", action: dismiss).buttonStyle(.chip) }
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .background(Palette.orange.dark.opacity(0.75), in: .rect(cornerRadius: 12))
    }
}

// MARK: Start page

private struct StartView: View {
    let model: DeckModel
    private static let themes = Theme.all(CGSize(width: 960, height: 540))
    var body: some View {
        let recent = model.desk.recent
        VStack(spacing: 24) {
            Spacer(minLength: 0)
            HStack(spacing: 22) {
                EmblemView(.slides, moving: true).frame(width: 104, height: 104)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Slides").font(.system(size: 40, weight: .light)).accessibilityAddTraits(.isHeader)
                    Text("Pick a look and write. You can change it at any time.").font(.system(size: 16, weight: .light)).foregroundStyle(Tone.secondary)
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(maximum: 250), spacing: 14), count: 3), spacing: 14) { ForEach(Self.themes, id: \.id) { card($0) } }
            HStack(alignment: .top, spacing: 14) {
                Button { delegate.askToOpen() } label: { Label("Open a file…", systemImage: "folder") }.buttonStyle(.chip)
                if !recent.isEmpty {
                    Text("Last used").font(.system(size: 13)).foregroundStyle(Tone.secondary).frame(height: 30)
                    ForEach(recent.prefix(4), id: \.self) { f in
                        Button { Task { await delegate.open([f]) } } label: { Text(f.deletingPathExtension().lastPathComponent).lineLimit(1).frame(maxWidth: 150) }.buttonStyle(.chip).help(f.path)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    private func card(_ t: Theme) -> some View {
        Button { model.start(with: t) } label: {
            VStack(alignment: .leading, spacing: 8) {
                ThemePicture(theme: t, words: t.name).clipShape(.rect(cornerRadius: 9))
                Text(t.name).font(.system(size: 14, weight: .semibold))
            }
            .padding(10)
            .background(LinearGradient(colors: [.white.opacity(0.15), .white.opacity(0.06)], startPoint: .topLeading, endPoint: .bottomTrailing), in: .rect(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Tone.edge))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Start with the theme \(t.name)")
    }
}

/// A title slide in a theme, drawn once.
struct ThemePicture: View {
    let theme: Theme
    var words = "Title"
    @State private var image: CGImage?
    var body: some View {
        ZStack {
            Color(cgColor: theme.cg(Colour(.paper)))
            if let image { Image(decorative: image, scale: 1).resizable().interpolation(.high) }
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .task {
            var t = theme, l = t.layout(.title)
            _ = l
            let size = CGSize(width: 960, height: 540)
            if let own = Theme.all(size).first(where: { $0.id == theme.id }) { t = own; l = t.layout(.title) }
            var s = Deck.newSlide(l)
            for n in s.items.indices { s.items[n].text = RichText(l.places[n].kind == .title ? words : "And what it is about") }
            let deck = Deck(theme: t, slides: [s])
            image = try? await Backstage.run { Painter().image(deck.slides[0], deck, number: 1, width: 480) }
        }
        .accessibilityHidden(true)
    }
}

// MARK: Above the slide

private struct Toolbar: View {
    let model: DeckModel
    var body: some View { ViewThatFits(in: .horizontal) { row(words: true); row(words: false) }.frame(height: 34) }
    private func row(words: Bool) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(model.title).font(.system(size: 14, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                Text(model.state.isEmpty ? " " : model.state).font(.system(size: 11)).foregroundStyle(Tone.secondary).lineLimit(1)
            }
            .frame(minWidth: 70, idealWidth: 130, maxWidth: 220, alignment: .leading)
            Spacer(minLength: 0)
            group {
                Button { delegate.undoSlides(nil) } label: { symbol("arrow.uturn.backward") }.disabled(model.editor.undos.isEmpty).help("Undo (⌘Z)").accessibilityLabel("Undo")
                Button { delegate.redoSlides(nil) } label: { symbol("arrow.uturn.forward") }.disabled(model.editor.redos.isEmpty).help("Redo (⇧⌘Z)").accessibilityLabel("Redo")
            }
            group {
                add("textformat", "Text", .text, words)
                shapes(words)
                add("photo", "Picture", .picture, words)
                add("tablecells", "Table", .table, words)
                charts(words)
            }
            .disabled(model.isOverview)
            group {
                icon("minus", .zoomOut)
                Button { Command.fit.run(model) } label: { Text("\(Int((model.zoom * 100).rounded())) %").font(.system(size: 12)).monospacedDigit().frame(width: 46, height: 30) }.help("Show the whole slide (⌘9)")
                icon("plus", .zoomIn)
            }
            .disabled(model.isOverview)
            group { icon("square.grid.2x2", .overview, on: model.isOverview) }
            Button { Command.export.run(model) } label: { label("Export", "square.and.arrow.up", words) }.buttonStyle(.chip).help("PDF, pictures or PowerPoint (⌘E)")
            HStack(spacing: 0) {
                Button { Command.presentHere.run(model) } label: { Label("Present", systemImage: "play.fill").font(.system(size: 13, weight: .semibold)).fixedSize().padding(.leading, 13).padding(.trailing, 6).frame(height: 30).contentShape(Rectangle()) }
                    .buttonStyle(.plain).help("Shows the slides on the whole screen (⌘↩). Esc ends.")
                Menu {
                    Button("From the Start") { Command.present.run(model) }
                    Button("From This Slide") { Command.presentHere.run(model) }
                    Button("Rehearse in Windows") { Command.rehearse.run(model) }
                } label: { Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold)).frame(width: 26, height: 30).contentShape(Rectangle()) }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().accessibilityLabel("More ways to present")
            }
            .background(LinearGradient(colors: [Palette.orange.main, Palette.orange.deep], startPoint: .top, endPoint: .bottom), in: .rect(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(.white.opacity(0.35)))
        }
    }
    @ViewBuilder private func label(_ t: String, _ symbol: String, _ words: Bool) -> some View {
        if words { Label(t, systemImage: symbol).fixedSize() } else { Image(systemName: symbol).accessibilityLabel(t) }
    }
    private func add(_ s: String, _ t: String, _ c: Command, _ words: Bool) -> some View { Button { c.run(model) } label: { face(s, t, words) }.help("Add: \(t.lowercased())").accessibilityLabel("Add \(t.lowercased())") }
    private func face(_ s: String, _ t: String, _ words: Bool) -> some View {
        HStack(spacing: 5) { Image(systemName: s).font(.system(size: 13, weight: .medium)); if words { Text(t).font(.system(size: 12, weight: .medium)).fixedSize() } }.padding(.horizontal, 9).frame(height: 30).contentShape(Rectangle())
    }
    @State private var isShapes = false
    private func shapes(_ words: Bool) -> some View {
        Button { isShapes = true } label: { face("square.on.circle", "Shape", words) }.help("Add: shape or line").accessibilityLabel("Add shape or line")
            .popover(isPresented: $isShapes, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 10) {
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(38), spacing: 6), count: 6), spacing: 6) {
                        ForEach(Figure.offered, id: \.self) { f in Button { isShapes = false; model.canvas.finish(); model.edit { $0.addShape(f) } } label: { FigurePicture(form: f).frame(width: 38, height: 32) }.buttonStyle(.plain).help(f.title).accessibilityLabel(f.title) }
                    }
                    HStack { Button("Line") { isShapes = false; Command.line.run(model) }.buttonStyle(.chip); Button("Arrow") { isShapes = false; Command.arrow.run(model) }.buttonStyle(.chip) }
                }
                .padding(14).foregroundStyle(.white).background(Palette.orange.dark).environment(\.colorScheme, .dark)
            }
    }
    private func charts(_ words: Bool) -> some View {
        Menu { Button("Bars") { Command.bars.run(model) }; Button("Line") { Command.lineChart.run(model) }; Button("Pie") { Command.pie.run(model) } } label: { face("chart.bar.xaxis", "Chart", words) }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help("Add: chart").accessibilityLabel("Add chart")
    }
    private func group(@ViewBuilder _ content: () -> some View) -> some View {
        HStack(spacing: 0, content: content).buttonStyle(.plain).background(.white.opacity(0.14), in: .rect(cornerRadius: 9)).overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Tone.edge))
    }
    private func symbol(_ s: String) -> some View { Image(systemName: s).font(.system(size: 13, weight: .medium)).frame(width: 32, height: 30).contentShape(Rectangle()) }
    private func icon(_ s: String, _ c: Command, on: Bool = false) -> some View {
        Button { c.run(model) } label: { symbol(s).background(.white.opacity(on ? 0.28 : 0), in: .rect(cornerRadius: 8)) }.help(c.title).accessibilityLabel(c.title).accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct FigurePicture: View {
    let form: Figure
    var body: some View {
        Canvas { context, size in
            var i = Item(.shape, at: CGRect(origin: .zero, size: size).insetBy(dx: 6, dy: 4))
            i.form = form
            if [.ellipse, .star, .heart, .plus, .ring, .diamond, .pentagon, .hexagon, .triangle].contains(form) { let s = min(i.width, i.height); i.frame = CGRect(x: (size.width - s) / 2, y: (size.height - s) / 2, width: s, height: s) }
            context.fill(Path(Forms.path(i)), with: .color(.white.opacity(0.85)), style: FillStyle(eoFill: true))
        }
        .background(.white.opacity(0.08), in: .rect(cornerRadius: 7))
        .accessibilityHidden(true)
    }
}

// MARK: The list of slides

/// On the left one below the other, or as an overview of all.
private struct SlideList: View {
    let model: DeckModel
    let isWide: Bool
    @State private var over: Int?

    var body: some View {
        let slides = model.deck.slides
        VStack(spacing: 8) {
            ScrollViewReader { scroll in
                ScrollView {
                    if isWide {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 190, maximum: 260), spacing: 14)], spacing: 14) { cells(slides) }.padding(14)
                    } else {
                        LazyVStack(spacing: 9) { cells(slides) }.padding(.horizontal, 8).padding(.vertical, 10)
                    }
                }
                .scrollIndicators(.never)
                .onChange(of: model.slide.id) { _, id in scroll.scrollTo(id) }
                .onAppear { scroll.scrollTo(model.slide.id) }
            }
            HStack(spacing: 0) {
                Button { Command.newSlide.run(model) } label: { Label("New Slide", systemImage: "plus").font(.system(size: 12, weight: .semibold)).frame(maxWidth: .infinity).frame(height: 30).contentShape(Rectangle()) }.buttonStyle(.plain).help("New slide (⇧⌘N)")
                Menu { ForEach(model.deck.theme.layouts) { l in Button(l.name) { model.canvas.finish(); model.edit { $0.addSlide(l) } } } } label: { Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold)).frame(width: 26, height: 30).contentShape(Rectangle()) }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().help("New slide with another layout").accessibilityLabel("New slide with another layout")
            }
            .frame(maxWidth: isWide ? 220 : .infinity)
            .background(.white.opacity(0.14), in: .rect(cornerRadius: 9))
            .padding([.horizontal, .bottom], 8)
        }
        .background(.white.opacity(0.07), in: .rect(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Tone.edge))
        .accessibilityElement(children: .contain).accessibilityLabel("Slides")
    }

    @ViewBuilder private func cells(_ slides: [Slide]) -> some View {
        ForEach(Array(slides.enumerated()), id: \.element.id) { n, s in cell(n, s).id(s.id) }
        // Behind the last one there is a place to drop too
        Color.clear.frame(height: isWide ? 60 : 26).overlay(alignment: .top) { if over == slides.count { line } }.onDrop(of: [.text], delegate: Drop(model: model, n: slides.count, over: $over))
    }
    private var line: some View { Capsule().fill(Palette.orange.bright).frame(width: isWide ? 3 : nil, height: isWide ? 90 : 3) }

    private func cell(_ n: Int, _ s: Slide) -> some View {
        let isHere = n == model.editor.index, isPicked = model.editor.pickedSlides.contains(s.id)
        return HStack(alignment: .top, spacing: 6) {
            VStack(spacing: 4) {
                Text("\(n + 1)").font(.system(size: 11, weight: isHere ? .bold : .regular)).monospacedDigit().foregroundStyle(isHere ? .white : Tone.secondary)
                if s.isHidden { Image(systemName: "eye.slash").font(.system(size: 10)).foregroundStyle(Tone.warning).help("Hidden while presenting") }
                if !s.notes.isEmpty { Image(systemName: "note.text").font(.system(size: 10)).foregroundStyle(Tone.secondary).help("Has notes") }
            }
            .frame(width: 18)
            SlidePicture(model: model, slide: s, number: n + 1, width: isWide ? 520 : 320)
                .opacity(s.isHidden ? 0.45 : 1)
                .clipShape(.rect(cornerRadius: 5))
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.white.opacity(0.2)))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(isHere ? Palette.orange.bright : isPicked ? Palette.orange.bright.opacity(0.6) : .clear, lineWidth: isHere && (model.isListFirst || isWide) ? 3 : 2).padding(-4))
        }
        .overlay(alignment: isWide ? .leading : .top) { if over == n { line.offset(x: isWide ? -8 : 0, y: isWide ? 0 : -7) } }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { model.isOverview = false }
        .simultaneousGesture(TapGesture().onEnded { pick(n) })
        .onDrag {
            if !isPicked { pick(n, plain: true) }
            return NSItemProvider(object: Drop.mark as NSString)
        } preview: { SlidePicture(model: model, slide: s, number: n + 1).frame(width: 130) }
        .onDrop(of: [.text], delegate: Drop(model: model, n: n, over: $over))
        .contextMenu { menu(n, s) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Slide \(n + 1)\(s.title.isEmpty ? "" : ": \(s.title)")\(s.isHidden ? ", hidden" : "")")
        .accessibilityAddTraits(isHere ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { pick(n, plain: true) }
    }
    private func pick(_ n: Int, plain: Bool = false) {
        let flags = plain ? [] : NSEvent.modifierFlags
        model.canvas.finish()
        model.edit { $0.goTo(n, adding: flags.contains(.command), through: flags.contains(.shift)) }
        model.isListFirst = true
        model.window?.makeFirstResponder(model.canvas)
    }
    @ViewBuilder private func menu(_ n: Int, _ s: Slide) -> some View {
        // On one that is not picked the menu means only that one
        let here = { if !model.editor.pickedSlides.contains(s.id) { pick(n, plain: true) } }
        Button("New Slide") { here(); Command.newSlide.run(model) }
        Button("Duplicate") { here(); Command.duplicateSlide.run(model) }
        Button(s.isHidden ? "Show While Presenting" : "Hide While Presenting") { here(); model.edit { $0.setHidden(!s.isHidden) } }
        Divider()
        Button("Copy") { here(); model.isListFirst = true; model.canvas.copy(nil) }
        Button("Paste") { here(); model.canvas.paste(nil) }
        Divider()
        Button("Present from Here") { here(); Command.presentHere.run(model) }
        Divider()
        Button("Delete") { here(); Command.deleteSlide.run(model) }
    }

    /// Slides are only moved inside their own list; words from elsewhere are not taken.
    private struct Drop: DropDelegate {
        nonisolated static let mark = "org.novrin.slides.move"
        let model: DeckModel
        let n: Int
        @Binding var over: Int?
        func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: [.text]) && model.window?.isVisible == true }
        func dropEntered(info: DropInfo) { over = n }
        func dropExited(info: DropInfo) { if over == n { over = nil } }
        func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
        func performDrop(info: DropInfo) -> Bool {
            over = nil
            guard let p = info.itemProviders(for: [.text]).first else { return false }
            let model = model, n = n
            _ = p.loadObject(ofClass: NSString.self) { t, _ in
                guard (t as? String) == Self.mark else { return }
                DispatchQueue.main.async { MainActor.assumeIsolated { model.edit { $0.moveSlides(to: min(n, $0.deck.slides.count)) } } }
            }
            return true
        }
    }
}

// MARK: Notes

/// What the speaker wants to say. Undo is the presentation's, so it is never mixed up with another slide.
private struct NotesField: View {
    let model: DeckModel
    var body: some View {
        ZStack(alignment: .topLeading) {
            NotesText(model: model)
            if model.slide.notes.isEmpty { Text("Notes for the speaker").font(.system(size: 13)).foregroundStyle(Tone.tertiary).padding(.leading, 15).padding(.top, 9).allowsHitTesting(false).accessibilityHidden(true) }
        }
        .background(.black.opacity(0.22), in: .rect(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Tone.edge))
    }
}
/// Brings what is typed into the notes of the slide it was typed for.
@MainActor final class NotesKeeper: NSObject, NSTextViewDelegate {
    let model: DeckModel
    weak var view: NSTextView?
    /// Whose notes the field shows.
    private var slide: ID
    init(_ m: DeckModel) { model = m; slide = m.slide.id; super.init(); m.notes = self }

    /// Letters are being put together, as for Japanese or with a dead key. They are not in the presentation yet.
    var isComposing: Bool { view?.hasMarkedText() ?? false }
    /// Takes them as they are.
    func finish() {
        guard let view, view.hasMarkedText() else { return }
        view.unmarkText()
        take(view.string)
    }
    /// The presentation or the slide is another one now.
    func show() {
        guard let view else { return }
        let now = model.slide.notes, isOther = slide != model.slide.id
        if isOther, view.hasMarkedText() { view.inputContext?.discardMarkedText(); view.unmarkText() }
        slide = model.slide.id
        if view.string != now, !view.hasMarkedText() { view.string = now }
    }
    private func take(_ s: String) { if slide == model.slide.id, s != model.slide.notes { model.edit { $0.setNotes(s) } } }

    func textView(_ t: NSTextView, shouldChangeTextIn r: NSRange, replacementString s: String?) -> Bool { (t.string as NSString).length - r.length + ((s ?? "") as NSString).length <= Limits.notes || (s ?? "").isEmpty }
    func textDidChange(_ n: Notification) { if let view, !view.hasMarkedText() { take(view.string) } }
    func textView(_ t: NSTextView, doCommandBy s: Selector) -> Bool { if s == #selector(NSResponder.cancelOperation(_:)) { t.window?.makeFirstResponder(model.canvas); return true }; return false }
}
private struct NotesText: NSViewRepresentable {
    let model: DeckModel
    func makeCoordinator() -> NotesKeeper { NotesKeeper(model) }
    func makeNSView(context: Context) -> NSScrollView {
        let s = NSTextView.scrollableTextView(), t = s.documentView as! NSTextView
        t.isRichText = false; t.allowsUndo = false; t.drawsBackground = false
        t.font = .systemFont(ofSize: 13); t.textColor = .white; t.insertionPointColor = .white
        t.textContainerInset = NSSize(width: 10, height: 9)
        t.isAutomaticQuoteSubstitutionEnabled = false; t.isAutomaticDashSubstitutionEnabled = false; t.isAutomaticTextReplacementEnabled = false
        t.delegate = context.coordinator
        context.coordinator.view = t
        t.setAccessibilityLabel("Notes")
        s.drawsBackground = false; s.hasVerticalScroller = true; s.scrollerStyle = .overlay; s.autohidesScrollers = true
        t.string = model.slide.notes
        return s
    }
    func updateNSView(_ s: NSScrollView, context: Context) {
        let t = s.documentView as! NSTextView
        _ = model.slide
        context.coordinator.show()
        t.typingAttributes = [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.white]
    }
}
