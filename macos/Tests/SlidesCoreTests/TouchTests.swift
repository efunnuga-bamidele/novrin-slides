import CoreGraphics
import Testing
@testable import SlidesCore

@Suite struct Touching {
    @Test func topmostAndTurned() {
        var a = Item(.shape, id: "a", at: CGRect(x: 0, y: 0, width: 200, height: 20)), b = Item(.shape, id: "b", at: CGRect(x: 50, y: 0, width: 50, height: 20))
        a.fill = Filling(Colour(.accent1)); b.fill = a.fill
        var s = Slide(layout: "", items: [a, b])
        #expect(s.thing(at: CGPoint(x: 60, y: 10), within: 0)?.id == "b" && s.thing(at: CGPoint(x: 10, y: 10), within: 0)?.id == "a" && s.thing(at: CGPoint(x: 10, y: 40), within: 3) == nil)
        a.turn = 90; s.items = [a]
        #expect(s.thing(at: CGPoint(x: 100, y: 100), within: 0)?.id == "a" && s.thing(at: CGPoint(x: 10, y: 10), within: 0) == nil)
    }
    @Test func onlyWhereThereIsSomething() {
        var ring = Item(.shape, id: "r", at: CGRect(x: 0, y: 0, width: 100, height: 100))
        ring.form = .ellipse; ring.stroke = Border(Colour(.ink), 2)
        var s = Slide(layout: "", items: [ring])
        #expect(s.thing(at: CGPoint(x: 50, y: 50), within: 4) == nil && s.thing(at: CGPoint(x: 1, y: 50), within: 4) != nil && s.thing(at: CGPoint(x: 4, y: 4), within: 4) == nil)
        ring.text = RichText("in it"); s.items = [ring]
        #expect(s.thing(at: CGPoint(x: 50, y: 50), within: 4) != nil)
        var line = Item(.line, id: "l", at: .zero)
        line.setEnds(CGPoint(x: 0, y: 100), CGPoint(x: 100, y: 0)); line.stroke = Border(Colour(.ink), 2)
        s.items = [line]
        #expect(s.thing(at: CGPoint(x: 50, y: 52), within: 4) != nil && s.thing(at: CGPoint(x: 20, y: 20), within: 4) == nil)
    }
    @Test func looksAndSizes() {
        let levels = Deck().theme.layout(.content).places[1].levels
        var t = RichText([Paragraph([Run("ab"), Run("cd", Sample.style { $0.bold = true })]), Paragraph("ef", ParagraphStyle(level: 1))])
        #expect(t.looks(0..<2, levels).map(\.bold) == [levels[0].bold] && t.looks(3..<4, levels).map(\.bold) == [true] && t.looks(nil, levels).count == 3)
        #expect(t.looks(5..<5, levels).map(\.level) == [1] && t.looks(1..<1, levels, caret: Sample.style { $0.italic = true }).map(\.italic) == [true])
        t.format(3..<6, levels) { s, l in s.size = (s.size ?? l.size) + 1 }
        #expect(t.looks(nil, levels).map(\.size) == [levels[0].size, levels[0].size, levels[0].size + 1, levels[1].size + 1, levels[1].size])
        #expect(t.plain == "abcd\nef")
    }
}
