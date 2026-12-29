import AppKit
import NovrinKit
@testable import NovrinSlides
@testable import SlidesCore
import Testing

@MainActor @Suite struct AppTests {
    private func key(_ code: UInt16, _ t: String, _ flags: NSEvent.ModifierFlags = []) -> Show.Key? {
        Presenter.key(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil, characters: t, charactersIgnoringModifiers: t, isARepeat: false, keyCode: code)!)
    }
    @Test func keysWhilePresenting() {
        #expect(key(53, "\u{1b}") == .escape && key(53, "\u{1b}", .command) == .escape && key(53, "\u{1b}", [.shift, .option]) == .escape)
        #expect(key(47, ".", .command) == .escape && key(47, ".") == .black)
        #expect(key(124, "") == .next && key(123, "") == .back && key(49, " ") == .next && key(49, " ", .shift) == .back && key(36, "\r") == .enter)
        #expect(key(19, "2") == .digit(2) && key(13, "w") == .white && key(11, "B") == .black)
        // Other ⌘ keys are not taken, so ⌘Q and ⌘Tab work as always
        #expect(key(12, "q", .command) == nil && key(0, "x") == nil)
    }
    @Test func screens() {
        #expect(Presenter.places(1, window: 0) == (0, nil))
        #expect(Presenter.places(2, window: 0) == (1, 0))
        #expect(Presenter.places(2, window: 1) == (0, 1))
        #expect(Presenter.places(3, window: 2) == (0, 2))
    }
    @Test func shortcutsAreThereOnce() {
        let all = Command.allCases.compactMap(\.shortcut).map { "\($0.0) \($0.1.rawValue)" }
        #expect(Set(all).count == all.count)
        #expect(Set(Command.allCases.map(\.title)).count >= Command.allCases.count - 2)
    }
    @Test func numbersOfAChart() {
        #expect(ChartDraft.number("1,5") == 1.5 && ChartDraft.number(" -2.25 ") == -2.25 && ChartDraft.number("1e3") == 1_000)
        for t in ["", "abc", "1.2.3", "nan", "inf", "1e99", "1 000"] { #expect(ChartDraft.number(t) == nil) }
        #expect(!ChartDraft.isWrong(" ") && ChartDraft.isWrong("12 €"))
        var c = Chart(.bars, title: "T", labels: ["a", "b"], series: [.init("x", [0.1, nil]), .init("y", [3, 1_234_567.25])])
        let old = c
        for l in ["en_US", "de_DE", "fr_FR", "ar_EG"] {
            let d = ChartDraft(c, locale: Locale(identifier: l))
            guard l != "ar_EG" else { continue }
            #expect(d.isFine)
            d.put(into: &c)
            #expect(c == old)
        }
        var d = ChartDraft(c)
        d.addRow(); d.addColumn()
        #expect(d.cells == [["\(ChartDraft.text(0.1, .current))", "3", ""], ["", ChartDraft.text(1_234_567.25, .current), ""], ["", "", ""]])
        d.removeRow(0); d.removeColumn(0); d.removeRow(5)
        #expect(d.labels == ["b", ""] && d.names == ["y", "Series 3"])
    }
    /// A desk in a folder of its own, which goes at the end.
    private func desk(_ body: (Desk, URL) async throws -> Void) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("novrin-slides-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        var k = Keeper(earlier: root.appendingPathComponent("earlier"))
        k.trash = { try FileManager.default.removeItem(at: $0) }
        let d = Desk(folder: AppFolder(url: root.appendingPathComponent("data")), isReal: false, keeper: k)
        d.saveDelay = 0.05
        try await body(d, root)
    }
    @Test func aThemeClickedWhileOpeningWins() async throws {
        try await desk { d, root in
            let f = root.appendingPathComponent("a.\(FileFormat.ending)")
            try FileFormat.encode(Deck()).write(to: f)
            let m = DeckModel(d), opening = Task { try await m.open(f) }
            m.start(with: Theme.all(CGSize(width: 960, height: 540))[1])
            await #expect(throws: (any Error).self) { try await opening.value }
            #expect(m.file == nil && m.deck.theme.id == "midnight")
        }
    }
    @Test func templatesAndTheLikeAreNotOverwritten() async throws {
        try await desk { d, root in
            // A template under its own ending, which our writer would turn into a presentation
            let f = root.appendingPathComponent("a.potx"), data = try PptxWriter.write(Deck()), other = root.appendingPathComponent("b.pptx")
            try data.write(to: f)
            let m = DeckModel(d)
            try await m.open(f)
            m.edit { $0.setNotes("x") }
            m.choosePlace = { _, _ in other }
            #expect(await m.save())
            #expect(try Data(contentsOf: f) == data && m.file == other)
            await m.close()
        }
    }
    /// The field shows "12" where the presentation has "‹#›".
    @Test func looksGoToTheRightLettersBehindASlideNumber() async throws {
        try await desk { d, _ in
            let m = DeckModel(d)
            m.start(with: Theme.all(CGSize(width: 960, height: 540))[0])
            let id = m.slide.items[0].id
            m.edit { $0.setText(id, RichText([Paragraph([Run("Page ", RunStyle()), Run("‹#›", RunStyle(), field: .number), Run(" of many", RunStyle())])])) }
            m.canvas.startText(id)
            let w = try #require(m.canvas.writer), all = w.view.string as NSString
            #expect(all == "Page 1 of many")
            w.view.setSelectedRange(all.range(of: "many"))
            w.format("Bold", key: nil) { s, _ in s.bold = true }
            m.canvas.finish()
            let runs = m.slide.items[0].text.paragraphs[0].runs
            #expect(runs.filter { $0.style.bold == true }.map(\.text) == ["many"] && runs.contains { $0.field == .number }, "\(runs)")
        }
    }
    /// The same file under another name is still the open one, and what it would lose is asked.
    @Test func savingOverTheOpenFileThroughALinkAsks() async throws {
        try await desk { d, root in
            let file = root.appendingPathComponent("a.pptx"), link = root.appendingPathComponent("b.pptx")
            var z = try Zip(PptxWriter.write(Deck())), parts = [("ppt/comments/comment1.xml", Data("<x/>".utf8))]
            for n in z.names { parts.append((n, try z.read(n)!)) }
            let bytes = try Zip.write(parts)
            try bytes.write(to: file)
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
            let m = DeckModel(d)
            try await m.open(link)
            #expect(!m.losses.isEmpty)
            m.edit { $0.setNotes("Changed") }
            var wasAsked = false
            m.answerLosses = { _ in wasAsked = true; return .alertSecondButtonReturn }
            m.choosePlace = { _, _ in file }
            let isSaved = await m.saveAs()
            #expect(wasAsked && !isSaved)
            #expect(try Data(contentsOf: file) == bytes)
        }
    }
    @Test func aFileThatIsGoneIsNotLost() async throws {
        try await desk { d, root in
            let f = root.appendingPathComponent("a.\(FileFormat.ending)")
            let m = DeckModel(d)
            m.start(with: Theme.all(CGSize(width: 960, height: 540))[0])
            m.choosePlace = { _, _ in f }
            #expect(await m.save())
            try FileManager.default.removeItem(at: f)
            m.edit { $0.setNotes("x") }
            await m.saveNow()
            #expect(!FileManager.default.fileExists(atPath: f.path) && m.notices.contains { $0.kind == .saving } && m.safe == m.revision && !m.mayGo)
            // Renamed in the Finder: it goes after it
            #expect(await m.save())
            let g = root.appendingPathComponent("b.\(FileFormat.ending)")
            try FileManager.default.moveItem(at: f, to: g)
            m.edit { $0.setNotes("y") }
            await m.saveNow()
            #expect(m.file?.lastPathComponent == g.lastPathComponent && m.saved == m.revision && !FileManager.default.fileExists(atPath: f.path))
            await m.close()
        }
    }
}
