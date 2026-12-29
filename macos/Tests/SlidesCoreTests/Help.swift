import AppKit
import Foundation
@testable import SlidesCore

/// A presentation with everything in it.
enum Sample {
    static func picture(_ w: Int = 80, _ h: Int = 50, _ hex: UInt32 = 0x3366CC) -> Data {
        let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(RGB(hex).cg()); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        c.setFillColor(CGColor(gray: 1, alpha: 1)); c.fillEllipse(in: CGRect(x: w / 4, y: h / 4, width: w / 2, height: h / 2))
        return NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!
    }
    static func style(_ body: (inout RunStyle) -> Void) -> RunStyle { var s = RunStyle(); body(&s); return s }

    static func full(_ theme: Theme? = nil) -> Deck {
        var d = Deck(theme: theme)
        d.properties = ["title": "Garden & <plan>", "creator": "A. Gardener", "created": "2026-05-01T10:00:00Z"]
        let t = d.theme
        func slide(_ k: SlideLayout.Kind) -> Slide { Deck.newSlide(t.layout(k)) }
        var one = slide(.title)
        one.items[0].text = RichText("A garden for everyone"); one.items[1].text = RichText("What grows, and when")
        one.notes = "Say hello.\n\nThen <wait> & smile\ttab"
        one.transition = .fade
        d.slides.append(one)

        var two = slide(.content)
        two.items[0].text = RichText("Lists and looks")
        var level = ParagraphStyle(level: 1), numbered = ParagraphStyle(), odd = ParagraphStyle()
        numbered.list = .number; numbered.align = .right; numbered.spacing = 1.5; numbered.before = 3.25; numbered.after = 7
        odd.list = ListKind.none; odd.indent = 0; odd.hang = 0; odd.align = .centre
        level.bullet = "✓"
        two.items[1].text = RichText([
            Paragraph([Run("Bold", style { $0.bold = true }), Run(" and "), Run("italic", style { $0.italic = true }), Run(" under", style { $0.underline = true }), Run("gone", style { $0.strike = true })]),
            Paragraph([Run("Deeper\u{2028}with a break")], level),
            Paragraph([Run("One", style { $0.size = 31.5; $0.colour = Colour(.accent2, 40, opacity: 60) })], numbered), Paragraph([Run("Two", style { $0.colour = Colour(RGB(0x12AB9F)); $0.font = "Courier New" })], numbered),
            Paragraph([]), Paragraph([Run("  spaces  and _x0041_ <&> \u{1F33B}", style { $0.font = "+head" })], odd),
            Paragraph([Run("A link", style { $0.link = "https://example.org/a?b=1&c=2" }), Run(" and mine", style { $0.link = "https://example.org/"; $0.colour = Colour(.accent3) })]),
        ])
        two.isHidden = true; two.transition = .push
        d.slides.append(two)

        var three = slide(.titleOnly), x = 20.0
        three.items[0].text = RichText("Shapes")
        for (n, f) in Figure.allCases.enumerated() where f != .free {
            var i = Item(.shape, at: CGRect(x: x, y: 150 + Double(n % 5) * 70, width: 90, height: 60))
            i.form = f; i.fill = n % 3 == 0 ? Filling([.init(0, Colour(.accent1)), .init(0.4, Colour(.accent2, -25)), .init(1, Colour(.accent3, opacity: 30))], angle: 45) : Filling(Colour(Slot.accents[n % 6], n % 2 == 0 ? 40 : 0))
            i.stroke = Border(Colour(.ink), 1.5); i.stroke!.pattern = Pattern.allCases[n % 3]
            i.turn = n % 4 == 0 ? 30.5 : 0; i.flipX = n % 5 == 0; i.flipY = n % 7 == 0
            i.box = TextBox(.middle); i.text = RichText(n % 2 == 0 ? f.title : "")
            if f == .rounded { i.adjust = [0.4] }
            if f == .speech { i.adjust = [0.1, 0.9] }
            three.items.append(i)
            if n % 5 == 4 { x += 100 }
        }
        var free = Item(.shape, at: CGRect(x: 700, y: 60, width: 80, height: 40))
        free.form = .free; free.outline = Outline(width: 200, height: 100, path: "M 0 0 L 200 0 C 200 50 100 100 0 100 Z M 20 20 L 40 20 L 30 40 Z"); free.fill = Filling(Colour(.accent4))
        three.items.append(free)
        for (n, tip) in Tip.allCases.enumerated() {
            var l = Item(.line, at: .zero)
            l.setEnds(CGPoint(x: 700, y: 200 + n * 30), CGPoint(x: n % 2 == 0 ? 850 : 600, y: 300)); l.stroke = Border(Colour(.accent2), 3, endTip: tip); l.stroke!.startTip = Tip.allCases[3 - n]
            three.items.append(l)
        }
        for n in three.items.count - 4..<three.items.count { three.items[n].groups = n % 2 == 0 ? ["a"] : ["a", "b"] }
        d.slides.append(three)

        let data = picture(), id = Pictures.id(data)
        d.pictures[id] = data
        var four = slide(.picture)
        four.items[0].text = RichText("A picture")
        let p = four.items.firstIndex { $0.place == "picture" }!
        var pic = Item(.picture, at: four.items[p].frame, place: "picture")
        pic.picture = PictureUse(id); pic.picture!.left = 0.1234; pic.picture!.bottom = 0.2; pic.about = "A blue \"field\""
        four.items[p] = pic
        var round = Item(.picture, at: CGRect(x: 100.13, y: 300.27, width: 99.99, height: 80))
        round.picture = PictureUse(id); round.form = .ellipse; round.stroke = Border(Colour(.accent1), 4); round.turn = 12
        four.items.append(round)
        four.background = Filling(picture: id)
        d.slides.append(four)

        var five = slide(.titleOnly)
        five.items[0].text = RichText("Tables")
        for (n, look) in Table.Look.allCases.enumerated() {
            var i = Item(.table, at: CGRect(x: 60, y: 160 + n * 120, width: 500, height: 102))
            var t = Table(rows: 3, columns: 4, width: 500)
            for r in 0..<3 { for c in 0..<4 { t.cells[r][c].text = RichText("\(r) × \(c)") } }
            t.look = look; t.hasHeader = n != 1; t.hasBands = n != 2
            t.cells[1][1].fill = Filling(Colour(.accent5, 60)); t.cells[1][2].text = RichText([Paragraph([Run("fat", style { $0.bold = true; $0.colour = Colour(.accent2) })])])
            t.columns = [100, 150.5, 99.5, 150]
            i.table = t
            five.items.append(i)
        }
        d.slides.append(five)

        var six = slide(.empty)
        for (n, k) in Chart.Kind.allCases.enumerated() {
            var i = Item(.chart, at: CGRect(x: 20 + n * 310, y: 60, width: 300, height: 300))
            i.chart = Chart(k, title: n == 1 ? "" : "Rain & sun", labels: ["Mon", "Tue", "", "Thu"], series: k == .pie ? [.init("Share", [1, 2, 3.5, 4])] : [.init("Rain", [1, nil, 3.25, -4]), .init("", [2, 5])])
            six.items.append(i)
        }
        six.background = Filling([.init(0, Colour(.paper)), .init(1, Colour(.accent1, 60))], angle: 90)
        six.transition = .wipe
        d.slides.append(six)
        return d
    }
}

/// Changes parts of a ZIP file, to make files as others write them.
func changed(_ data: Data, _ body: (inout [String: Data]) -> Void) throws -> Data {
    var z = try Zip(data), all: [String: Data] = [:]
    for n in z.names { all[n] = try z.read(n) }
    body(&all)
    return try Zip.write(all.sorted { $0.key < $1.key }.map { ($0.key, $0.value) })
}
extension [String: Data] {
    mutating func replace(_ name: String, _ old: String, _ new: String) {
        let t = String(decoding: self[name] ?? Data(), as: UTF8.self)
        precondition(t.contains(old), "\(name) has no \(old)")
        self[name] = Data(t.replacingOccurrences(of: old, with: new).utf8)
    }
    mutating func put(_ name: String, _ t: String) { self[name] = Data(t.utf8) }
}
/// A folder of its own that goes away again.
final class Folder {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("slides-test-" + UUID().uuidString)
    init() { try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: url) }
    subscript(_ n: String) -> URL { url.appendingPathComponent(n) }
    var names: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []).sorted() }
}
func trouble(_ body: () throws -> Void) -> Trouble? { do { try body(); return nil } catch { return error as? Trouble } }
