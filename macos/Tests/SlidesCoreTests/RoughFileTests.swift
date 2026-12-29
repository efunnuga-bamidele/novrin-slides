import CoreGraphics
import Foundation
import Testing
@testable import SlidesCore

/// Files that are allowed but rare, and files with impossible numbers in them.
@Suite struct RoughFiles {
    typealias F = Foreign
    private func has(_ o: Opened, _ t: String) -> Bool { o.losses.contains { $0.what.lowercased().contains(t.lowercased()) } }
    private let square = Foreign.box(0, 0, 1_270_000, 1_270_000), words = "<a:p><a:r><a:t>x</a:t></a:r></a:p>"
    private func rect(_ more: String) -> String { F.shape("", square + "<a:prstGeom prst=\"rect\"/>" + more, words) }

    /// Opening such a file may be refused, but must never end the app.
    @Test(arguments: ["1e30", "-1e30", "1e300", "-1e300", "1e309", "nan", "-nan", "inf", "-9223372036854775808", "9223372036854775807", "1e-320", "0"]) func impossibleNumbers(_ v: String) throws {
        func open(_ s: String, _ body: (inout [String: Data]) -> Void = { _ in }) { _ = trouble { let o = try F.read(s, body); _ = try PptxWriter.write(o.deck); _ = Painter().image(o.deck.slides[0], o.deck, number: 1, width: 200) } }
        for m in ["alpha", "lumMod", "lumOff", "tint", "shade", "satMod", "hueOff"] {
            open(rect("<a:solidFill><a:schemeClr val=\"accent1\"><a:\(m) val=\"\(v)\"/></a:schemeClr></a:solidFill>"))
            open(rect("<a:solidFill><a:schemeClr val=\"accent1\"><a:lumMod val=\"-\(v)\"/><a:\(m) val=\"\(v)\"/></a:schemeClr></a:solidFill>"))
        }
        open(rect("<a:gradFill><a:gsLst><a:gs pos=\"\(v)\"><a:scrgbClr r=\"\(v)\" g=\"0\" b=\"0\"/></a:gs><a:gs pos=\"0\"><a:hslClr hue=\"\(v)\" sat=\"\(v)\" lum=\"\(v)\"/></a:gs></a:gsLst><a:lin ang=\"\(v)\"/></a:gradFill>"))
        let style = "<p:style><a:lnRef idx=\"\(v)\"><a:schemeClr val=\"accent1\"/></a:lnRef><a:fillRef idx=\"\(v)\"><a:schemeClr val=\"accent1\"/></a:fillRef><a:effectRef idx=\"\(v)\"/><a:fontRef idx=\"minor\"/></p:style>"
        open(F.shape("", square + "<a:prstGeom prst=\"rect\"/>", words, style: style))
        open("") { $0.replace("ppt/slideMasters/slideMaster1.xml", "idx=\"1001\"", "idx=\"\(v)\"") }
        for kind in ["bentConnector2", "bentConnector3", "curvedConnector2", "curvedConnector3", "roundRect", "wedgeRoundRectCallout"] {
            open(F.shape("", "<a:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"\(v)\" cy=\"\(v)\"/></a:xfrm><a:prstGeom prst=\"\(kind)\"><a:avLst/></a:prstGeom>", words))
            open(F.shape("", square + "<a:prstGeom prst=\"\(kind)\"><a:avLst><a:gd name=\"adj1\" fmla=\"val \(v)\"/><a:gd name=\"adj\" fmla=\"val \(v)\"/></a:avLst></a:prstGeom>", words))
        }
        let start = "<a:moveTo><a:pt x=\"0\" y=\"0\"/></a:moveTo>", line = "<a:lnTo><a:pt x=\"100\" y=\"100\"/></a:lnTo>"
        open(F.shape("", square + "<a:custGeom><a:pathLst><a:path w=\"100000\" h=\"100000\">\(start)\(line)</a:path><a:path w=\"\(v)\" h=\"\(v)\">\(start)\(line)</a:path></a:pathLst></a:custGeom>"))
        for a in ["wR", "hR", "stAng", "swAng"] {
            let all = ["wR", "hR", "stAng", "swAng"].map { "\($0)=\"\($0 == a ? v : "5400000")\"" }.joined(separator: " ")
            open(F.shape("", square + "<a:custGeom><a:pathLst><a:path w=\"100\" h=\"100\">\(start)<a:arcTo \(all)/></a:path></a:pathLst></a:custGeom>"))
        }
        open(F.shape("", square + "<a:custGeom><a:gdLst><a:gd name=\"q\" fmla=\"*/ \(v) \(v) 3\"/></a:gdLst><a:pathLst><a:path w=\"100\" h=\"100\">\(start)<a:lnTo><a:pt x=\"q\" y=\"q\"/></a:lnTo></a:path></a:pathLst></a:custGeom>"))
        let group = "<p:grpSp><p:nvGrpSpPr><p:cNvPr id=\"5\" name=\"g\"/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr><a:xfrm rot=\"\(v)\"><a:off x=\"\(v)\" y=\"0\"/><a:ext cx=\"\(v)\" cy=\"100\"/><a:chOff x=\"0\" y=\"\(v)\"/><a:chExt cx=\"1\" cy=\"\(v)\"/></a:xfrm></p:grpSpPr>\(rect(""))</p:grpSp>"
        open(group + group)
        open("<p:graphicFrame><p:nvGraphicFramePr><p:cNvPr id=\"4\" name=\"t\"/><p:cNvGraphicFramePr/><p:nvPr/></p:nvGraphicFramePr><p:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"\(v)\" cy=\"100\"/></p:xfrm><a:graphic><a:graphicData uri=\"x\"><a:tbl><a:tblPr/><a:tblGrid><a:gridCol w=\"\(v)\"/></a:tblGrid><a:tr h=\"\(v)\"><a:tc gridSpan=\"\(v)\"><a:txBody><a:bodyPr/>\(words)</a:txBody></a:tc></a:tr></a:tbl></a:graphicData></a:graphic></p:graphicFrame>")
    }
    /// The safety copy would bring such a chart back at every start.
    @Test func chartsWithImpossibleNumbers() throws {
        let odd: [Double?] = [1e308, -1e308, 1.7e308, -1.7e308, 5e-324, -5e-324, 1e-300, 0, nil, 1, -1, 1e15, 1e15 + 1]
        let c = CGContext(data: nil, width: 40, height: 40, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let art = ChartArt(theme: Theme.all(CGSize(width: 960, height: 540))[0], size: 14)
        for kind in [Chart.Kind.bars, .line, .pie] { for a in odd { for b in odd {
            for size in [CGSize(width: 400, height: 300), CGSize(width: 1, height: 1), CGSize(width: 2_000, height: 60)] { art.draw(Chart(kind, title: "t", labels: ["a", "b"], series: [.init("s", [a, b])]), in: CGRect(origin: .zero, size: size), c) }
        } } }
    }
    /// The strict kind of the standard writes 75% where others write 75000, and may write lengths with a unit.
    @Test func percentAndUnits() throws {
        func slide(_ p: (Int) -> String, _ inch: String) -> String {
            F.shape("", "<a:xfrm><a:off x=\"\(inch)\" y=\"0\"/><a:ext cx=\"\(inch)\" cy=\"\(inch)\"/></a:xfrm><a:prstGeom prst=\"rect\"/><a:gradFill><a:gsLst><a:gs pos=\"\(p(25))\"><a:schemeClr val=\"accent1\"><a:lumMod val=\"\(p(75))\"/></a:schemeClr></a:gs><a:gs pos=\"\(p(100))\"><a:schemeClr val=\"accent2\"><a:lumMod val=\"\(p(40))\"/><a:lumOff val=\"\(p(60))\"/><a:alpha val=\"\(p(50))\"/></a:schemeClr></a:gs></a:gsLst><a:lin ang=\"0\"/></a:gradFill>", "<a:p><a:pPr marL=\"\(inch)\"><a:lnSpc><a:spcPct val=\"\(p(150))\"/></a:lnSpc><a:spcBef><a:spcPct val=\"\(p(20))\"/></a:spcBef></a:pPr><a:r><a:t>x</a:t></a:r></a:p>")
                + "<p:pic><p:nvPicPr><p:cNvPr id=\"4\" name=\"v\"/><p:cNvPicPr/><p:nvPr/></p:nvPicPr><p:blipFill><a:blip r:embed=\"rId8\"><a:alphaModFix amt=\"\(p(100))\"/></a:blip><a:srcRect l=\"\(p(10))\" r=\"\(p(0))\"/><a:stretch><a:fillRect/></a:stretch></p:blipFill><p:spPr>\(square)<a:prstGeom prst=\"rect\"/></p:spPr></p:pic>"
        }
        func open(_ s: String) throws -> Opened { try F.read(s, slideRels: [("rId8", "image", "../media/image1.png")]) { $0["ppt/media/image1.png"] = Sample.picture() } }
        let usual = try open(slide({ String($0 * 1_000) }, "914400"))
        #expect(usual.losses.isEmpty, "\(usual.losses)")
        for inch in ["1in", "2.54cm", "25.4mm", "72pt", "6pc", "6pi"] {
            let strict = try open(slide({ "\($0)%" }, inch))
            #expect(strict.deck == usual.deck && strict.losses.isEmpty, "\(inch) \(strict.losses)")
        }
        let i = usual.deck.slides[0].items
        #expect(i[0].x == 72 && i[0].fill?.stops.map(\.colour) == [Colour(.accent1, -25), Colour(.accent2, 60, opacity: 50)] && i[1].picture?.left == 0.1)
    }
    /// The second thing in one place becomes free, and looks as it did.
    @Test func twoThingsInOnePlaceKeepTheirLooks() throws {
        let text = "<a:p><a:r><a:t>Same</a:t></a:r></a:p>"
        for (a, b) in [("idx=\"1\"", "idx=\"1\""), ("type=\"title\"", "type=\"title\""), ("idx=\"1\"", "type=\"obj\" idx=\"14\"")] {
            let o = try F.read(F.shape(a, "", text) + F.shape(b, "", text)), s = o.deck.slides[0]
            #expect(s.items.count == 2 && s.items[0].place != nil && s.items[1].place == nil)
            func look(_ i: Item) -> LevelStyle {
                var l = (o.deck.place(i, s)?.levels ?? o.deck.theme.free)[0]
                let p = i.text.paragraphs[0], r = p.runs[0].style
                l.size = r.size ?? l.size; l.colour = r.colour ?? l.colour; l.font = r.font ?? l.font; l.bold = r.bold ?? l.bold
                l.list = p.style.list ?? l.list; l.bullet = p.style.bullet ?? l.bullet; l.indent = p.style.indent ?? l.indent; l.hang = p.style.hang ?? l.hang; l.before = p.style.before ?? l.before; l.spacing = p.style.spacing ?? l.spacing
                return l
            }
            #expect(look(s.items[1]) == look(s.items[0]) && look(s.items[1]).size > 20, "\(b)")
        }
    }
    @Test func whatTheDesignHoldsIsNamed() throws {
        let master = "ppt/slideMasters/slideMaster1.xml", layout = "ppt/slideLayouts/slideLayout1.xml", theme = "ppt/theme/theme1.xml"
        #expect(try F.read("").losses.isEmpty)
        func lost(_ part: String, _ a: String, _ b: String) throws -> Opened { try F.read("") { $0.replace(part, a, b) } }
        #expect(has(try lost(theme, "</a:themeElements>", "</a:themeElements><a:objectDefaults><a:spDef><a:spPr/></a:spDef></a:objectDefaults>"), "new shapes"))
        #expect(has(try lost(theme, "</a:themeElements>", "</a:themeElements><a:extraClrSchemeLst><a:extraClrScheme/></a:extraClrSchemeLst>"), "colour sets"))
        #expect(try lost(theme, "</a:themeElements>", "</a:themeElements><a:objectDefaults/><a:extraClrSchemeLst/>").losses.isEmpty)
        #expect(has(try lost(theme, "<a:latin typeface=\"Calibri\"/>", "<a:latin typeface=\"Calibri\"/><a:ea typeface=\"Meiryo\"/><a:cs typeface=\"\"/>"), "other scripts"))
        #expect(try lost(theme, "<a:latin typeface=\"Calibri\"/>", "<a:latin typeface=\"Calibri\"/><a:ea typeface=\"\"/><a:cs typeface=\"\"/>").losses.isEmpty)
        #expect(has(try lost(layout, "</p:sldLayout>", "<p:transition><p:fade/></p:transition></p:sldLayout>"), "transitions"))
        #expect(has(try lost(master, "</p:sldMaster>", "<p:timing><p:tnLst><p:par><p:cTn><p:childTnLst/></p:cTn></p:par></p:tnLst></p:timing></p:sldMaster>"), "animations"))
        #expect(has(try lost(layout, "</p:spTree>", F.shape("type=\"dt\" idx=\"10\"", square) + "</p:spTree>"), "date, footer and number"))
        #expect(has(try lost(layout, "<p:ph idx=\"1\"/>", "<p:ph idx=\"1\" hasCustomPrompt=\"1\"/>"), "hints"))
    }
    @Test func whatTextAndShapesLoseIsNamed() throws {
        func run(_ pr: String) -> String { F.shape("", square, "<a:p><a:r><a:rPr>\(pr)</a:rPr><a:t>x</a:t></a:r></a:p>") }
        for f in ["ea", "cs", "sym"] {
            #expect(has(try F.read(run("<a:latin typeface=\"Arial\"/><a:\(f) typeface=\"Meiryo\"/>")), "other scripts"), "\(f)")
            for same in ["<a:latin typeface=\"Arial\"/><a:\(f) typeface=\"Arial\"/>", "<a:\(f) typeface=\"+mn-\(f)\"/>"] { let o = try F.read(run(same)); #expect(o.losses.isEmpty, "\(same) \(o.losses)") }
        }
        func lines(_ size: String) throws -> Opened { try F.read(F.shape("idx=\"1\"", "", "<a:p><a:r><a:t>a</a:t></a:r><a:endParaRPr sz=\"900\"/></a:p><a:p><a:endParaRPr\(size)/></a:p>")) }
        #expect(has(try lines(" sz=\"900\""), "empty lines"))
        for same in ["", " sz=\"2800\""] { let o = try lines(same); #expect(o.losses.isEmpty, "\(same) \(o.losses)") }
        func free(_ path: String, _ rect: String = "<a:rect l=\"0\" t=\"0\" r=\"r\" b=\"b\"/>") throws -> Opened { try F.read(F.shape("", square + "<a:custGeom>\(rect)<a:pathLst><a:path w=\"100\" h=\"100\"\(path)><a:moveTo><a:pt x=\"0\" y=\"0\"/></a:moveTo><a:lnTo><a:pt x=\"100\" y=\"100\"/></a:lnTo></a:path></a:pathLst></a:custGeom>", words)) }
        for o in [try free(""), try free("", ""), try free(" fill=\"norm\" stroke=\"1\"")] { #expect(o.losses.isEmpty, "\(o.losses)") }
        for o in [try free(" fill=\"none\""), try free(" stroke=\"0\""), try free("", "<a:rect l=\"20\" t=\"0\" r=\"r\" b=\"b\"/>")] { #expect(has(o, "free shapes"), "\(o.losses)") }
        let link = try F.read(run("<a:hlinkClick r:id=\"rId5\" tooltip=\"Look\"/>"), slideRels: [("rId5", "hyperlink", "https://example.org/")])
        #expect(has(link, "hints on links"))
        #expect(has(try F.read(rect("").replacingOccurrences(of: "name=\"x\"", with: "name=\"x\" title=\"T\"")), "titles"))
    }
    /// Signs nobody sees, and words that look like the file's own spelling of a sign, must not keep anybody from saving.
    @Test(arguments: ["\u{FEFF}Hello", "Hel\u{FEFF}lo", "a _x000D_ b", "_x0041_", "_x005F_x000D_", "\u{200B}a\u{200F}"]) func oddWordsCanBeSaved(_ t: String) throws {
        var d = Deck(slides: [Deck.newSlide(Deck().theme.layout(.title))])
        d.slides[0].items[0].text = RichText(t); d.slides[0].items[0].about = t; d.slides[0].notes = t
        var c = Item(.chart, id: "c", at: CGRect(x: 10, y: 10, width: 300, height: 200))
        c.chart = Chart(.bars, title: t, labels: [t, "b"], series: [.init(t, [1, 2])]); c.about = t
        d.slides[0].items.append(c)
        d.theme.name = t; d.theme.layouts[0].name = t; d.properties["title"] = t
        let back = try Opened.read(PptxWriter.write(d)), now = t.replacingOccurrences(of: "\u{FEFF}", with: ""), i = back.deck.slides[0].items
        #expect(back.losses.isEmpty && i[0].text.plain == now && i[0].about == now && back.deck.slides[0].notes == now && i.last!.chart?.title == now && i.last!.chart?.labels[0] == now && i.last!.chart?.series[0].name == now)
        #expect(back.deck.theme.layouts[0].name == now && back.deck.properties["title"] == now)
    }
}
