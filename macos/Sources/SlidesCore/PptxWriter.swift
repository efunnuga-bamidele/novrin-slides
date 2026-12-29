import CoreGraphics
import Foundation

/// Writes PowerPoint files, and reads every one back before anybody gets it.
public final class PptxWriter {
    /// Throws when the file would not read as the same presentation.
    public static func write(_ d: Deck, date: Date = Date()) throws(Trouble) -> Data {
        let deck = d.inOrder()
        do { try FileFormat.check(deck) } catch { throw .refused("The presentation cannot be written as a PowerPoint file. Nothing was changed. \(error.text)") }
        let data = try Zip.write(PptxWriter(deck, date).parts())
        guard data.count <= Limits.bytes else { throw .refused("The file would be larger than 500 MB. Nothing was saved. Use smaller pictures.") }
        let back: Opened
        do { back = try Opened.read(data) } catch { throw .refused("The PowerPoint file could not be read again after writing. Nothing was changed. \(error.text)") }
        if !back.losses.isEmpty { throw .refused("The PowerPoint file would lose something: \(back.losses.map(\.text).joined(separator: "; ")). Nothing was changed.") }
        if let what = difference(normal(deck), normal(back.deck)) { throw .refused("The PowerPoint file would not be the same as your presentation (\(what)). Nothing was changed.") }
        return data
    }

    // MARK: Comparing

    /// The same presentation said in one way: without names nobody sees, and without looks said twice.
    static func normal(_ d: Deck) -> Deck {
        var d = d, count = 0
        d.theme.id = ""
        d.properties = d.properties.filter { properties[$0.key] != nil && !["modified", "lastModifiedBy", "revision"].contains($0.key) && ($0.key != "created" && $0.key != "lastPrinted" || isDate($0.value)) }
        func levels(_ l: [LevelStyle]) -> [LevelStyle] { l.map { var l = $0; if l.list != .bullet { l.bullet = "•"; l.bulletColour = nil }; return l } }
        func text(_ t: RichText, _ base: [LevelStyle]) -> RichText {
            var t = t.joined()
            for n in t.paragraphs.indices {
                var s = t.paragraphs[n].style
                let b = base[s.level], list = s.list ?? b.list, bullet = s.bullet ?? b.bullet
                if s.align == b.align { s.align = nil }
                s.list = list == b.list ? nil : list
                s.bullet = list == .bullet && (bullet != b.bullet || b.list != .bullet) ? bullet : nil
                if s.indent == b.indent { s.indent = nil }
                if s.hang == b.hang { s.hang = nil }
                if s.spacing == b.spacing { s.spacing = nil }
                if s.before == b.before { s.before = nil }
                if s.after == b.after { s.after = nil }
                t.paragraphs[n].style = s
                for r in t.paragraphs[n].runs.indices {
                    var q = t.paragraphs[n].runs[r].style
                    if q.size == b.size { q.size = nil }
                    if q.colour == (q.link == nil ? b.colour : Colour(.link)) { q.colour = nil }
                    if q.font == b.font { q.font = nil }
                    if q.bold == b.bold { q.bold = nil }
                    if q.italic == b.italic { q.italic = nil }
                    if q.underline == (q.link != nil) { q.underline = nil }
                    if q.strike == false { q.strike = nil }
                    t.paragraphs[n].runs[r].style = q
                }
            }
            return t.joined()
        }
        func fill(_ f: Filling?) -> Filling? {
            guard var f, f.stops.count > 1 else { return f }
            f.stops = f.stops.enumerated().sorted { $0.element.at == $1.element.at ? $0.offset < $1.offset : $0.element.at < $1.element.at }.map(\.element)
            return f
        }
        func items(_ all: [Item], _ l: SlideLayout?, _ names: [ID: ID]) -> [Item] {
            var groups: [[ID]: ID] = [:]
            return all.map { i in
                var i = i
                count += 1; i.id = "i\(count)"
                let base = i.place.flatMap { p in l?.places.first { $0.id == p }?.levels }.map(levels) ?? levels(d.theme.free)
                i.place = i.place.flatMap { names[$0] }
                i.groups = i.groups.indices.map { n in let path = Array(i.groups[0...n]); if let g = groups[path] { return g }; count += 1; groups[path] = "g\(count)"; return "g\(count)" }
                if i.takesText { i.text = text(i.text, base) } else { i.text = RichText(); i.box = TextBox() }
                if i.kind == .table || i.kind == .chart || i.kind == .line { i.form = .rectangle; i.outline = nil; i.fill = nil }
                if i.kind == .table || i.kind == .chart { i.stroke = nil; i.flipX = false; i.flipY = false }
                if i.kind == .picture { i.fill = nil }
                i.fill = fill(i.fill)
                if i.stroke?.width == 0 { i.stroke = nil }
                if i.kind != .line { i.stroke?.startTip = .none; i.stroke?.endTip = .none }
                let usual = Forms.usual[i.form] ?? []
                let whole = usual.indices.map { $0 < i.adjust.count ? i.adjust[$0] : usual[$0] }
                i.adjust = whole == usual ? [] : whole
                if var t = i.table {
                    for r in t.cells.indices { let b = PptxReader.levels(t, r, (TableArt.dark(d.theme), TableArt.light(d.theme)), levels(d.theme.free)); for c in t.cells[r].indices { t.cells[r][c].text = text(t.cells[r][c].text, b); t.cells[r][c].fill = fill(t.cells[r][c].fill) } }
                    i.table = t
                }
                i.chart = i.chart.map(full)
                return i
            }
        }
        var names: [[ID: ID]] = []
        let old = d.theme.layouts
        d.theme.behind = items(d.theme.behind, nil, [:]); d.theme.background = fill(d.theme.background)!
        for n in old.indices {
            var l = old[n], counts: [String: Int] = [:], map: [ID: ID] = [:]
            l.id = "l\(n)"; l.background = fill(l.background); l.behind = items(l.behind, nil, [:])
            for k in l.places.indices { let t = l.places[k].kind.rawValue; counts[t, default: 0] += 1; map[l.places[k].id] = "\(t)\(counts[t]!)"; l.places[k].id = "\(t)\(counts[t]!)"; l.places[k].levels = levels(l.places[k].levels) }
            names.append(map); d.theme.layouts[n] = l
        }
        for n in d.slides.indices {
            let k = old.firstIndex { $0.id == d.slides[n].layout } ?? 0
            d.slides[n].items = items(d.slides[n].items, old[k], names[k])
            d.slides[n].id = "s\(n)"; d.slides[n].layout = "l\(k)"; d.slides[n].background = fill(d.slides[n].background)
        }
        d.theme.free = levels(d.theme.free)
        return d
    }
    /// Where two presentations differ, in words; nil when they do not.
    static func difference(_ a: Deck, _ b: Deck) -> String? {
        if a == b { return nil }
        if a.slides.count != b.slides.count { return "the number of slides" }
        for (n, (x, y)) in zip(a.slides, b.slides).enumerated() where x != y {
            if x.items.count != y.items.count { return "slide \(n + 1): the number of things on it" }
            for (i, j) in zip(x.items, y.items) where i != j { return "slide \(n + 1): \(i.name.lowercased())" }
            return "slide \(n + 1)"
        }
        for (x, y) in zip(a.theme.layouts, b.theme.layouts) where x != y { return "layout “\(x.name)”" }
        if a.theme != b.theme { return "the theme" }
        if a.pictures != b.pictures { return "the pictures" }
        return a.properties != b.properties ? "the title or author" : "its size"
    }

    // MARK: Parts

    private let deck: Deck, date: Date
    private var files: [(name: String, data: Data)] = [], types: [(String, String)] = [], media: [ID: String] = [:], chartCount = 0
    private init(_ d: Deck, _ date: Date) { deck = d; self.date = date }

    private static let head = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n"
    private static let spaces = "xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\" xmlns:p=\"http://schemas.openxmlformats.org/presentationml/2006/main\""
    private static let relation = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/"
    private static let office = "application/vnd.openxmlformats-officedocument."

    /// The links of one part.
    private final class Links {
        var all: [(id: String, kind: String, target: String, isOutside: Bool)] = []
        func add(_ kind: String, _ target: String, outside: Bool = false) -> String {
            if let k = all.first(where: { $0.kind == kind && $0.target == target }) { return k.id }
            all.append(("rId\(all.count + 1)", kind, target, outside))
            return "rId\(all.count)"
        }
        var xml: String { PptxWriter.head + "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" + all.map { "<Relationship Id=\"\($0.id)\" Type=\"\($0.kind.contains("://") ? $0.kind : PptxWriter.relation + $0.kind)\" Target=\"\(PptxWriter.e($0.target))\"\($0.isOutside ? " TargetMode=\"External\"" : "")/>" }.joined() + "</Relationships>" }
    }
    fileprivate static func e(_ s: String) -> String { XML.escaped(s) }
    private func put(_ name: String, _ xml: String, _ type: String, _ links: Links? = nil) {
        files.append((name, Data((Self.head + xml).utf8))); types.append((name, type))
        if let links, !links.all.isEmpty { let s = name.split(separator: "/"); files.append(((s.dropLast() + ["_rels", s.last! + ".rels"]).joined(separator: "/"), Data(links.xml.utf8))) }
    }

    private func parts() -> [(name: String, data: Data)] {
        let main = Links(), t = deck.theme, office = Self.office + "presentationml."
        for (id, d) in deck.pictures.sorted(by: { $0.key < $1.key }) { media[id] = "image\(media.count + 1).\(Pictures.ending(d) ?? "png")"; files.append(("ppt/media/" + media[id]!, d)) }

        // The master, with the looks of the layout for title and text
        let ml = Links(), layoutIDs = t.layouts.indices.map { ml.add("slideLayout", "../slideLayouts/slideLayout\($0 + 1).xml") }
        let themeLink = ml.add("theme", "../theme/theme1.xml"), usual = t.layout(.content, .columns, .titleOnly)
        _ = themeLink
        let ids = Counter(), w = deck.width, h = deck.height
        let title = usual.places.first { $0.kind == .title } ?? Place("title", .title, CGRect(x: w * 0.07, y: h * 0.07, width: w * 0.86, height: h * 0.17), box: TextBox(.bottom, fit: .shrink), levels: t.free.map { var l = $0; l.size = min(l.size * 1.8, 400); l.font = "+head"; return l })
        let body = usual.places.first { $0.kind == .text } ?? Place("text", .text, CGRect(x: w * 0.07, y: h * 0.27, width: w * 0.86, height: h * 0.63), box: TextBox(.top, fit: .shrink), levels: t.free)
        var x = "<p:sldMaster \(Self.spaces)><p:cSld>\(background(t.background, ml))\(tree(items(t.behind, ids, ml, nil) + place(title, "type=\"title\"", ids) + place(body, "type=\"body\" idx=\"1\"", ids) + footers(ids)))</p:cSld>"
        let isDark = t.isDark
        x += "<p:clrMap \(isDark ? "bg1=\"dk1\" tx1=\"lt1\" bg2=\"dk2\" tx2=\"lt2\"" : "bg1=\"lt1\" tx1=\"dk1\" bg2=\"lt2\" tx2=\"dk2\"") accent1=\"accent1\" accent2=\"accent2\" accent3=\"accent3\" accent4=\"accent4\" accent5=\"accent5\" accent6=\"accent6\" hlink=\"hlink\" folHlink=\"folHlink\"/><p:sldLayoutIdLst>"
        for (n, id) in layoutIDs.enumerated() { x += "<p:sldLayoutId id=\"\(2_147_483_649 + n)\" r:id=\"\(id)\"/>" }
        x += "</p:sldLayoutIdLst><p:txStyles><p:titleStyle>\(list(title.levels))</p:titleStyle><p:bodyStyle>\(list(body.levels))</p:bodyStyle><p:otherStyle>\(list(t.free))</p:otherStyle></p:txStyles></p:sldMaster>"
        put("ppt/slideMasters/slideMaster1.xml", x, office + "slideMaster+xml", ml)
        put("ppt/theme/theme1.xml", theme(), Self.office + "theme+xml")

        for (n, l) in t.layouts.enumerated() {
            let links = Links(), ids = Counter()
            _ = links.add("slideMaster", "../slideMasters/slideMaster1.xml")
            let type = switch l.kind { case .title: "title"; case .content: "obj"; case .columns: "twoObj"; case .picture: "picTx"; case .section: "secHead"; case .titleOnly: "titleOnly"; case .empty: "blank"; case .other: "" }
            let numbers = indices(l)
            let places = l.places.enumerated().map { k, p in place(p, holder(p, numbers[k], l), ids) }.joined()
            put("ppt/slideLayouts/slideLayout\(n + 1).xml", "<p:sldLayout \(Self.spaces)\(type.isEmpty ? "" : " type=\"\(type)\"") preserve=\"1\"\(l.showsTheme ? "" : " showMasterSp=\"0\"")><p:cSld name=\"\(Self.e(l.name))\">\(l.background.map { background($0, links) } ?? "")\(tree(items(l.behind, ids, links, nil) + places + footers(ids)))</p:cSld><p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sldLayout>", office + "slideLayout+xml", links)
        }

        let masterLink = main.add("slideMaster", "slideMasters/slideMaster1.xml"), hasNotes = deck.slides.contains { !$0.notes.isEmpty }
        var slideLinks: [String] = []
        for (n, s) in deck.slides.enumerated() {
            slideLinks.append(main.add("slide", "slides/slide\(n + 1).xml"))
            slide(s, n + 1)
        }
        var notes = ""
        if hasNotes { notesMaster(); notes = "<p:notesMasterIdLst><p:notesMasterId r:id=\"\(main.add("notesMaster", "notesMasters/notesMaster1.xml"))\"/></p:notesMasterIdLst>" }
        for (kind, name) in [("presProps", "presProps"), ("viewProps", "viewProps"), ("theme", "theme/theme1"), ("tableStyles", "tableStyles")] { _ = main.add(kind, name + ".xml") }
        put("ppt/presentation.xml", "<p:presentation \(Self.spaces) saveSubsetFonts=\"1\"><p:sldMasterIdLst><p:sldMasterId id=\"2147483648\" r:id=\"\(masterLink)\"/></p:sldMasterIdLst>\(notes)<p:sldIdLst>\(slideLinks.enumerated().map { "<p:sldId id=\"\(256 + $0)\" r:id=\"\($1)\"/>" }.joined())</p:sldIdLst><p:sldSz cx=\"\(emu(w))\" cy=\"\(emu(h))\"/><p:notesSz cx=\"6858000\" cy=\"9144000\"/><p:defaultTextStyle>\(list(t.free))</p:defaultTextStyle></p:presentation>", office + "presentation.main+xml", main)
        put("ppt/presProps.xml", "<p:presentationPr \(Self.spaces)/>", office + "presProps+xml")
        put("ppt/viewProps.xml", "<p:viewPr \(Self.spaces)/>", office + "viewProps+xml")
        put("ppt/tableStyles.xml", "<a:tblStyleLst xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" def=\"\(PptxReader.mainTable)\"/>", office + "tableStyles+xml")
        put("docProps/app.xml", "<Properties xmlns=\"http://schemas.openxmlformats.org/officeDocument/2006/extended-properties\"><Application>Novrin Slides</Application><Slides>\(deck.slides.count)</Slides></Properties>", Self.office + "extended-properties+xml")
        put("docProps/core.xml", core(), "application/vnd.openxmlformats-package.core-properties+xml")

        let top = Links()
        _ = top.add("officeDocument", "ppt/presentation.xml"); _ = top.add("http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties", "docProps/core.xml"); _ = top.add("extended-properties", "docProps/app.xml")
        var content = Self.head + "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/>"
        for k in Set(media.values.map { ($0 as NSString).pathExtension }).sorted() { content += "<Default Extension=\"\(k)\" ContentType=\"image/\(k == "emf" || k == "wmf" ? "x-" + k : k)\"/>" }
        if chartCount > 0 { content += "<Default Extension=\"xlsx\" ContentType=\"\(Self.office)spreadsheetml.sheet\"/>" }
        for (name, type) in types { content += "<Override PartName=\"/\(name)\" ContentType=\"\(type)\"/>" }
        return [("[Content_Types].xml", Data((content + "</Types>").utf8)), ("_rels/.rels", Data(top.xml.utf8))] + files
    }

    static let properties: [String: String] = ["title": "dc", "creator": "dc", "subject": "dc", "description": "dc", "identifier": "dc", "language": "dc", "keywords": "cp", "category": "cp", "lastModifiedBy": "cp", "revision": "cp", "contentStatus": "cp", "version": "cp", "lastPrinted": "cp", "created": "dcterms", "modified": "dcterms"]
    private static func isDate(_ s: String) -> Bool { s.range(of: "^\\d{4}-\\d\\d-\\d\\dT\\d\\d:\\d\\d:\\d\\d(\\.\\d+)?(Z|[+-]\\d\\d:\\d\\d)?$", options: .regularExpression) != nil }
    private func core() -> String {
        var out = "<cp:coreProperties xmlns:cp=\"http://schemas.openxmlformats.org/package/2006/metadata/core-properties\" xmlns:dc=\"http://purl.org/dc/elements/1.1/\" xmlns:dcterms=\"http://purl.org/dc/terms/\" xmlns:xsi=\"http://www.w3.org/2001/XMLSchema-instance\">", all = deck.properties
        all["modified"] = ISO8601DateFormatter().string(from: date)
        // Whose name this was is no longer true, and the app does not know the new one
        all["lastModifiedBy"] = nil
        for (k, v) in all.sorted(by: { $0.key < $1.key }) {
            guard let space = Self.properties[k], !v.isEmpty else { continue }
            if space == "dcterms" || k == "lastPrinted" { guard Self.isDate(v) else { continue } }
            out += "<\(space):\(k)\(space == "dcterms" ? " xsi:type=\"dcterms:W3CDTF\"" : "")>\(Self.e(v))</\(space):\(k)>"
        }
        return out + "</cp:coreProperties>"
    }

    private func theme() -> String {
        let t = deck.theme, d = t.isDark
        func c(_ n: String, _ s: Slot) -> String { "<a:\(n)><a:srgbClr val=\"\(t[s].text)\"/></a:\(n)>" }
        let colours = c("dk1", d ? .paper : .ink) + c("lt1", d ? .ink : .paper) + c("dk2", d ? .paper2 : .ink2) + c("lt2", d ? .ink2 : .paper2) + Slot.accents.map { c($0.rawValue, $0) }.joined() + c("hlink", .link) + c("folHlink", .link2)
        let plain = "<a:solidFill><a:schemeClr val=\"phClr\"/></a:solidFill>"
        func font(_ n: String, _ f: String) -> String { "<a:\(n)><a:latin typeface=\"\(Self.e(f))\"/><a:ea typeface=\"\"/><a:cs typeface=\"\"/></a:\(n)>" }
        return "<a:theme xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" name=\"\(Self.e(t.name))\"><a:themeElements><a:clrScheme name=\"\(Self.e(t.name))\">\(colours)</a:clrScheme><a:fontScheme name=\"\(Self.e(t.name))\">\(font("majorFont", t.headFont))\(font("minorFont", t.bodyFont))</a:fontScheme><a:fmtScheme name=\"Novrin\"><a:fillStyleLst>\(plain)\(plain)\(plain)</a:fillStyleLst><a:lnStyleLst>\([6_350, 12_700, 19_050].map { "<a:ln w=\"\($0)\" cap=\"flat\" cmpd=\"sng\" algn=\"ctr\">\(plain)<a:prstDash val=\"solid\"/></a:ln>" }.joined())</a:lnStyleLst><a:effectStyleLst>\(String(repeating: "<a:effectStyle><a:effectLst/></a:effectStyle>", count: 3))</a:effectStyleLst><a:bgFillStyleLst>\(plain)\(plain)\(plain)</a:bgFillStyleLst></a:fmtScheme></a:themeElements><a:objectDefaults/><a:extraClrSchemeLst/></a:theme>"
    }

    // MARK: Slides

    private func slide(_ s: Slide, _ n: Int) {
        let l = deck.layout(s), k = deck.theme.layouts.firstIndex { $0.id == l.id }!, links = Links(), ids = Counter(), office = Self.office + "presentationml."
        _ = links.add("slideLayout", "../slideLayouts/slideLayout\(k + 1).xml")
        let body = tree(items(s.items, ids, links, l))
        if !s.notes.isEmpty {
            _ = links.add("notesSlide", "../notesSlides/notesSlide\(n).xml")
            let nl = Links()
            _ = nl.add("notesMaster", "../notesMasters/notesMaster1.xml"); _ = nl.add("slide", "../slides/slide\(n).xml")
            let text = s.notes.split(separator: "\n", omittingEmptySubsequences: false).map { $0.isEmpty ? "<a:p/>" : "<a:p><a:r><a:rPr/><a:t>\(Self.e(String($0)))</a:t></a:r></a:p>" }.joined()
            put("ppt/notesSlides/notesSlide\(n).xml", "<p:notes \(Self.spaces)><p:cSld>\(tree("<p:sp><p:nvSpPr><p:cNvPr id=\"2\" name=\"Slide\"/><p:cNvSpPr><a:spLocks noGrp=\"1\" noRot=\"1\" noChangeAspect=\"1\"/></p:cNvSpPr><p:nvPr><p:ph type=\"sldImg\"/></p:nvPr></p:nvSpPr><p:spPr/></p:sp><p:sp><p:nvSpPr><p:cNvPr id=\"3\" name=\"Notes\"/><p:cNvSpPr><a:spLocks noGrp=\"1\"/></p:cNvSpPr><p:nvPr><p:ph type=\"body\" idx=\"1\"/></p:nvPr></p:nvSpPr><p:spPr/><p:txBody><a:bodyPr/><a:lstStyle/>\(text)</p:txBody></p:sp>"))</p:cSld><p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:notes>", office + "notesSlide+xml", nl)
        }
        let move = switch s.transition { case .none: ""; case .fade: "<p:transition spd=\"med\"><p:fade/></p:transition>"; case .push: "<p:transition spd=\"med\"><p:push dir=\"l\"/></p:transition>"; case .wipe: "<p:transition spd=\"med\"><p:wipe dir=\"l\"/></p:transition>" }
        put("ppt/slides/slide\(n).xml", "<p:sld \(Self.spaces)\(s.isHidden ? " show=\"0\"" : "")><p:cSld>\(s.background.map { background($0, links) } ?? "")\(body)</p:cSld><p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr>\(move)</p:sld>", office + "slide+xml", links)
    }
    private func notesMaster() {
        let links = Links()
        _ = links.add("theme", "../theme/theme2.xml")
        let k = min(5_486_400 / Double(emu(deck.width)), 3_086_100 / Double(emu(deck.height))), w = Int(Double(emu(deck.width)) * k), h = Int(Double(emu(deck.height)) * k)
        let levels = (1...5).map { "<a:lvl\($0)pPr marL=\"\(($0 - 1) * 457_200)\" algn=\"l\"><a:defRPr sz=\"1200\"><a:solidFill><a:schemeClr val=\"tx1\"/></a:solidFill><a:latin typeface=\"+mn-lt\"/></a:defRPr></a:lvl\($0)pPr>" }.joined()
        put("ppt/notesMasters/notesMaster1.xml", "<p:notesMaster \(Self.spaces)><p:cSld><p:bg><p:bgPr><a:solidFill><a:srgbClr val=\"FFFFFF\"/></a:solidFill><a:effectLst/></p:bgPr></p:bg>\(tree("<p:sp><p:nvSpPr><p:cNvPr id=\"2\" name=\"Slide\"/><p:cNvSpPr><a:spLocks noGrp=\"1\" noRot=\"1\" noChangeAspect=\"1\"/></p:cNvSpPr><p:nvPr><p:ph type=\"sldImg\" idx=\"2\"/></p:nvPr></p:nvSpPr><p:spPr><a:xfrm><a:off x=\"\((6_858_000 - w) / 2)\" y=\"1143000\"/><a:ext cx=\"\(w)\" cy=\"\(h)\"/></a:xfrm><a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom><a:noFill/><a:ln w=\"12700\"><a:solidFill><a:prstClr val=\"black\"/></a:solidFill></a:ln></p:spPr></p:sp><p:sp><p:nvSpPr><p:cNvPr id=\"3\" name=\"Notes\"/><p:cNvSpPr><a:spLocks noGrp=\"1\"/></p:cNvSpPr><p:nvPr><p:ph type=\"body\" sz=\"quarter\" idx=\"1\"/></p:nvPr></p:nvSpPr><p:spPr><a:xfrm><a:off x=\"685800\" y=\"4400550\"/><a:ext cx=\"5486400\" cy=\"3600450\"/></a:xfrm><a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom></p:spPr><p:txBody><a:bodyPr/><a:lstStyle/><a:p><a:r><a:rPr/><a:t>Notes</a:t></a:r></a:p></p:txBody></p:sp>"))</p:cSld><p:clrMap bg1=\"lt1\" tx1=\"dk1\" bg2=\"lt2\" tx2=\"dk2\" accent1=\"accent1\" accent2=\"accent2\" accent3=\"accent3\" accent4=\"accent4\" accent5=\"accent5\" accent6=\"accent6\" hlink=\"hlink\" folHlink=\"folHlink\"/><p:notesStyle>\(levels)</p:notesStyle></p:notesMaster>", Self.office + "presentationml.notesMaster+xml", links)
        put("ppt/theme/theme2.xml", theme(), Self.office + "theme+xml")
    }

    /// The number of each place, by which slides find it.
    private func indices(_ l: SlideLayout) -> [Int] { var n = 12; return l.places.enumerated().map { k, p in if p.kind == .title { return 0 }; if k == l.places.firstIndex(where: { $0.kind != .title }) { return 1 }; n += 1; return n } }
    private func holder(_ p: Place, _ idx: Int, _ l: SlideLayout) -> String {
        switch p.kind {
        case .title: "type=\"\(l.kind == .title ? "ctrTitle" : "title")\"\(l.places.first { $0.kind == .title }?.id == p.id ? "" : " idx=\"\(idx)\"")"
        case .subtitle: "type=\"subTitle\" idx=\"\(idx)\""
        case .picture: "type=\"pic\" idx=\"\(idx)\""
        case .text: l.kind == .section || l.kind == .picture ? "type=\"body\" idx=\"\(idx)\"" : "idx=\"\(idx)\""
        }
    }
    private func place(_ p: Place, _ ph: String, _ ids: Counter) -> String {
        "<p:sp><p:nvSpPr><p:cNvPr id=\"\(ids.next)\" name=\"\(p.kind.rawValue.capitalized)\"/><p:cNvSpPr><a:spLocks noGrp=\"1\"/></p:cNvSpPr><p:nvPr><p:ph \(ph)/></p:nvPr></p:nvSpPr><p:spPr>\(frame(p.frame))<a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom></p:spPr><p:txBody>\(box(p.box))<a:lstStyle>\(list(p.levels))</a:lstStyle><a:p><a:r><a:rPr/><a:t>\(p.prompt)</a:t></a:r></a:p></p:txBody></p:sp>"
    }
    /// So that PowerPoint can add dates, footers and numbers.
    private func footers(_ ids: Counter) -> String {
        let w = deck.width, h = deck.height
        return [("dt", "Date", 0.0667, 0.2, "l", ""), ("ftr", "Footer", 0.33, 0.34, "ctr", ""), ("sldNum", "Number", 0.7333, 0.2, "r", "<a:fld id=\"{B6F15528-21DE-4FAA-801E-634DDDAF4B2B}\" type=\"slidenum\"><a:rPr/><a:t>‹#›</a:t></a:fld>")].enumerated().map { n, f in
            "<p:sp><p:nvSpPr><p:cNvPr id=\"\(ids.next)\" name=\"\(f.1)\"/><p:cNvSpPr><a:spLocks noGrp=\"1\"/></p:cNvSpPr><p:nvPr><p:ph type=\"\(f.0)\" sz=\"\(f.0 == "ftr" ? "quarter" : "half")\" idx=\"\(10 + n)\"/></p:nvPr></p:nvSpPr><p:spPr>\(frame(CGRect(x: (w * f.2).rounded(), y: (h * 0.925).rounded(), width: (w * f.3).rounded(), height: (h * 0.055).rounded())))<a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom></p:spPr><p:txBody><a:bodyPr anchor=\"ctr\"/><a:lstStyle><a:lvl1pPr algn=\"\(f.4)\"><a:defRPr sz=\"1200\"><a:solidFill><a:schemeClr val=\"tx2\"/></a:solidFill></a:defRPr></a:lvl1pPr></a:lstStyle><a:p>\(f.5)</a:p></p:txBody></p:sp>"
        }.joined()
    }

    // MARK: Things

    private final class Counter { var n = 1; var next: Int { n += 1; return n } }
    private func emu(_ v: Double) -> Int { Int((v * 12_700).rounded()) }
    private func tree(_ s: String) -> String { "<p:spTree><p:nvGrpSpPr><p:cNvPr id=\"1\" name=\"\"/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr><a:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"0\" cy=\"0\"/><a:chOff x=\"0\" y=\"0\"/><a:chExt cx=\"0\" cy=\"0\"/></a:xfrm></p:grpSpPr>\(s)</p:spTree>" }
    private func frame(_ r: CGRect, _ i: Item? = nil, _ prefix: String = "a") -> String {
        let extra = i.map { ($0.turn == 0 ? "" : " rot=\"\(Int(($0.turn * 60_000).rounded()))\"") + ($0.flipX ? " flipH=\"1\"" : "") + ($0.flipY ? " flipV=\"1\"" : "") } ?? ""
        return "<\(prefix):xfrm\(extra)><a:off x=\"\(emu(r.minX))\" y=\"\(emu(r.minY))\"/><a:ext cx=\"\(emu(r.width))\" cy=\"\(emu(r.height))\"/></\(prefix):xfrm>"
    }
    private func background(_ f: Filling, _ links: Links) -> String { "<p:bg><p:bgPr>\(fill(f, links))<a:effectLst/></p:bgPr></p:bg>" }

    private func items(_ all: [Item], _ ids: Counter, _ links: Links, _ l: SlideLayout?, depth: Int = 0) -> String {
        var out = "", n = 0
        while n < all.count {
            let i = all[n]
            guard i.groups.count > depth else { out += item(i, ids, links, l); n += 1; continue }
            var m = n
            while m < all.count, all[m].groups.count > depth, all[m].groups[depth] == i.groups[depth] { m += 1 }
            let r = CGRect.around(all[n..<m].map(\.frame)), id = ids.next
            func box(_ a: String, _ b: String) -> String { "<a:\(a) x=\"\(emu(r.minX))\" y=\"\(emu(r.minY))\"/><a:\(b) cx=\"\(emu(r.width))\" cy=\"\(emu(r.height))\"/>" }
            out += "<p:grpSp><p:nvGrpSpPr><p:cNvPr id=\"\(id)\" name=\"Group \(id)\"/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr><a:xfrm>\(box("off", "ext"))\(box("chOff", "chExt"))</a:xfrm></p:grpSpPr>\(items(Array(all[n..<m]), ids, links, l, depth: depth + 1))</p:grpSp>"
            n = m
        }
        return out
    }
    private func item(_ i: Item, _ ids: Counter, _ links: Links, _ l: SlideLayout?) -> String {
        let id = ids.next, name = "<p:cNvPr id=\"\(id)\" name=\"\(Self.e(i.name)) \(id)\"\(i.about.isEmpty ? "" : " descr=\"\(Self.e(i.about))\"")/>"
        let k = l?.places.firstIndex { $0.id == i.place }, p = k.map { l!.places[$0] }, ph = k.map { "<p:nvPr><p:ph \(holder(p!, indices(l!)[$0], l!))/></p:nvPr>" } ?? "<p:nvPr/>"
        switch i.kind {
        case .line:
            return "<p:cxnSp><p:nvCxnSpPr>\(name)<p:cNvCxnSpPr/><p:nvPr/></p:nvCxnSpPr><p:spPr>\(frame(i.frame, i))<a:prstGeom prst=\"line\"><a:avLst/></a:prstGeom>\(line(i.stroke, "a:ln", isLine: true))</p:spPr></p:cxnSp>"
        case .picture:
            let u = i.picture!
            func cut(_ n: String, _ v: Double) -> String { v == 0 ? "" : " \(n)=\"\(Int((v * 100_000).rounded()))\"" }
            return "<p:pic><p:nvPicPr>\(name)<p:cNvPicPr><a:picLocks noChangeAspect=\"1\"/></p:cNvPicPr>\(ph)</p:nvPicPr><p:blipFill><a:blip r:embed=\"\(picture(u.id, links))\"/><a:srcRect\(cut("l", u.left))\(cut("t", u.top))\(cut("r", u.right))\(cut("b", u.bottom))/><a:stretch><a:fillRect/></a:stretch></p:blipFill><p:spPr>\(frame(i.frame, i))\(geometry(i))\(line(i.stroke, "a:ln"))</p:spPr></p:pic>"
        case .table:
            return "<p:graphicFrame><p:nvGraphicFramePr>\(name)<p:cNvGraphicFramePr><a:graphicFrameLocks noGrp=\"1\"/></p:cNvGraphicFramePr><p:nvPr/></p:nvGraphicFramePr>\(frame(i.frame, nil, "p"))<a:graphic><a:graphicData uri=\"http://schemas.openxmlformats.org/drawingml/2006/table\">\(table(i.table!, links))</a:graphicData></a:graphic></p:graphicFrame>"
        case .chart:
            chartCount += 1
            let n = chartCount, cl = Links(), c = Self.full(i.chart!)
            _ = cl.add("package", "../embeddings/Microsoft_Excel_Sheet\(n).xlsx")
            put("ppt/charts/chart\(n).xml", Self.chart(c, size: Painter.chartText(deck)), Self.office + "drawingml.chart+xml", cl)
            files.append(("ppt/embeddings/Microsoft_Excel_Sheet\(n).xlsx", Self.workbook(c)))
            return "<p:graphicFrame><p:nvGraphicFramePr>\(name)<p:cNvGraphicFramePr/><p:nvPr/></p:nvGraphicFramePr>\(frame(i.frame, nil, "p"))<a:graphic><a:graphicData uri=\"http://schemas.openxmlformats.org/drawingml/2006/chart\"><c:chart xmlns:c=\"http://schemas.openxmlformats.org/drawingml/2006/chart\" r:id=\"\(links.add("chart", "../charts/chart\(n).xml"))\"/></a:graphicData></a:graphic></p:graphicFrame>"
        case .text, .shape:
            let levels = p?.levels ?? deck.theme.free
            var scale = ""
            if i.box.fit == .shrink, !i.text.isEmpty {
                // PowerPoint works this out only when somebody writes in the box
                let room = Painter.room(i), k = TextLayout(i.text, levels, deck.theme, width: room.width, height: room.height, wraps: i.box.wraps).scale
                if k < 1 { scale = " fontScale=\"\(Int((k * 100_000).rounded()))\" lnSpcReduction=\"10000\"" }
            }
            let isSame = p?.box == i.box && !(i.flipY && !i.text.isEmpty)
            let body = isSame ? i.box.fit == .shrink ? "<a:bodyPr><a:normAutofit\(scale)/></a:bodyPr>" : "<a:bodyPr/>" : box(i.box, scale, isTurned: i.flipY && !i.text.isEmpty)
            let place = p != nil && i.frame == p!.frame && i.turn == 0 && !i.flipX && !i.flipY ? "" : frame(i.frame, i), form = p != nil && i.form == .rectangle ? "" : geometry(i)
            return "<p:sp><p:nvSpPr>\(name)<p:cNvSpPr\(p == nil && i.kind == .text ? " txBox=\"1\"/>" : p == nil ? "/>" : "><a:spLocks noGrp=\"1\"/></p:cNvSpPr>")\(ph)</p:nvSpPr><p:spPr>\(place)\(form)\(i.fill.map { fill($0, links) } ?? "")\(line(i.stroke, "a:ln"))</p:spPr><p:txBody>\(body)<a:lstStyle/>\(text(i.text, levels, links))</p:txBody></p:sp>"
        }
    }
    private static let presets: [Figure: String] = {
        var out: [Figure: String] = [:]
        for (k, v) in PptxReader.figures where !k.hasPrefix("flowChart") && k != "mathPlus" { out[v] = k }
        return out
    }()
    private func geometry(_ i: Item) -> String {
        if i.form == .free, let o = i.outline, let path = Forms.parse(o) {
            var out = ""
            func pt(_ p: CGPoint) -> String { "<a:pt x=\"\(Int(p.x))\" y=\"\(Int(p.y))\"/>" }
            path.applyWithBlock { e in
                let q = e.pointee.points
                switch e.pointee.type {
                case .moveToPoint: out += "<a:moveTo>\(pt(q[0]))</a:moveTo>"
                case .addLineToPoint: out += "<a:lnTo>\(pt(q[0]))</a:lnTo>"
                case .addCurveToPoint: out += "<a:cubicBezTo>\(pt(q[0]))\(pt(q[1]))\(pt(q[2]))</a:cubicBezTo>"
                case .closeSubpath: out += "<a:close/>"
                default: break
                }
            }
            return "<a:custGeom><a:avLst/><a:gdLst/><a:ahLst/><a:cxnLst/><a:rect l=\"0\" t=\"0\" r=\"r\" b=\"b\"/><a:pathLst><a:path w=\"\(Int(o.width))\" h=\"\(Int(o.height))\">\(out)</a:path></a:pathLst></a:custGeom>"
        }
        var guides = ""
        if !i.adjust.isEmpty, let usual = Forms.usual[i.form] {
            let names = PptxReader.adjustNames[i.form] ?? ["adj"]
            for n in usual.indices { guides += "<a:gd name=\"\(names[n])\" fmla=\"val \(Int(((n < i.adjust.count ? i.adjust[n] : usual[n]) * 100_000).rounded()))\"/>" }
        }
        return "<a:prstGeom prst=\"\(Self.presets[i.form] ?? "rect")\"><a:avLst>\(guides)</a:avLst></a:prstGeom>"
    }

    // MARK: Looks

    private static let slots: [Slot: String] = Dictionary(uniqueKeysWithValues: PptxReader.Palette.names)
    static func colour(_ c: Colour) -> String {
        var inside = ""
        if case .slot = c.base, c.shade > 0 { inside = "<a:lumMod val=\"\((100 - c.shade) * 1_000)\"/><a:lumOff val=\"\(c.shade * 1_000)\"/>" } else if case .slot = c.base, c.shade < 0 { inside = "<a:lumMod val=\"\((100 + c.shade) * 1_000)\"/>" }
        if c.opacity < 100 { inside += "<a:alpha val=\"\(c.opacity * 1_000)\"/>" }
        switch c.base {
        case .slot(let s): return "<a:schemeClr val=\"\(slots[s]!)\">\(inside)</a:schemeClr>"
        case .fixed(let r): return "<a:srgbClr val=\"\(r.shaded(c.shade).text)\">\(inside)</a:srgbClr>"
        }
    }
    static func solid(_ c: Colour) -> String { "<a:solidFill>\(colour(c))</a:solidFill>" }
    private func picture(_ id: ID, _ links: Links) -> String { links.add("image", "../media/" + (media[id] ?? "")) }
    private func fill(_ f: Filling, _ links: Links) -> String {
        if let c = f.plain { return Self.solid(c) }
        if let id = f.picture { return "<a:blipFill dpi=\"0\" rotWithShape=\"1\"><a:blip r:embed=\"\(picture(id, links))\"/><a:srcRect/><a:stretch><a:fillRect/></a:stretch></a:blipFill>" }
        return "<a:gradFill rotWithShape=\"1\"><a:gsLst>\(f.stops.map { "<a:gs pos=\"\(Int(($0.at * 100_000).rounded()))\">\(Self.colour($0.colour))</a:gs>" }.joined())</a:gsLst><a:lin ang=\"\(Int((f.angle * 60_000).rounded()))\" scaled=\"0\"/></a:gradFill>"
    }
    private func line(_ b: Border?, _ name: String, isLine: Bool = false) -> String {
        guard let b, b.width > 0 else { return "" }
        func tip(_ n: String, _ t: Tip) -> String { switch t { case .none: ""; case .arrow: "<a:\(n) type=\"triangle\"/>"; case .open: "<a:\(n) type=\"arrow\"/>"; case .dot: "<a:\(n) type=\"oval\"/>" } }
        let dash = switch b.pattern { case .solid: "solid"; case .dashed: "dash"; case .dotted: "sysDot" }
        return "<\(name) w=\"\(emu(b.width))\"\(b.pattern == .dotted ? " cap=\"rnd\"" : "")>\(Self.solid(b.colour))<a:prstDash val=\"\(dash)\"/>\(isLine ? tip("headEnd", b.startTip) + tip("tailEnd", b.endTip) : "")</\(name)>"
    }

    // MARK: Text

    private func box(_ b: TextBox, _ scale: String = "", isTurned: Bool = false) -> String {
        let anchor = switch b.anchor { case .top: "t"; case .middle: "ctr"; case .bottom: "b" }, fit = switch b.fit { case .none: "<a:noAutofit/>"; case .shrink: "<a:normAutofit\(scale)/>"; case .grow: "<a:spAutoFit/>" }
        return "<a:bodyPr\(isTurned ? " rot=\"10800000\"" : "") wrap=\"\(b.wraps ? "square" : "none")\" lIns=\"\(emu(b.left))\" tIns=\"\(emu(b.top))\" rIns=\"\(emu(b.right))\" bIns=\"\(emu(b.bottom))\" anchor=\"\(anchor)\">\(fit)</a:bodyPr>"
    }
    private static func side(_ a: TextSide) -> String { switch a { case .left: "l"; case .centre: "ctr"; case .right: "r"; case .justified: "just" } }
    private static func font(_ f: String) -> String { f == "+head" ? "+mj-lt" : f == "+body" ? "+mn-lt" : e(f) }
    private func space(_ n: String, _ v: Double) -> String { "<a:\(n)><a:spcPts val=\"\(Int((v * 100).rounded()))\"/></a:\(n)>" }
    private func bullet(_ s: String) -> String { "<a:buFont typeface=\"Arial\"/><a:buChar char=\"\(Self.e(s))\"/>" }

    private func list(_ all: [LevelStyle]) -> String {
        all.enumerated().map { n, l in
            let mark = switch l.list { case .none: "<a:buNone/>"; case .bullet: (l.bulletColour.map { "<a:buClr>\(Self.colour($0))</a:buClr>" } ?? "<a:buClrTx/>") + bullet(l.bullet); case .number: "<a:buClrTx/><a:buFontTx/><a:buAutoNum type=\"arabicPeriod\"/>" }
            return "<a:lvl\(n + 1)pPr marL=\"\(emu(l.indent))\" indent=\"\(emu(-l.hang))\" algn=\"\(Self.side(l.align))\"><a:lnSpc><a:spcPct val=\"\(Int((l.spacing * 100_000).rounded()))\"/></a:lnSpc>\(space("spcBef", l.before))\(space("spcAft", l.after))\(mark)<a:defRPr sz=\"\(Int((l.size * 100).rounded()))\" b=\"\(l.bold ? 1 : 0)\" i=\"\(l.italic ? 1 : 0)\">\(Self.solid(l.colour))<a:latin typeface=\"\(Self.font(l.font))\"/></a:defRPr></a:lvl\(n + 1)pPr>"
        }.joined()
    }
    private func text(_ t: RichText, _ levels: [LevelStyle], _ links: Links) -> String {
        t.paragraphs.map { p in
            let s = p.style, l = levels[s.level]
            var a = "", c = ""
            if let v = s.indent { a += " marL=\"\(emu(v))\"" }
            if s.level > 0 { a += " lvl=\"\(s.level)\"" }
            if let v = s.hang { a += " indent=\"\(emu(-v))\"" }
            if let v = s.align { a += " algn=\"\(Self.side(v))\"" }
            if let v = s.spacing { c += "<a:lnSpc><a:spcPct val=\"\(Int((v * 100_000).rounded()))\"/></a:lnSpc>" }
            if let v = s.before { c += space("spcBef", v) }
            if let v = s.after { c += space("spcAft", v) }
            switch s.list ?? (s.bullet != nil && l.list == .bullet ? .bullet : nil) {
            case ListKind.none?: c += "<a:buNone/>"
            case .bullet?: c += bullet(s.bullet ?? l.bullet)
            case .number?: c += "<a:buFontTx/><a:buAutoNum type=\"arabicPeriod\"/>"
            case nil: break
            }
            var out = "<a:p>" + (a.isEmpty && c.isEmpty ? "" : "<a:pPr\(a)>\(c)</a:pPr>")
            for r in p.runs {
                let look = run(r.style, links)
                if r.field == .number { out += "<a:fld id=\"{B6F15528-21DE-4FAA-801E-634DDDAF4B2B}\" type=\"slidenum\">\(look)<a:t>\(Self.e(r.text))</a:t></a:fld>"; continue }
                for (n, part) in r.text.split(separator: "\u{2028}", omittingEmptySubsequences: false).enumerated() {
                    if n > 0 { out += "<a:br>\(look)</a:br>" }
                    if !part.isEmpty { out += "<a:r>\(look)<a:t>\(Self.e(String(part)))</a:t></a:r>" }
                }
            }
            return out + "</a:p>"
        }.joined()
    }
    private func run(_ s: RunStyle, _ links: Links) -> String {
        var a = "", c = ""
        if let v = s.size { a += " sz=\"\(Int((v * 100).rounded()))\"" }
        if let v = s.bold { a += " b=\"\(v ? 1 : 0)\"" }
        if let v = s.italic { a += " i=\"\(v ? 1 : 0)\"" }
        if let v = s.underline { a += " u=\"\(v ? "sng" : "none")\"" }
        if let v = s.strike { a += " strike=\"\(v ? "sngStrike" : "noStrike")\"" }
        if let v = s.colour { c += Self.solid(v) }
        if let v = s.font { c += "<a:latin typeface=\"\(Self.font(v))\"/>" }
        if let v = s.link { c += "<a:hlinkClick r:id=\"\(links.add("hyperlink", v, outside: true))\"" + (s.colour == nil ? "/>" : "><a:extLst><a:ext uri=\"{A12FA001-AC4F-418D-AE19-62706E023703}\"><ahyp:hlinkClr xmlns:ahyp=\"http://schemas.microsoft.com/office/drawing/2018/hyperlinkcolor\" val=\"tx\"/></a:ext></a:extLst></a:hlinkClick>") }
        return "<a:rPr\(a)>\(c)</a:rPr>"
    }

    private func table(_ t: Table, _ links: Links) -> String {
        let look = switch t.look { case .coloured: PptxReader.mainTable; case .lines: PptxReader.lineTable; case .none: PptxReader.plainTable }
        var out = "<a:tbl><a:tblPr\(t.hasHeader ? " firstRow=\"1\"" : "")\(t.hasBands ? " bandRow=\"1\"" : "")><a:tableStyleId>\(look)</a:tableStyleId></a:tblPr><a:tblGrid>\(t.columns.map { "<a:gridCol w=\"\(emu($0))\"/>" }.joined())</a:tblGrid>"
        for (r, cells) in t.cells.enumerated() {
            out += "<a:tr h=\"\(emu(t.rows[r]))\">"
            for c in cells { out += "<a:tc><a:txBody><a:bodyPr/><a:lstStyle/>\(text(c.text, deck.theme.free, links))</a:txBody><a:tcPr>\(c.fill.map { fill($0, links) } ?? "")</a:tcPr></a:tc>" }
            out += "</a:tr>"
        }
        return out + "</a:tbl>"
    }

    // MARK: Charts

    /// Every row with a value, or nothing, for every label.
    static func full(_ c: Chart) -> Chart {
        var c = c
        let n = max(1, max(c.labels.count, c.series.map(\.values.count).max() ?? 0))
        c.labels += Array(repeating: "", count: n - c.labels.count)
        for k in c.series.indices { c.series[k].values += Array(repeating: nil, count: n - c.series[k].values.count) }
        return c
    }
    private static func number(_ d: Double) -> String { d == d.rounded() && abs(d) < 1e15 ? String(Int(d)) : "\(d)" }
    private static func column(_ n: Int) -> String { n < 26 ? String(UnicodeScalar(UInt8(65 + n))) : column(n / 26 - 1) + column(n % 26) }

    static func chart(_ c: Chart, size: Double) -> String {
        let count = c.labels.count, sz = Int(size * 100)
        func words(_ slot: Slot, _ size: Int, bold: Bool = false) -> String { "<a:defRPr sz=\"\(size)\" b=\"\(bold ? 1 : 0)\">\(solid(Colour(slot)))</a:defRPr>" }
        func looks(_ slot: Slot) -> String { "<c:txPr><a:bodyPr/><a:lstStyle/><a:p><a:pPr>\(words(slot, sz))</a:pPr><a:endParaRPr lang=\"en-US\"/></a:p></c:txPr>" }
        func strings(_ f: String, _ v: [String]) -> String { "<c:strRef><c:f>\(f)</c:f><c:strCache><c:ptCount val=\"\(v.count)\"/>\(v.enumerated().map { "<c:pt idx=\"\($0)\"><c:v>\(e($1))</c:v></c:pt>" }.joined())</c:strCache></c:strRef>" }
        var out = "<c:chartSpace xmlns:c=\"http://schemas.openxmlformats.org/drawingml/2006/chart\" xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><c:roundedCorners val=\"0\"/><c:chart>"
        if !c.title.isEmpty { out += "<c:title><c:tx><c:rich><a:bodyPr/><a:lstStyle/><a:p><a:pPr>\(words(.ink, Int(size * 120), bold: true))</a:pPr><a:r><a:rPr lang=\"en-US\"/><a:t>\(e(c.title))</a:t></a:r></a:p></c:rich></c:tx><c:overlay val=\"0\"/></c:title>" }
        out += "<c:autoTitleDeleted val=\"\(c.title.isEmpty ? 1 : 0)\"/><c:plotArea><c:layout/>"
        let body = c.series.enumerated().map { n, s in
            let col = column(n + 1), look = colour(ChartArt.colour(n))
            var x = "<c:ser><c:idx val=\"\(n)\"/><c:order val=\"\(n)\"/><c:tx>\(strings("Sheet1!$\(col)$1", [s.name]))</c:tx>"
            switch c.kind {
            case .bars: x += "<c:spPr><a:solidFill>\(look)</a:solidFill></c:spPr><c:invertIfNegative val=\"0\"/>"
            case .line: x += "<c:spPr><a:ln w=\"34925\" cap=\"rnd\"><a:solidFill>\(look)</a:solidFill><a:round/></a:ln></c:spPr><c:marker><c:symbol val=\"circle\"/><c:size val=\"7\"/><c:spPr><a:solidFill>\(look)</a:solidFill></c:spPr></c:marker>"
            case .pie: for k in 0..<count { x += "<c:dPt><c:idx val=\"\(k)\"/><c:bubble3D val=\"0\"/><c:spPr><a:solidFill>\(colour(ChartArt.colour(k)))</a:solidFill><a:ln w=\"19050\">\(solid(Colour(.paper)))</a:ln></c:spPr></c:dPt>" }
            }
            x += "<c:cat>\(strings("Sheet1!$A$2:$A$\(count + 1)", c.labels))</c:cat><c:val><c:numRef><c:f>Sheet1!$\(col)$2:$\(col)$\(count + 1)</c:f><c:numCache><c:formatCode>General</c:formatCode><c:ptCount val=\"\(count)\"/>"
            for (k, v) in s.values.enumerated() { if let v { x += "<c:pt idx=\"\(k)\"><c:v>\(number(v))</c:v></c:pt>" } }
            return x + "</c:numCache></c:numRef></c:val>\(c.kind == .line ? "<c:smooth val=\"0\"/>" : "")</c:ser>"
        }.joined()
        func labels(_ percent: Bool) -> String { "<c:dLbls>\(percent ? "<c:spPr><a:noFill/><a:ln><a:noFill/></a:ln></c:spPr><c:txPr><a:bodyPr/><a:lstStyle/><a:p><a:pPr>\(words(.paper, sz, bold: true))</a:pPr><a:endParaRPr lang=\"en-US\"/></a:p></c:txPr>" : "")<c:showLegendKey val=\"0\"/><c:showVal val=\"0\"/><c:showCatName val=\"0\"/><c:showSerName val=\"0\"/><c:showPercent val=\"\(percent ? 1 : 0)\"/><c:showBubbleSize val=\"0\"/></c:dLbls>" }
        switch c.kind {
        case .bars: out += "<c:barChart><c:barDir val=\"col\"/><c:grouping val=\"clustered\"/><c:varyColors val=\"0\"/>\(body)\(labels(false))<c:gapWidth val=\"43\"/><c:axId val=\"1001\"/><c:axId val=\"1002\"/></c:barChart>"
        case .line: out += "<c:lineChart><c:grouping val=\"standard\"/><c:varyColors val=\"0\"/>\(body)\(labels(false))<c:marker val=\"1\"/><c:axId val=\"1001\"/><c:axId val=\"1002\"/></c:lineChart>"
        case .pie: out += "<c:pieChart><c:varyColors val=\"1\"/>\(body)\(labels(true))<c:firstSliceAng val=\"0\"/></c:pieChart>"
        }
        if c.kind != .pie {
            let rule = "<a:ln w=\"9525\">\(solid(Colour(.ink, opacity: 20)))</a:ln>"
            out += "<c:catAx><c:axId val=\"1001\"/><c:scaling><c:orientation val=\"minMax\"/></c:scaling><c:delete val=\"0\"/><c:axPos val=\"b\"/><c:numFmt formatCode=\"General\" sourceLinked=\"0\"/><c:majorTickMark val=\"none\"/><c:minorTickMark val=\"none\"/><c:tickLblPos val=\"low\"/><c:spPr>\(rule)</c:spPr>\(looks(.ink2))<c:crossAx val=\"1002\"/><c:crosses val=\"autoZero\"/><c:auto val=\"1\"/><c:lblAlgn val=\"ctr\"/><c:lblOffset val=\"100\"/><c:noMultiLvlLbl val=\"0\"/></c:catAx>"
            out += "<c:valAx><c:axId val=\"1002\"/><c:scaling><c:orientation val=\"minMax\"/></c:scaling><c:delete val=\"0\"/><c:axPos val=\"l\"/><c:majorGridlines><c:spPr>\(rule)</c:spPr></c:majorGridlines><c:numFmt formatCode=\"General\" sourceLinked=\"0\"/><c:majorTickMark val=\"none\"/><c:minorTickMark val=\"none\"/><c:tickLblPos val=\"nextTo\"/><c:spPr><a:ln><a:noFill/></a:ln></c:spPr>\(looks(.ink2))<c:crossAx val=\"1001\"/><c:crosses val=\"autoZero\"/><c:crossBetween val=\"between\"/></c:valAx>"
        }
        out += "</c:plotArea>"
        if c.kind == .pie || c.series.count > 1 { out += "<c:legend><c:legendPos val=\"\(c.kind == .pie ? "r" : "t")\"/><c:overlay val=\"0\"/>\(looks(.ink2))</c:legend>" }
        return out + "<c:plotVisOnly val=\"1\"/><c:dispBlanksAs val=\"gap\"/></c:chart>\(looks(.ink))<c:externalData r:id=\"rId1\"><c:autoUpdate val=\"0\"/></c:externalData></c:chartSpace>"
    }

    /// The numbers as a small Excel file, so that PowerPoint can change them.
    private static func workbook(_ c: Chart) -> Data {
        let main = "xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"", kind = office + "spreadsheetml."
        func text(_ at: String, _ s: String) -> String { s.isEmpty ? "" : "<c r=\"\(at)\" t=\"inlineStr\"><is><t xml:space=\"preserve\">\(e(s))</t></is></c>" }
        var rows = "<row r=\"1\">" + c.series.enumerated().map { text("\(column($0 + 1))1", $1.name) }.joined() + "</row>"
        for (r, l) in c.labels.enumerated() { rows += "<row r=\"\(r + 2)\">" + text("A\(r + 2)", l) + c.series.enumerated().map { n, s in s.values[r].map { "<c r=\"\(column(n + 1))\(r + 2)\"><v>\(number($0))</v></c>" } ?? "" }.joined() + "</row>" }
        let book = Links(), top = Links()
        _ = book.add("worksheet", "worksheets/sheet1.xml"); _ = top.add("officeDocument", "xl/workbook.xml")
        let parts: [(String, String)] = [
            ("[Content_Types].xml", head + "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"\(kind)sheet.main+xml\"/><Override PartName=\"/xl/worksheets/sheet1.xml\" ContentType=\"\(kind)worksheet+xml\"/></Types>"),
            ("_rels/.rels", top.xml), ("xl/_rels/workbook.xml.rels", book.xml),
            ("xl/workbook.xml", head + "<workbook \(main) xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><sheets><sheet name=\"Sheet1\" sheetId=\"1\" r:id=\"rId1\"/></sheets></workbook>"),
            ("xl/worksheets/sheet1.xml", head + "<worksheet \(main)><sheetData>\(rows)</sheetData></worksheet>"),
        ]
        return (try? Zip.write(parts.map { ($0.0, Data($0.1.utf8)) })) ?? Data()
    }
}
