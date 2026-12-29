import CoreGraphics
import Foundation
import Testing
@testable import SlidesCore

/// Files as PowerPoint and others write them: put together here by hand from the published standard.
enum Foreign {
    static let ns = "xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\" xmlns:p=\"http://schemas.openxmlformats.org/presentationml/2006/main\""
    static let rel = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/"
    static func rels(_ r: [(String, String, String)]) -> String { "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" + r.map { "<Relationship Id=\"\($0.0)\" Type=\"\(rel)\($0.1)\" Target=\"\($0.2)\"\($0.2.contains("://") ? " TargetMode=\"External\"" : "")/>" }.joined() + "</Relationships>" }
    static func tree(_ s: String) -> String { "<p:cSld><p:spTree><p:nvGrpSpPr><p:cNvPr id=\"1\" name=\"\"/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr/>\(s)</p:spTree></p:cSld>" }
    static func box(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ more: String = "") -> String { "<a:xfrm\(more)><a:off x=\"\(x)\" y=\"\(y)\"/><a:ext cx=\"\(w)\" cy=\"\(h)\"/></a:xfrm>" }
    static func shape(_ ph: String = "", _ pr: String = "", _ body: String = "<a:p/>", style: String = "", bodyPr: String = "<a:bodyPr/>") -> String {
        "<p:sp><p:nvSpPr><p:cNvPr id=\"9\" name=\"x\"/><p:cNvSpPr/><p:nvPr>\(ph.isEmpty ? "" : "<p:ph \(ph)/>")</p:nvPr></p:nvSpPr><p:spPr>\(pr)</p:spPr>\(style)<p:txBody>\(bodyPr)<a:lstStyle/>\(body)</p:txBody></p:sp>"
    }
    static let theme = "<a:theme xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" name=\"Office\"><a:themeElements><a:clrScheme name=\"o\"><a:dk1><a:sysClr val=\"windowText\" lastClr=\"000000\"/></a:dk1><a:lt1><a:sysClr val=\"window\" lastClr=\"FFFFFF\"/></a:lt1><a:dk2><a:srgbClr val=\"44546A\"/></a:dk2><a:lt2><a:srgbClr val=\"E7E6E6\"/></a:lt2><a:accent1><a:srgbClr val=\"4472C4\"/></a:accent1><a:accent2><a:srgbClr val=\"ED7D31\"/></a:accent2><a:accent3><a:srgbClr val=\"A5A5A5\"/></a:accent3><a:accent4><a:srgbClr val=\"FFC000\"/></a:accent4><a:accent5><a:srgbClr val=\"5B9BD5\"/></a:accent5><a:accent6><a:srgbClr val=\"70AD47\"/></a:accent6><a:hlink><a:srgbClr val=\"0563C1\"/></a:hlink><a:folHlink><a:srgbClr val=\"954F72\"/></a:folHlink></a:clrScheme><a:fontScheme name=\"o\"><a:majorFont><a:latin typeface=\"Calibri Light\"/></a:majorFont><a:minorFont><a:latin typeface=\"Calibri\"/></a:minorFont></a:fontScheme><a:fmtScheme name=\"o\"><a:fillStyleLst><a:solidFill><a:schemeClr val=\"phClr\"/></a:solidFill><a:solidFill><a:schemeClr val=\"phClr\"/></a:solidFill><a:solidFill><a:schemeClr val=\"phClr\"/></a:solidFill></a:fillStyleLst><a:lnStyleLst><a:ln w=\"6350\"><a:solidFill><a:schemeClr val=\"phClr\"/></a:solidFill></a:ln><a:ln w=\"12700\"><a:solidFill><a:schemeClr val=\"phClr\"/></a:solidFill></a:ln></a:lnStyleLst><a:effectStyleLst><a:effectStyle><a:effectLst/></a:effectStyle></a:effectStyleLst><a:bgFillStyleLst><a:solidFill><a:schemeClr val=\"phClr\"/></a:solidFill></a:bgFillStyleLst></a:fmtScheme></a:themeElements></a:theme>"

    /// One slide with this on it; the design is like PowerPoint's own “Office Theme”.
    static func file(_ slide: String, after: String = "", slideRels: [(String, String, String)] = [], attributes: String = "", _ body: (inout [String: Data]) -> Void = { _ in }) throws -> Data {
        var z: [String: Data] = [:]
        z.put("[Content_Types].xml", "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"/>")
        z.put("_rels/.rels", rels([("rId1", "officeDocument", "ppt/presentation.xml")]))
        z.put("ppt/_rels/presentation.xml.rels", rels([("rId1", "slideMaster", "slideMasters/slideMaster1.xml"), ("rId2", "slide", "slides/slide1.xml")]))
        z.put("ppt/presentation.xml", "<p:presentation \(ns)><p:sldMasterIdLst><p:sldMasterId id=\"2147483648\" r:id=\"rId1\"/></p:sldMasterIdLst><p:sldIdLst><p:sldId id=\"256\" r:id=\"rId2\"/></p:sldIdLst><p:sldSz cx=\"12192000\" cy=\"6858000\"/><p:notesSz cx=\"6858000\" cy=\"9144000\"/></p:presentation>")
        z.put("ppt/slideMasters/_rels/slideMaster1.xml.rels", rels([("rId1", "slideLayout", "../slideLayouts/slideLayout1.xml"), ("rId2", "theme", "../theme/theme1.xml")]))
        z.put("ppt/theme/theme1.xml", theme)
        let title = shape("type=\"title\"", box(838200, 365125, 10515600, 1325563), "<a:p><a:r><a:t>Click</a:t></a:r></a:p>", bodyPr: "<a:bodyPr anchor=\"ctr\"><a:normAutofit/></a:bodyPr>"), text = shape("type=\"body\" idx=\"1\"", box(838200, 1825625, 10515600, 4351338))
        z.put("ppt/slideMasters/slideMaster1.xml", "<p:sldMaster \(ns)>" + tree(title + text).replacingOccurrences(of: "<p:cSld>", with: "<p:cSld><p:bg><p:bgRef idx=\"1001\"><a:schemeClr val=\"bg1\"/></p:bgRef></p:bg>") + "<p:clrMap bg1=\"lt1\" tx1=\"dk1\" bg2=\"lt2\" tx2=\"dk2\" accent1=\"accent1\" accent2=\"accent2\" accent3=\"accent3\" accent4=\"accent4\" accent5=\"accent5\" accent6=\"accent6\" hlink=\"hlink\" folHlink=\"folHlink\"/><p:sldLayoutIdLst><p:sldLayoutId id=\"2147483649\" r:id=\"rId1\"/></p:sldLayoutIdLst><p:txStyles><p:titleStyle><a:lvl1pPr algn=\"l\"><a:lnSpc><a:spcPct val=\"90000\"/></a:lnSpc><a:spcBef><a:spcPct val=\"0\"/></a:spcBef><a:buNone/><a:defRPr sz=\"4400\"><a:solidFill><a:schemeClr val=\"tx1\"/></a:solidFill><a:latin typeface=\"+mj-lt\"/></a:defRPr></a:lvl1pPr></p:titleStyle><p:bodyStyle><a:lvl1pPr marL=\"228600\" indent=\"-228600\"><a:spcBef><a:spcPts val=\"1000\"/></a:spcBef><a:buFont typeface=\"Arial\"/><a:buChar char=\"•\"/><a:defRPr sz=\"2800\"/></a:lvl1pPr><a:lvl2pPr marL=\"685800\" indent=\"-228600\"><a:buFont typeface=\"Wingdings\"/><a:buChar char=\"§\"/><a:defRPr sz=\"2400\"/></a:lvl2pPr></p:bodyStyle><p:otherStyle/></p:txStyles></p:sldMaster>")
        z.put("ppt/slideLayouts/_rels/slideLayout1.xml.rels", rels([("rId1", "slideMaster", "../slideMasters/slideMaster1.xml")]))
        z.put("ppt/slideLayouts/slideLayout1.xml", "<p:sldLayout \(ns) type=\"obj\">" + tree(shape("type=\"title\"") + shape("idx=\"1\"") + shape("type=\"sldNum\" idx=\"12\"", box(8610600, 6356350, 2743200, 365125))).replacingOccurrences(of: "<p:cSld>", with: "<p:cSld name=\"Title and Content\">") + "</p:sldLayout>")
        z.put("ppt/slides/_rels/slide1.xml.rels", rels([("rId1", "slideLayout", "../slideLayouts/slideLayout1.xml")] + slideRels))
        z.put("ppt/slides/slide1.xml", "<p:sld \(ns)\(attributes)>" + tree(slide) + after + "</p:sld>")
        body(&z)
        return try Zip.write(z.sorted { $0.key < $1.key }.map { ($0.key, $0.value) })
    }
    static func read(_ slide: String, after: String = "", slideRels: [(String, String, String)] = [], attributes: String = "", _ body: (inout [String: Data]) -> Void = { _ in }) throws -> Opened { try Opened.read(file(slide, after: after, slideRels: slideRels, attributes: attributes, body)) }
}

@Suite struct PptxReading {
    typealias F = Foreign
    private func has(_ o: Opened, _ t: String, _ slides: [Int]? = [1]) -> Bool { o.losses.contains { $0.what.lowercased().contains(t.lowercased()) && (slides == nil || $0.slides == slides!) } }

    @Test func plainSlideInheritsEverything() throws {
        let o = try F.read(F.shape("type=\"title\"", "", "<a:p><a:r><a:rPr lang=\"en-GB\" dirty=\"0\"/><a:t>Hello &amp; you</a:t></a:r><a:endParaRPr lang=\"en-GB\"/></a:p>") + F.shape("idx=\"1\"", "", "<a:p><a:r><a:t>One</a:t></a:r></a:p><a:p><a:pPr lvl=\"1\"/><a:r><a:rPr b=\"1\"/><a:t>Two</a:t></a:r></a:p>"))
        #expect(o.losses.isEmpty && o.hints.isEmpty, "\(o.losses)")
        let s = o.deck.slides[0], l = o.deck.layout(s)
        #expect(o.deck.size == CGSize(width: 960, height: 540) && l.name == "Title and Content" && l.kind == .content)
        #expect(s.items.map(\.place) == ["title", "text"] && s.title == "Hello & you")
        #expect(s.items[0].frame == CGRect(x: 66, y: 28.75, width: 828, height: 104.38) && s.items[0].box.anchor == .middle && s.items[0].box.fit == .shrink)
        #expect(l.places[0].levels[0].size == 44 && l.places[0].levels[0].font == "+head" && l.places[0].levels[0].spacing == 0.9 && l.places[0].levels[0].colour == Colour(.ink))
        #expect(l.places[1].levels[1].bullet == "▪" && l.places[1].levels[1].indent == 54 && l.places[1].levels[1].hang == 18 && l.places[1].levels[0].before == 10)
        #expect(s.items[1].text.paragraphs[1].style.level == 1 && s.items[1].text.paragraphs[1].runs[0].style == Sample.style { $0.bold = true })
        #expect(o.deck.theme[.accent1] == RGB(0x4472C4) && o.deck.theme.background == Filling(Colour(.paper)))
        // Written by us it is the same, and stays without losses
        let again = try Opened.read(PptxWriter.write(o.deck))
        #expect(again.losses.isEmpty && again.deck.slides[0].items.map(\.text) == s.items.map(\.text) && again.deck.slides[0].items.map(\.frame) == s.items.map(\.frame))
    }
    @Test func coloursAndStyles() throws {
        let style = "<p:style><a:lnRef idx=\"2\"><a:schemeClr val=\"accent1\"><a:shade val=\"50000\"/></a:schemeClr></a:lnRef><a:fillRef idx=\"1\"><a:schemeClr val=\"accent1\"/></a:fillRef><a:effectRef idx=\"0\"><a:schemeClr val=\"accent1\"/></a:effectRef><a:fontRef idx=\"minor\"><a:schemeClr val=\"lt1\"/></a:fontRef></p:style>"
        let o = try F.read(F.shape("", F.box(0, 0, 1270000, 1270000) + "<a:prstGeom prst=\"ellipse\"><a:avLst/></a:prstGeom>", "<a:p><a:r><a:t>x</a:t></a:r></a:p>", style: style)
            + F.shape("", F.box(0, 0, 1270000, 1270000) + "<a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom><a:solidFill><a:schemeClr val=\"accent2\"><a:lumMod val=\"40000\"/><a:lumOff val=\"60000\"/><a:alpha val=\"50000\"/></a:schemeClr></a:solidFill><a:ln><a:noFill/></a:ln>", style: style))
        let i = o.deck.slides[0].items
        #expect(o.losses.isEmpty, "\(o.losses)")
        #expect(i[0].form == .ellipse && i[0].fill == Filling(Colour(.accent1)) && i[0].stroke?.width == 1 && i[0].text.paragraphs[0].runs[0].style.colour == Colour(.paper))
        #expect(i[1].fill == Filling(Colour(.accent2, 60, opacity: 50)) && i[1].stroke == nil)
    }
    @Test func groupsAreFlattened() throws {
        let inner = F.shape("", F.box(100, 100, 100, 50) + "<a:prstGeom prst=\"rect\"/>")
        func group(_ more: String) throws -> Item {
            try F.read("<p:grpSp><p:nvGrpSpPr><p:cNvPr id=\"5\" name=\"g\"/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr><a:xfrm\(more)><a:off x=\"1270000\" y=\"1270000\"/><a:ext cx=\"2540000\" cy=\"2540000\"/><a:chOff x=\"100\" y=\"100\"/><a:chExt cx=\"200\" cy=\"200\"/></a:xfrm></p:grpSpPr>\(inner)</p:grpSp>").deck.slides[0].items[0]
        }
        #expect(try group("").frame == CGRect(x: 100, y: 100, width: 100, height: 50))
        #expect(try group(" flipH=\"1\"").frame == CGRect(x: 200, y: 100, width: 100, height: 50))
        let turned = try group(" rot=\"5400000\"")
        // A group with one thing in it is no group
        #expect(turned.turn == 90 && turned.frame.middle == CGPoint(x: 275, y: 150) && turned.groups.isEmpty)
    }
    @Test func whatIsUnknownIsNamed() throws {
        let video = "<p:pic><p:nvPicPr><p:cNvPr id=\"4\" name=\"v\"/><p:cNvPicPr/><p:nvPr><a:videoFile r:link=\"rId9\"/></p:nvPr></p:nvPicPr><p:blipFill><a:blip r:embed=\"rId8\"/><a:stretch><a:fillRect/></a:stretch></p:blipFill><p:spPr>\(F.box(0, 0, 1270000, 1270000))<a:prstGeom prst=\"rect\"/></p:spPr></p:pic>"
        let o = try F.read(video + F.shape("", F.box(0, 0, 1270000, 1270000) + "<a:prstGeom prst=\"sun\"/><a:effectLst><a:outerShdw blurRad=\"50800\"/></a:effectLst>") + F.shape("type=\"sldNum\" idx=\"12\"", "", "<a:p><a:fld id=\"{0}\" type=\"slidenum\"><a:t>1</a:t></a:fld></a:p>") + "<p:sparkles/>",
                           after: "<p:transition advTm=\"3000\"><p:wheel/></p:transition><p:timing><p:tnLst><p:par><p:cTn><p:childTnLst/></p:cTn></p:par></p:tnLst></p:timing>",
                           slideRels: [("rId8", "image", "../media/image1.png"), ("rId9", "video", "../media/v.mp4"), ("rId7", "comments", "../comments/comment1.xml")]) {
            $0["ppt/media/image1.png"] = Sample.picture(); $0["ppt/media/v.mp4"] = Data([1, 2]); $0.put("ppt/comments/comment1.xml", "<x/>"); $0["ppt/vbaProject.bin"] = Data([1]); $0.put("customXml/item1.xml", "<x/>")
        }
        #expect(o.kind == .powerPointWithMacros)
        for t in ["Videos", "sun", "Shadows", "number", "sparkles", "go on by themselves", "transitions", "Animations", "Comments"] { #expect(has(o, t), "\(t) in \(o.losses)") }
        for t in ["Macros", "other programs"] { #expect(has(o, t, []), "\(t)") }
        #expect(o.deck.slides[0].items.contains { $0.kind == .picture } && o.deck.slides[0].transition == .fade)
        #expect(o.deck.slides[0].items.contains { $0.text.paragraphs[0].runs.first?.field == .number })
    }
    /// A linked picture would tell its owner who opens the file.
    @Test func linkedPicturesAreNotLoaded() throws {
        let o = try F.read("<p:pic><p:nvPicPr><p:cNvPr id=\"4\" name=\"v\"/><p:cNvPicPr/><p:nvPr/></p:nvPicPr><p:blipFill><a:blip r:link=\"rId9\"/></p:blipFill><p:spPr>\(F.box(0, 0, 100, 100))</p:spPr></p:pic>", slideRels: [("rId9", "image", "https://example.org/spy.png")])
        #expect(has(o, "Linked pictures") && o.deck.slides[0].items.isEmpty && o.deck.pictures.isEmpty)
    }
    @Test func newerThingsLeaveTheirPicture() throws {
        let o = try F.read("<mc:AlternateContent xmlns:mc=\"http://schemas.openxmlformats.org/markup-compatibility/2006\"><mc:Choice Requires=\"am3d\"><p:sp/></mc:Choice><mc:Fallback>\(F.shape("", F.box(0, 0, 1270000, 1270000) + "<a:prstGeom prst=\"rect\"/>"))</mc:Fallback></mc:AlternateContent>")
        #expect(has(o, "newer PowerPoint") && o.deck.slides[0].items.count == 1)
    }
    @Test func freeShapesAndConnectors() throws {
        let path = "<a:custGeom><a:avLst/><a:gdLst><a:gd name=\"half\" fmla=\"*/ w 1 2\"/></a:gdLst><a:pathLst><a:path w=\"1270000\" h=\"1270000\"><a:moveTo><a:pt x=\"0\" y=\"0\"/></a:moveTo><a:lnTo><a:pt x=\"half\" y=\"b\"/></a:lnTo><a:arcTo wR=\"100\" hR=\"100\" stAng=\"0\" swAng=\"5400000\"/><a:close/></a:path></a:pathLst></a:custGeom>"
        let line = "<p:cxnSp><p:nvCxnSpPr><p:cNvPr id=\"4\" name=\"c\"/><p:cNvCxnSpPr/><p:nvPr/></p:nvCxnSpPr><p:spPr>\(F.box(0, 0, 1270000, 635000, " flipV=\"1\""))<a:prstGeom prst=\"straightConnector1\"><a:avLst/></a:prstGeom><a:ln w=\"25400\"><a:solidFill><a:schemeClr val=\"tx1\"/></a:solidFill><a:tailEnd type=\"triangle\"/></a:ln></p:spPr></p:cxnSp>"
        let o = try F.read(F.shape("", F.box(0, 0, 1270000, 1270000) + path) + line), i = o.deck.slides[0].items
        #expect(o.losses.isEmpty, "\(o.losses)")
        #expect(i[0].form == .free && i[0].outline!.path.hasPrefix("M 0 0 L 635000 1270000 C"))
        #expect(i[1].kind == .line && i[1].ends.0 == CGPoint(x: 0, y: 50) && i[1].ends.1 == CGPoint(x: 100, y: 0) && i[1].stroke?.endTip == .arrow && i[1].stroke?.width == 2)
    }
    @Test func strangeFilesDoNotCrash() throws {
        #expect(trouble { _ = try F.read("") { $0["ppt/slides/slide1.xml"] = nil } } != nil)
        #expect(trouble { _ = try F.read("") { $0["ppt/theme/theme1.xml"] = nil } } != nil)
        #expect(trouble { _ = try F.read("") { $0.replace("ppt/slides/slide1.xml", "</p:sld>", "") } } != nil)
        #expect(trouble { _ = try F.read("") { $0.replace("ppt/presentation.xml", "12192000", "1e99") } } != nil)
        #expect(trouble { _ = try F.read("") { $0.replace("ppt/slides/slide1.xml", "<p:sld ", "<!DOCTYPE x [<!ENTITY a SYSTEM \"file:///etc/passwd\">]><p:sld ") } } != nil)
        for v in ["-5", "nan", "inf", "1e300", "99999999999999999999", ""] { _ = trouble { _ = try F.read(F.shape("", "<a:xfrm rot=\"\(v)\"><a:off x=\"\(v)\" y=\"\(v)\"/><a:ext cx=\"\(v)\" cy=\"\(v)\"/></a:xfrm><a:prstGeom prst=\"rect\"/><a:ln w=\"\(v)\"><a:solidFill><a:srgbClr val=\"\(v)\"/></a:solidFill></a:ln>", "<a:p><a:pPr marL=\"\(v)\" lvl=\"\(v)\"><a:lnSpc><a:spcPct val=\"\(v)\"/></a:lnSpc></a:pPr><a:r><a:rPr sz=\"\(v)\"/><a:t>x</a:t></a:r></a:p>")) } }
        // A design that names itself
        _ = trouble { _ = try F.read("") { $0.replace("ppt/slideMasters/_rels/slideMaster1.xml.rels", "../slideLayouts/slideLayout1.xml", "slideMaster1.xml") } }
    }
    @Test func textOutsideAPlaceUsesTheDefaults() throws {
        let o = try F.read(F.shape("", F.box(0, 0, 1270000, 1270000), "<a:p><a:pPr algn=\"ctr\"/><a:r><a:rPr sz=\"2000\" u=\"sng\"><a:hlinkClick r:id=\"rId5\"/></a:rPr><a:t>Go</a:t></a:r><a:br/><a:r><a:t>on</a:t></a:r></a:p>"), slideRels: [("rId5", "hyperlink", "https://example.org/")]), i = o.deck.slides[0].items[0]
        #expect(i.text.plain == "Go\u{2028}on" && i.text.paragraphs[0].style.align == .centre && i.text.paragraphs[0].runs[0].style.link == "https://example.org/" && i.text.paragraphs[0].runs[0].style.size == 20)
        #expect(o.losses.isEmpty, "\(o.losses)")
    }
    @Test func hiddenSlidesNotesAndNoSlides() throws {
        let o = try F.read("", slideRels: [("rId5", "notesSlide", "../notesSlides/notesSlide1.xml")], attributes: " show=\"0\"") { $0.put("ppt/notesSlides/notesSlide1.xml", "<p:notes \(F.ns)>" + F.tree(F.shape("type=\"sldImg\"") + F.shape("type=\"body\" idx=\"1\"", "", "<a:p><a:r><a:t>Say</a:t></a:r></a:p><a:p><a:r><a:t>this</a:t></a:r></a:p>")) + "</p:notes>") }
        #expect(o.deck.slides[0].isHidden && o.deck.slides[0].notes == "Say\nthis" && o.losses.isEmpty, "\(o.losses)")
        #expect(try F.read("") { $0.replace("ppt/presentation.xml", "<p:sldId id=\"256\" r:id=\"rId2\"/>", "") }.deck.slides.count == 1)
    }
}
