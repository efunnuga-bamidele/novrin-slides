import CoreGraphics
import Foundation

/// Reads PowerPoint files. What it does not know it names.
final class PptxReader {
    static let mainTable = "{5C22544A-7EE6-4342-B048-85BDC9FD1C3A}", lineTable = "{5940675A-B579-460E-94D1-54222C63F5DA}", plainTable = "{2D5ABB26-0587-4C30-8999-92F81FD0307C}"

    static func read(_ z: Zip) throws(Trouble) -> Opened { try PptxReader(z).read() }

    private var zip: Zip
    private var used = Set<String>()
    private var losses: [String: Set<Int>] = [:], order: [String] = []
    private var hints: [String] = []
    private var pictures: [ID: Data] = [:]
    /// The parts of pictures read already.
    private var known: [String: ID?] = [:]
    private init(_ z: Zip) { zip = z }

    private static let notWhole = Trouble.damaged("The PowerPoint file is damaged or not complete. It was not changed.")

    // MARK: Parts

    struct Rel { let kind, target: String; let isOutside: Bool }
    /// Where something is read: which part, with which colours, on which slide.
    struct At { var part: String; var rels: [String: Rel]; var palette: Palette; var slide: Int?; var phColour: Colour? }

    private func part(_ name: String) throws(Trouble) -> Data? {
        used.insert(name.lowercased())
        guard let d = try zip.read(name) else { return nil }
        return d
    }
    private func xml(_ name: String) throws(Trouble) -> Element? {
        guard let d = try part(name) else { return nil }
        guard d.count <= Limits.part else { throw .damaged("The file has more in it than Novrin Slides opens.") }
        return try XML.read(d)
    }
    static func resolve(_ target: String, from part: String) -> String {
        if target.hasPrefix("/") { return String(target.dropFirst()) }
        var folders = part.split(separator: "/").dropLast().map(String.init)
        for p in target.split(separator: "/") { if p == ".." { if !folders.isEmpty { folders.removeLast() } } else if p != "." { folders.append(String(p)) } }
        return folders.joined(separator: "/")
    }
    private func rels(_ name: String) throws(Trouble) -> [String: Rel] {
        let s = name.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard let e = try xml((s.dropLast() + ["_rels", (s.last ?? "") + ".rels"]).joined(separator: "/")) else { return [:] }
        var out: [String: Rel] = [:]
        for r in e.all("Relationship") {
            guard let id = r["Id"], let t = r["Target"], let k = r["Type"] else { continue }
            let isOutside = r["TargetMode"] == "External"
            out[id] = Rel(kind: k.split(separator: "/").last.map(String.init) ?? "", target: isOutside ? t : Self.resolve(t.removingPercentEncoding ?? t, from: name), isOutside: isOutside)
        }
        return out
    }
    private func lose(_ what: String, _ slide: Int?) {
        if losses[what] == nil { losses[what] = []; order.append(what) }
        if let slide { losses[what]!.insert(slide) }
    }
    private func lose(_ what: String, _ p: At) { lose(p.slide == nil ? what + " in the design" : what, p.slide) }

    // MARK: The whole

    private func read() throws(Trouble) -> Opened {
        let top = try rels("")
        guard let main = top.values.first(where: { $0.kind == "officeDocument" && !$0.isOutside })?.target, let root = try xml(main), root.name == "presentation" else { throw .damaged("This is not a PowerPoint file.") }
        let links = try rels(main)
        guard let size = root.first("sldSz"), let cx = size.number("cx"), let cy = size.number("cy"), cx > 0, cy > 0 else { throw Self.notWhole }
        var deck = Deck(width: Self.pt(cx), height: Self.pt(cy))
        guard Limits.slide ~= deck.width, Limits.slide ~= deck.height else { throw .damaged("The slides have a size that Novrin Slides does not open.") }
        size.skipAll()
        self.size = deck.size
        textSize = Painter.chartText(deck)
        for (n, r) in top where r.kind == "core-properties" && !n.isEmpty { if let e = try xml(r.target) { for c in e.children where !c.allText2.isEmpty && !c.name.hasPrefix(":") { deck.properties[c.name] = XML.decoded(c.allText2) } } }
        for k in ["extended-properties", "thumbnail"] { for r in top.values where r.kind == k { used.insert(r.target.lowercased()) } }
        for r in top.values where r.kind == "custom-properties" { used.insert(r.target.lowercased()); lose("Own document properties", nil) }

        // Masters with their layouts
        let defaults = root.first("defaultTextStyle")
        var layouts: [SlideLayout] = [], numbers: [String: Int] = [:], sources: [String: LayoutSource] = [:]
        let masters = root.first("sldMasterIdLst")?.all("sldMasterId").compactMap { $0.link().flatMap { links[$0]?.target } } ?? []
        guard !masters.isEmpty else { throw Self.notWhole }
        for (n, name) in masters.enumerated() {
            guard let m = try xml(name) else { throw Self.notWhole }
            let mr = try rels(name)
            guard let themePart = mr.values.first(where: { $0.kind == "theme" })?.target, let t = try xml(themePart) else { throw Self.notWhole }
            var palette = Palette(t, m.first("clrMap"), isMain: n == 0)
            if t.first("objectDefaults")?.children.contains(where: { $0.name != "extLst" }) == true { lose("How new shapes begin in this design", nil) }
            if t.first("extraClrSchemeLst")?.children.isEmpty == false { lose("More colour sets of the design", nil) }
            for f in ["majorFont", "minorFont"] { if let k = t.first("themeElements")?.first("fontScheme")?.first(f), ["ea", "cs"].contains(where: { !(k.first($0)?["typeface"] ?? "").isEmpty }) { lose(Self.scripts, nil) } }
            palette.themeRels = try rels(themePart); palette.themePart = themePart
            let at = At(part: name, rels: mr, palette: palette, slide: nil)
            let source = try master(m, at, defaults)
            if n == 0 {
                deck.theme = Theme(id: "file", name: t["name"].map(XML.decoded) ?? "Theme", colours: Slot.allCases.map { palette.rgb($0) }, headFont: palette.head, bodyFont: palette.body, background: source.background ?? Filling(Colour(.paper)), behind: source.behind, free: source.free, layouts: [])
            } else { lose("The second design of the file (its colours and fonts no longer change with the theme)", nil) }
            let names = m.first("sldLayoutIdLst")?.all("sldLayoutId").compactMap { $0.link().flatMap { mr[$0]?.target } } ?? []
            for l in names where numbers[l] == nil {
                guard let e = try xml(l) else { throw Self.notWhole }
                guard layouts.count < Limits.layouts else { throw .damaged("The file has more than \(Limits.layouts) layouts. That is more than Novrin Slides opens.") }
                var place = at
                place.part = l; place.rels = try rels(l); place.palette = palette.with(e.first("clrMapOvr"))
                let (made, src) = try layout(e, place, source, id: "layout\(layouts.count + 1)", isMain: n == 0)
                numbers[l] = layouts.count
                sources[l] = src
                layouts.append(made)
                rest(e, place)
            }
            rest(m, at)
        }
        guard !layouts.isEmpty else { throw Self.notWhole }
        deck.theme.layouts = layouts

        // Slides
        let ids = root.first("sldIdLst")?.all("sldId") ?? []
        guard ids.count <= Limits.slides else { throw .damaged("The file has more than 1,000 slides. That is more than Novrin Slides opens.") }
        for (n, s) in ids.enumerated() {
            _ = s["id"]
            guard let name = s.link().flatMap({ links[$0]?.target }), let e = try xml(name), e.name == "sld" else { throw Self.notWhole }
            let r = try rels(name)
            guard let l = r.values.first(where: { $0.kind == "slideLayout" })?.target, let k = numbers[l], let src = sources[l] else { throw Self.notWhole }
            deck.slides.append(try slide(e, At(part: name, rels: r, palette: src.palette.with(e.first("clrMapOvr")), slide: n + 1), layouts[k], src, deck.theme.free, id: "slide\(n + 1)"))
        }
        if deck.slides.isEmpty { deck.slides = [Deck.newSlide(deck.theme.layout(.title))] }
        deck.pictures = pictures

        // What else the presentation says
        for a in ["saveSubsetFonts", "autoCompressPictures", "bookmarkIdSeed", "strictFirstAndLastChars", "serverZoom", "removePersonalInfoOnSave", "showSpecialPlsOnTitleSld", "compatMode", "conformance", "embedTrueTypeFonts"] { _ = root[a] }
        if let f = root["firstSlideNum"], f != "1" { lose("Slide numbers that begin with \(f)", nil) }
        if root.isOn("rtl") { lose("Writing from right to left", nil) }
        root.skip("notesSz", "notesMasterIdLst", "handoutMasterIdLst", "defaultTextStyle", "kinsoku", "photoAlbum")
        if root.first("custShowLst") != nil { root.skip("custShowLst"); lose("Custom shows", nil) }
        if root.first("embeddedFontLst") != nil { root.skip("embeddedFontLst"); lose("Fonts inside the file", nil) }
        if root.first("modifyVerifier") != nil { root.skip("modifyVerifier"); lose("The password against changes", nil) }
        rest(root, At(part: main, rels: links, palette: sources.values.first!.palette, slide: nil), suffix: false)
        for r in links.values {
            switch r.kind {
            case "presProps":
                if let e = try xml(r.target), let s = e.first("showPr"), s.isOn("loop") || s.first("kiosk") != nil || s.first("browse") != nil || s.first("sldRg") != nil || s.first("custShow") != nil { lose("Settings of the slide show, such as repeating", nil) }
            case "viewProps", "tableStyles", "commentAuthors", "authors", "revisionInfo", "changesInfo": used.insert(r.target.lowercased())
            default: break
            }
        }
        let hasMacros = leftOver()
        guard deck.slides.allSatisfy({ $0.items.count <= Limits.items }) else { throw .damaged("A slide has more than 2,000 things on it. That is more than Novrin Slides opens.") }
        let whole = deck.inOrder()
        do { try FileFormat.check(whole) } catch { throw .damaged("Novrin Slides cannot open this file. It was not changed. \(error.text)") }
        return Opened(deck: whole, kind: hasMacros ? .powerPointWithMacros : .powerPoint, losses: order.map { Loss($0, losses[$0]!.sorted()) }, hints: hints)
    }

    /// Names the parts nobody asked for. True when there are macros.
    private func leftOver() -> Bool {
        var hasMacros = false
        for n in zip.names {
            let l = n.lowercased()
            if used.contains(l) || l.hasSuffix(".rels") || l == "[content_types].xml" { continue }
            func has(_ s: String) -> Bool { l.contains(s) }
            if has("vbaproject") || has("vbadata") { hasMacros = true; lose("Macros (never run by Novrin Slides)", nil) }
            else if has("_xmlsignatures") { lose("The digital signature", nil) }
            else if has("customxml") { lose("Data of other programs", nil) }
            else if has("/tags/") { lose("Notes of add-ins", nil) }
            else if has("activex") || has("ctrlprops") { lose("Buttons and other controls", nil) }
            else if has("customui") || has("userCustomization".lowercased()) || has("webextension") || has("taskpane") { lose("Add-ins", nil) }
            else if has("comment") { lose("Comments", nil) }
            else if has("labelinfo") { lose("The sensitivity label", nil) }
            else if has("/fonts/") { lose("Fonts inside the file", nil) }
            else if has("handoutmaster") || has("notesmaster") || has("printersettings") || has("thumbnail") || has("docprops/") || has("/theme/") || has("/charts/style") || has("/charts/colors") || has("/embeddings/") || has("/media/") || has("/ink/") || has("/diagrams/") || has("changesinfo") || has("revisioninfo") || has("/persons/") { continue }
            else { lose("Other contents (\((n as NSString).lastPathComponent))", nil) }
        }
        return hasMacros
    }

    static func pt(_ emu: Double) -> Double { (emu / 12_700).rounded(to: 100) }

    // MARK: Names for what is left

    private static let scripts = "Fonts only for other scripts, such as Chinese or Arabic"

    private static let harmless: Set<String> = [":creationId", ":useLocalDpi", ":hiddenFill", ":hiddenLine", ":hiddenEffects", ":hiddenScene3d", ":hiddenSp3d", ":sldGuideLst", ":guide", ":notesGuideLst", ":rowId", ":colId", ":hlinkClr", ":decorative", ":compatExt", ":uniqueId", ":designElem", ":modId", ":sldMasterId", ":designTagLst", ":designTag", ":dataModelExt", ":nonVisualDrawingProps", ":placeholderInfo"]
    private static let words: [String: String] = {
        var w: [String: String] = [:]
        for (t, names) in [("Shadows and other effects", ["effectLst", "effectDag", "outerShdw", "innerShdw", "glow", "reflection", "softEdge", "blur"]), ("3D looks", ["scene3d", "sp3d"]), ("Outlined letters", ["ln in rPr"]), ("Marked text", ["highlight"]), ("Word art", ["prstTxWarp"]),
                           ("Own tab stops", ["tabLst"]), ("Pictures as bullets", ["buBlip"]), ("Handwriting", ["contentPart"]), ("Notes of add-ins", ["custDataLst", "custData"]), ("Buttons and other controls", ["controls"]), ("Colour gradients along a path", ["path", "tileRect"]), ("Patterns", ["pattFill"]),
                           ("The header and footer settings", ["hf"]), ("Lines round table cells", ["lnL", "lnR", "lnT", "lnB", "lnTlToBr", "lnBlToTr"]), ("Actions when the mouse is over something", ["hlinkMouseOver", "hlinkHover"]), ("Videos and sounds", ["videoFile", "audioFile", "quickTimeFile", "wavAudioFile", "audioCd", "sndAc", "snd"])] { for n in names { w[n] = t } }
        return w
    }()
    /// Puts everything in a part that nobody asked for into words.
    private func rest(_ root: Element, _ p: At, suffix: Bool = true) {
        func say(_ t: String) { if suffix { lose(t, p) } else { lose(t, p.slide) } }
        root.rest { e, a in
            if let a {
                switch (e.name, a) {
                case (_, "rtl"), (_, "rtlCol"): if e.attributes[a] == "1" { say("Writing from right to left") }
                case (_, "spc"): if e.attributes[a] != "0" { say("Wider or narrower letters") }
                case (_, "cap"): if e.attributes[a] != "none" { say("Text in capital letters only") }
                case (_, "baseline"): if e.attributes[a] != "0" { say("Raised and lowered letters") }
                default: say("Details of “\(e.name)”")
                }
                return
            }
            if e.name == "extLst" || e.name == "ext" {
                var isOdd = false
                e.walk { x in
                    guard x.name.hasPrefix(":") else { return }
                    if x.name == ":sectionLst" { say("Sections") } else if [":section", ":sldIdLst", ":sldId"].contains(x.name) { return }
                    else if x.name == ":svgBlip" { say("The sharp version of SVG pictures (the ordinary one stays)") } else if x.name == ":media" { say("Videos and sounds") }
                    else if !Self.harmless.contains(x.name), !isOdd, !e.children.isEmpty, x.name != ":trim" { isOdd = true }
                }
                if isOdd { say("Additions of newer PowerPoint versions") }
                return
            }
            if ["effectLst", "effectDag", "scene3d", "sp3d"].contains(e.name), e.children.isEmpty { return }
            say(Self.words[e.name] ?? "Something unknown to Novrin Slides (“\(e.name.hasPrefix(":") ? String(e.name.dropFirst()) : e.name)”)")
        }
    }

    // MARK: Colours

    struct Palette {
        /// `bg1` → `lt1`.
        var map: [String: String]
        let scheme: [String: RGB]
        /// The slot that stands for `lt1` and so on.
        let slots: [String: Slot]
        let isMain: Bool
        let head, body: String
        let fills, lines, effects, backs: [Element]
        var themeRels: [String: Rel] = [:], themePart = ""

        static let names: [(Slot, String)] = [(.paper, "bg1"), (.ink, "tx1"), (.paper2, "bg2"), (.ink2, "tx2"), (.accent1, "accent1"), (.accent2, "accent2"), (.accent3, "accent3"), (.accent4, "accent4"), (.accent5, "accent5"), (.accent6, "accent6"), (.link, "hlink"), (.link2, "folHlink")]

        init(_ theme: Element, _ map: Element?, isMain: Bool) {
            let usual = ["bg1": "lt1", "tx1": "dk1", "bg2": "lt2", "tx2": "dk2", "accent1": "accent1", "accent2": "accent2", "accent3": "accent3", "accent4": "accent4", "accent5": "accent5", "accent6": "accent6", "hlink": "hlink", "folHlink": "folHlink"]
            var m = usual
            for (k, v) in map?.attributes ?? [:] where usual[k] != nil { m[k] = v }
            map?.skipAll()
            let parts = theme.first("themeElements"), colours = parts?.first("clrScheme")
            var s: [String: RGB] = [:]
            for c in colours?.children ?? [] { if let x = c.children.first { s[c.name] = (x["val"].flatMap { RGB($0) } ?? x["lastClr"].flatMap { RGB($0) }) ?? (x["val"] == "window" ? RGB(0xFFFFFF) : RGB(0)) } }
            for (k, v) in ["dk1": 0, "lt1": 0xFFFFFF, "dk2": 0x44546A, "lt2": 0xE7E6E6, "accent1": 0x4472C4, "accent2": 0xED7D31, "accent3": 0xA5A5A5, "accent4": 0xFFC000, "accent5": 0x5B9BD5, "accent6": 0x70AD47, "hlink": 0x0563C1, "folHlink": 0x954F72] as [String: UInt32] where s[k] == nil { s[k] = RGB(v) }
            scheme = s
            var out: [String: Slot] = [:]
            for (slot, name) in Self.names { if let v = m[name], out[v] == nil { out[v] = slot } }
            slots = out; self.map = m; self.isMain = isMain
            let fonts = parts?.first("fontScheme")
            func face(_ n: String) -> String { fonts?.first(n)?.first("latin")?["typeface"].flatMap { $0.isEmpty ? nil : $0 } ?? "Calibri" }
            head = face("majorFont"); body = face("minorFont")
            let f = parts?.first("fmtScheme")
            fills = f?.first("fillStyleLst")?.children ?? []; lines = f?.first("lnStyleLst")?.children ?? []; effects = f?.first("effectStyleLst")?.children ?? []; backs = f?.first("bgFillStyleLst")?.children ?? []
        }
        func with(_ over: Element?) -> Palette {
            over?.skip("masterClrMapping")
            guard let o = over?.first("overrideClrMapping") else { return self }
            var p = self
            for (k, v) in o.attributes where map[k] != nil { p.map[k] = v }
            o.skipAll()
            return p
        }
        func rgb(_ s: Slot) -> RGB { let n = Self.names.first { $0.0 == s }!.1; return scheme[map[n] ?? ""] ?? RGB(0) }
        /// A name out of the file.
        func colour(_ name: String) -> Colour? {
            let k = map[name] ?? name
            guard let c = scheme[k] else { return nil }
            return isMain ? slots[k].map { Colour($0) } ?? Colour(c) : Colour(c)
        }
        func rgb(_ c: Colour) -> RGB { let base = switch c.base { case .slot(let s): rgb(main: s); case .fixed(let r): r }; return base.shaded(c.shade) }
        /// By what the slot stands for in the master, not in a layout with other ones.
        private func rgb(main s: Slot) -> RGB { slots.first { $0.value == s }.flatMap { scheme[$0.key] } ?? rgb(s) }
        func font(_ t: String) -> String {
            switch t {
            case "+mj-lt", "+mj-ea", "+mj-cs": isMain ? "+head" : head
            case "+mn-lt", "+mn-ea", "+mn-cs": isMain ? "+body" : body
            default: t
            }
        }
    }

    private static let presets: [String: UInt32] = ["black": 0, "white": 0xFFFFFF, "red": 0xFF0000, "green": 0x008000, "blue": 0x0000FF, "yellow": 0xFFFF00, "gray": 0x808080, "grey": 0x808080, "orange": 0xFFA500, "purple": 0x800080, "cyan": 0x00FFFF, "magenta": 0xFF00FF, "lime": 0x00FF00, "navy": 0x000080, "teal": 0x008080, "maroon": 0x800000, "olive": 0x808000, "silver": 0xC0C0C0, "ltGray": 0xD3D3D3, "dkGray": 0xA9A9A9, "pink": 0xFFC0CB, "brown": 0xA52A2A]

    /// The colour inside an element such as `solidFill`.
    private func colour(in e: Element, _ p: At) -> Colour? {
        for c in e.children {
            c.isAsked()
            let base: Colour?
            switch c.name {
            case "srgbClr": base = c["val"].flatMap { RGB($0) }.map { Colour($0) }
            case "schemeClr": let v = c["val"] ?? ""; base = v == "phClr" ? p.phColour ?? Colour(.ink) : p.palette.colour(v)
            case "sysClr": base = (c["lastClr"].flatMap { RGB($0) } ?? (c["val"] == "window" ? RGB(0xFFFFFF) : RGB(0))).colour; _ = c["val"]
            case "prstClr": base = Self.presets[c["val"] ?? ""].map { Colour(RGB($0)) } ?? Colour(RGB(0x808080))
            case "scrgbClr":
                func g(_ n: String) -> Double { let v = (c.number(n) ?? 0) / 100_000; return v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1 / 2.4) - 0.055 }
                base = Colour(RGB(red: g("r"), green: g("g"), blue: g("b")))
            case "hslClr": base = Colour(RGB(h: (c.number("hue") ?? 0) / 21_600_000, s: (c.number("sat") ?? 0) / 100_000, l: (c.number("lum") ?? 0) / 100_000))
            default: continue
            }
            guard var out = base else { return nil }
            var mods: [(String, Double)] = []
            for m in c.children { m.isAsked(); mods.append((m.name, (m.number("val") ?? 0) / 100_000)) }
            if let a = mods.last(where: { $0.0 == "alpha" }) { out.opacity = min(100, max(0, Int(min(max(a.1 * 100, 0), 100).rounded()))) }
            mods.removeAll { $0.0 == "alpha" }
            guard !mods.isEmpty else { return out }
            // Lighter and darker, as PowerPoint's colour menu writes it
            if out.shade == 0, case .slot = out.base {
                let mod = mods.first { $0.0 == "lumMod" }?.1, off = mods.first { $0.0 == "lumOff" }?.1
                if mods.count == 1, let mod, 0..<1 ~= mod, abs(mod * 100 - (mod * 100).rounded()) < 0.001 { out.shade = -Int(((1 - mod) * 100).rounded()); return out }
                if mods.count == 2, let mod, let off, off > 0, off <= 1, abs(mod + off - 1) < 0.0001, abs(off * 100 - (off * 100).rounded()) < 0.001 { out.shade = Int((off * 100).rounded()); return out }
            }
            var r = p.palette.rgb(out)
            func linear(_ f: (Double) -> Double) {
                func a(_ v: Double) -> Double { let l = v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4), m = min(max(f(l), 0), 1); return m <= 0.0031308 ? m * 12.92 : 1.055 * pow(m, 1 / 2.4) - 0.055 }
                r = RGB(red: a(r.red), green: a(r.green), blue: a(r.blue))
            }
            for (name, v) in mods {
                let h = r.hsl
                switch name {
                case "tint": linear { $0 * v + 1 - v }
                case "shade": linear { $0 * v }
                case "lumMod": r = RGB(h: h.h, s: h.s, l: h.l * v)
                case "lumOff": r = RGB(h: h.h, s: h.s, l: h.l + v)
                case "lum": r = RGB(h: h.h, s: h.s, l: v)
                case "satMod": r = RGB(h: h.h, s: h.s * v, l: h.l)
                case "satOff": r = RGB(h: h.h, s: h.s + v, l: h.l)
                case "sat": r = RGB(h: h.h, s: v, l: h.l)
                case "hueOff": let x = h.h + v * 100_000 / 21_600_000; r = RGB(h: x - x.rounded(.down), s: h.s, l: h.l)
                case "inv": r = RGB(red: 1 - r.red, green: 1 - r.green, blue: 1 - r.blue)
                case "gray": r = RGB(red: r.brightness.squareRoot(), green: r.brightness.squareRoot(), blue: r.brightness.squareRoot())
                default: break
                }
            }
            return Colour(r, opacity: out.opacity)
        }
        return nil
    }

    enum Paint { case none, fill(Filling) }
    /// What fills something; nil when nothing is said. `group` is the filling of the group round it.
    private func fill(in e: Element?, _ p: At, group: Paint? = nil) throws(Trouble) -> Paint? {
        for c in e?.children ?? [] { if let f = try fill(c, p, group) { return f } }
        return nil
    }
    private func fill(_ c: Element, _ p: At, _ group: Paint?) throws(Trouble) -> Paint? {
        switch c.name {
        case "noFill": c.isAsked(); return Paint.none
        case "grpFill": c.isAsked(); return group
        case "solidFill": c.isAsked(); return colour(in: c, p).map { .fill(Filling($0)) } ?? Paint.none
        case "gradFill":
            c.isAsked()
            _ = c["rotWithShape"]; _ = c["flip"]
            var stops: [Filling.Stop] = []
            for g in c.first("gsLst")?.all("gs") ?? [] { if let k = colour(in: g, p) { stops.append(.init(min(max((g.number("pos") ?? 0) / 100_000, 0), 1), k)) } }
            let lin = c.first("lin")
            _ = lin?["scaled"]
            c.skip("tileRect")
            guard !stops.isEmpty else { return Paint.none }
            if stops.count > 20 { stops = Array(stops.prefix(19)) + [stops.last!]; lose("Very long colour gradients", p) }
            if stops.count == 1 { return .fill(Filling(stops[0].colour)) }
            // In the order of the places; two at one place keep theirs
            let sorted = stops.enumerated().sorted { $0.element.at == $1.element.at ? $0.offset < $1.offset : $0.element.at < $1.element.at }.map(\.element)
            return .fill(Filling(sorted, angle: ((lin?.number("ang") ?? 5_400_000) / 60_000).truncatingRemainder(dividingBy: 360).rounded(to: 100)))
        case "blipFill":
            c.isAsked()
            _ = c["dpi"]; _ = c["rotWithShape"]
            if c.first("tile") != nil { c.skip("tile"); lose("Pictures repeated like tiles", p) }
            if let r = c.first("srcRect") { if r.attributes.values.contains(where: { XML.number($0) != 0 }) { lose("Cut pictures as filling", p) }; r.skipAll() }
            if let s = c.first("stretch") { if s.first("fillRect")?.attributes.values.contains(where: { XML.number($0) != 0 }) == true { lose("Shifted pictures as filling", p) }; s.skipAll() }
            guard let b = c.first("blip"), let id = try blip(b, p) else { return Paint.none }
            return .fill(Filling(picture: id))
        case "pattFill":
            c.isAsked(); _ = c["prst"]
            lose("Patterns", p)
            let front = c.first("fgClr").flatMap { colour(in: $0, p) }, back = c.first("bgClr").flatMap { colour(in: $0, p) }
            return (back ?? front).map { .fill(Filling($0)) } ?? Paint.none
        default: return nil
        }
    }

    /// The picture behind an `a:blip`.
    private func blip(_ b: Element, _ p: At) throws(Trouble) -> ID? {
        _ = b["cstate"]
        if b.link("link") != nil { lose("Linked pictures (never loaded)", p) }
        for c in b.children where c.name != "extLst" {
            if c.name == "alphaModFix", c["amt"] == nil || c.number("amt") == 100_000 { c.isAsked(); continue }
            c.isAsked(); c.skipAll(); lose("Recoloured or see-through pictures (they stay in their own colours)", p)
        }
        guard let r = b.link("embed").flatMap({ p.rels[$0] }), !r.isOutside else { return nil }
        if let id = known[r.target] { return id }
        guard let d = try part(r.target) else { known[r.target] = .some(nil); lose("Pictures that are missing in the file", p); return nil }
        guard let kind = Pictures.ending(d) else { known[r.target] = .some(nil); lose("Pictures of an unknown kind", p); return nil }
        if kind == "emf" || kind == "wmf" { hint("Pictures of the kind \(kind.uppercased()), which macOS cannot show. They stay in the file.") } else if (try? Pictures.facts(d)) == nil { hint("Pictures that are damaged or too large to show. They stay in the file.") }
        let id = Pictures.id(d)
        pictures[id] = d; known[r.target] = id
        return id
    }
    private func hint(_ t: String) { if !hints.contains(t) { hints.append(t) } }

    /// The line inside `a:ln`, over what a style said.
    private func line(_ e: Element, _ p: At, over: Border?, isLine: Bool) throws(Trouble) -> Border? {
        for a in ["cap", "algn"] { _ = e[a] }
        if let c = e["cmpd"], c != "sng" { lose("Double lines", p) }
        e.skip("round", "bevel", "miter")
        var b = over ?? Border(Colour(.ink), 0.75)
        if let w = e.number("w") { b.width = Self.pt(w) }
        switch try fill(in: e, p) {
        case .fill(let f)?:
            if let c = f.plain { b.colour = c } else { b.colour = f.stops.first?.colour ?? b.colour; lose("Lines with a colour gradient or picture", p) }
        case Paint.none?: e.skipAll(); return nil
        case nil: if over == nil { e.skipAll(); return nil }
        }
        if let d = e.first("prstDash")?["val"] {
            switch d {
            case "solid": b.pattern = .solid
            case "dash": b.pattern = .dashed
            case "sysDot", "dot": b.pattern = .dotted
            default: b.pattern = .dashed; lose("Some kinds of dashes (they become ordinary ones)", p)
            }
        }
        if e.first("custDash") != nil { e.skip("custDash"); b.pattern = .dashed; lose("Some kinds of dashes (they become ordinary ones)", p) }
        func tip(_ n: String) -> Tip {
            guard let t = e.first(n) else { return .none }
            t.skipAll()
            switch t.attributes["type"] { case "triangle", "stealth": return .arrow; case "arrow": return .open; case "oval", "diamond": return .dot; default: return .none }
        }
        let a = tip("headEnd"), z = tip("tailEnd")
        if isLine { b.startTip = a; b.endTip = z } else { b.startTip = .none; b.endTip = .none }
        return b.width > 0 ? b : { b.width = 0.25; return b }()
    }

    // MARK: Text

    /// What one place in the file says about text. What is nil comes from above.
    struct Look {
        var size: Double?, colour: Colour?, font: String?, bold, italic, underline, strike: Bool?
        var align: TextSide?, list: ListKind?, bullet: String?, bulletColour: Colour??, indent, hang, spacing, before, after: Double?
        /// Shares of the size of the text instead of points.
        var beforeShare, afterShare: Double?, exact: Double?

        func over(_ b: Look) -> Look {
            var o = b
            o.size = size ?? b.size; o.colour = colour ?? b.colour; o.font = font ?? b.font; o.bold = bold ?? b.bold; o.italic = italic ?? b.italic; o.underline = underline ?? b.underline; o.strike = strike ?? b.strike
            o.align = align ?? b.align; o.list = list ?? b.list; o.bullet = bullet ?? b.bullet; o.bulletColour = bulletColour ?? b.bulletColour; o.indent = indent ?? b.indent; o.hang = hang ?? b.hang
            if spacing != nil || exact != nil { o.spacing = spacing; o.exact = exact }
            if before != nil || beforeShare != nil { o.before = before; o.beforeShare = beforeShare }
            if after != nil || afterShare != nil { o.after = after; o.afterShare = afterShare }
            return o
        }
        init() {}
        init(_ l: LevelStyle) { size = l.size; colour = l.colour; font = l.font; bold = l.bold; italic = l.italic; align = l.align; list = l.list; bullet = l.bullet; bulletColour = .some(l.bulletColour); indent = l.indent; hang = l.hang; spacing = l.spacing; before = l.before; after = l.after }
        var level: LevelStyle {
            let s = size ?? 18
            var l = LevelStyle(s, colour ?? Colour(.ink), font: font ?? "+body", bold: bold ?? false, align: align ?? .left)
            l.italic = italic ?? false; l.list = list ?? .none; l.indent = max(0, indent ?? 0); l.hang = hang ?? 0
            if l.list == .bullet { l.bullet = bullet ?? "•"; l.bulletColour = bulletColour ?? nil }
            l.spacing = min(10, max(0.1, (exact.map { $0 / (s * 1.2) } ?? spacing ?? 1).rounded(to: 100)))
            l.before = (beforeShare.map { $0 * s * 1.2 } ?? before ?? 0).rounded(to: 100); l.after = (afterShare.map { $0 * s * 1.2 } ?? after ?? 0).rounded(to: 100)
            return l
        }
    }
    typealias Looks = [Look]
    private static let none = Looks(repeating: Look(), count: 5)
    private func merge(_ a: Looks, _ b: Looks) -> Looks { Swift.zip(a, b).map { $1.over($0) } }

    /// `a:lvl1pPr` to `a:lvl5pPr` in a list style.
    private func looks(_ e: Element?, _ p: At) -> Looks {
        guard let e else { return Self.none }
        let all = e.first("defPPr").map { paragraph($0, p) } ?? Look()
        e.skip("lvl6pPr", "lvl7pPr", "lvl8pPr", "lvl9pPr")
        return (1...5).map { n in e.first("lvl\(n)pPr").map { paragraph($0, p).over(all) } ?? all }
    }
    private static let signs: [String: [String: String]] = [
        "wingdings": ["§": "▪", "ü": "✓", "Ø": "➢", "v": "❖", "q": "❑", "l": "●", "n": "■", "o": "□", "u": "◆", "à": "→", "è": "➔", "\u{F0A7}": "▪", "\u{F0FC}": "✓", "\u{F0D8}": "➢", "\u{F076}": "❖", "\u{F071}": "❑", "\u{F06C}": "●", "\u{F06E}": "■"],
        "symbol": ["·": "•", "\u{F0B7}": "•"], "courier new": ["o": "○"], "wingdings 2": ["": "•"], "wingdings 3": ["": "▸", "}": "▸", "\u{F07D}": "▸"],
    ]
    private func paragraph(_ e: Element, _ p: At) -> Look {
        var l = e.first("defRPr").map { run($0, p) } ?? Look()
        for a in ["defTabSz", "eaLnBrk", "latinLnBrk", "hangingPunct", "fontAlgn", "lvl", "marR"] { _ = e[a] }
        if e.isOn("rtl") { lose("Writing from right to left", p) }
        l.indent = e.number("marL").map(Self.pt); l.hang = e.number("indent").map { -Self.pt($0) }.map { $0 == 0 ? 0 : $0 }
        switch e["algn"] { case "l"?: l.align = .left; case "ctr"?: l.align = .centre; case "r"?: l.align = .right; case nil: break; default: l.align = .justified }
        func space(_ n: String) -> (Double?, Double?) {
            guard let s = e.first(n) else { return (nil, nil) }
            if let v = s.first("spcPct")?.number("val") { return (v / 100_000, nil) }
            return (nil, s.first("spcPts")?.number("val").map { $0 / 100 })
        }
        (l.spacing, l.exact) = space("lnSpc"); (l.beforeShare, l.before) = space("spcBef"); (l.afterShare, l.after) = space("spcAft")
        if l.exact != nil { lose("Line distances in points (they become shares of the text size)", p) }
        if l.beforeShare == 0 { l.beforeShare = nil; l.before = 0 }
        if l.afterShare == 0 { l.afterShare = nil; l.after = 0 }
        e.skip("buSzTx", "buFontTx", "defRPr")
        if e.first("buClrTx") != nil { l.bulletColour = .some(nil) }
        if let c = e.first("buClr") { l.bulletColour = .some(colour(in: c, p)) }
        for n in ["buSzPct", "buSzPts"] { if let s = e.first(n) { if n == "buSzPts" || s["val"] != "100000" && s["val"] != "100%" { lose("The size of bullets", p) }; s.skipAll() } }
        let font = e.first("buFont")
        font?.skipAll()
        if e.first("buNone") != nil { l.list = ListKind.none }
        if let c = e.first("buChar") {
            let sign = c["char"] ?? "•", map = Self.signs[font?.attributes["typeface"]?.lowercased() ?? ""]
            l.list = .bullet
            l.bullet = map.map { $0[sign] ?? $0[""] ?? "•" } ?? (sign.isEmpty ? "•" : String(sign.prefix(1)))
        }
        if e.first("buBlip") != nil { e.skip("buBlip"); l.list = .bullet; l.bullet = "•"; lose("Pictures as bullets", p) }
        if let n = e.first("buAutoNum") {
            l.list = .number
            if n["type"] != "arabicPeriod" { lose("Lists numbered in another way than 1. 2. 3.", p) }
            if let s = n["startAt"], s != "1" { lose("Lists that begin with another number", p) }
        }
        return l
    }
    private func run(_ e: Element, _ p: At) -> Look {
        var l = Look()
        for a in ["lang", "altLang", "dirty", "err", "smtClean", "smtId", "kern", "noProof", "normalizeH", "bmk", "kumimoji"] { _ = e[a] }
        l.size = e.number("sz").map { min(max($0 / 100, Limits.textSize.lowerBound), Limits.textSize.upperBound) }
        if e["b"] != nil { l.bold = e.isOn("b") }
        if e["i"] != nil { l.italic = e.isOn("i") }
        if let u = e["u"] { l.underline = u != "none"; if u != "none", u != "sng" { lose("Some kinds of underlines (they become ordinary ones)", p) } }
        if let s = e["strike"] { l.strike = s != "noStrike"; if s == "dblStrike" { lose("Text struck out twice (it becomes once)", p) } }
        for f in ["ea", "cs", "sym"] { if let x = e.first(f) { if let t = x["typeface"], !t.isEmpty, !t.hasPrefix("+"), t != e.first("latin")?["typeface"] { lose(Self.scripts, p) }; x.skipAll() } }
        e.skip("uLnTx", "uFillTx")
        for c in e.children {
            switch c.name {
            case "solidFill": c.isAsked(); l.colour = colour(in: c, p)
            case "gradFill": c.isAsked(); l.colour = c.first("gsLst")?.all("gs").first.flatMap { colour(in: $0, p) }; c.skipAll(); lose("Text with a colour gradient", p)
            case "noFill", "blipFill", "pattFill", "grpFill": c.isAsked(); c.skipAll(); lose("Letters filled in another way than with a colour", p)
            case "ln": c.isAsked(); if c.first("noFill") == nil, !c.children.isEmpty { lose("Outlined letters", p) }; c.skipAll()
            case "latin": c.isAsked(); l.font = c["typeface"].flatMap { $0.isEmpty ? nil : p.palette.font($0) }; c.skipAll()
            default: break
            }
        }
        return l
    }

    /// The text box settings, over what comes from above.
    private func box(_ e: Element?, _ p: At, over: TextBox) -> (TextBox, turned: Bool) {
        guard let e else { return (over, false) }
        var b = over
        for a in ["rtlCol", "fromWordArt", "forceAA", "upright", "compatLnSpc", "spcFirstLastPara", "vertOverflow", "horzOverflow", "spcCol"] { _ = e[a] }
        if let v = e.number("lIns") { b.left = Self.pt(v) }
        if let v = e.number("rIns") { b.right = Self.pt(v) }
        if let v = e.number("tIns") { b.top = Self.pt(v) }
        if let v = e.number("bIns") { b.bottom = Self.pt(v) }
        switch e["anchor"] { case "t"?: b.anchor = .top; case "ctr"?: b.anchor = .middle; case "b"?: b.anchor = .bottom; case nil: break; default: b.anchor = .top }
        if e.isOn("anchorCtr") { lose("Text boxes centred as a whole", p) }
        if let w = e["wrap"] { b.wraps = w != "none" }
        if let v = e["vert"], v != "horz" { lose("Upright text (it becomes ordinary)", p) }
        if let n = e.int("numCol"), n > 1 { lose("Text in columns", p) }
        if let f = e.first("normAutofit") { f.skipAll(); b.fit = .shrink }
        if e.first("spAutoFit") != nil { b.fit = .grow }
        if e.first("noAutofit") != nil { b.fit = .none }
        if let w = e.first("prstTxWarp") { if w["prst"] != "textNoShape" { lose("Word art (it becomes ordinary text)", p) }; w.skipAll() }
        let r = e.number("rot") ?? 0
        if r != 0, r != 10_800_000 { lose("Text turned in its shape", p) }
        return (b, r == 10_800_000)
    }

    /// The paragraphs of a text, said as differences from `base`, the looks Slides would use anyway.
    private func text(_ e: Element?, _ p: At, _ mine: Looks, base: [LevelStyle]) -> RichText {
        guard let e else { return RichText() }
        let above = merge(mine, looks(e.first("lstStyle"), p))
        var out: [Paragraph] = []
        for q in e.all("p") {
            let pr = q.first("pPr"), level = min(max(pr?.int("lvl") ?? 0, 0), 4)
            if (pr?.int("lvl") ?? 0) > 4 { lose("Lists with more than five levels", p) }
            let said = pr.map { paragraph($0, p) } ?? Look()
            if let end = q.first("endParaRPr") {
                // Behind other text it is only for what would be typed next
                if !q.children.contains(where: { ["r", "br", "fld"].contains($0.name) }), let size = end.number("sz"), size / 100 != (above[level].size ?? 18) { lose("The size of empty lines", p) }
                end.skipAll()
            }
            var runs: [Run] = [], first: Double?
            // In the file breaks and runs stand beside each other
            for r in q.children {
                switch r.name {
                case "r", "br", "fld":
                    r.isAsked()
                    var look = above[level]
                    let rp = r.first("rPr")
                    let own = rp.map { run($0, p) } ?? Look()
                    look = own.over(look)
                    var s = Self.difference(look.level, base[level])
                    if look.underline == true { s.underline = true }
                    if look.strike == true { s.strike = true }
                    if let h = rp?.first("hlinkClick") {
                        if let t = h["tooltip"], !t.isEmpty { lose("Hints on links", p) }
                        _ = h["history"]; _ = h["invalidUrl"]; _ = h["tgtFrame"]; _ = h["endSnd"]; _ = h["highlightClick"]
                        if let a = h["action"], !a.isEmpty { lose("Links to other slides and actions", p); _ = h.link() } else if let t = h.link().flatMap({ p.rels[$0] }), t.isOutside {
                            s.link = t.target
                            // PowerPoint shows links in the colour for links, unless this says otherwise
                            var isOwn = false
                            h.walk { if $0.name == ":hlinkClr", $0.attributes["val"] == "tx" { isOwn = true } }
                            s.colour = isOwn ? look.level.colour : nil
                            s.underline = own.underline == false ? false : nil
                        }
                        h.skipAll()
                    }
                    var t = r.name == "br" ? "\u{2028}" : XML.decoded(r.first("t")?.text ?? "").replacingOccurrences(of: "\u{B}", with: "\u{2028}")
                    var field: Field?
                    if r.name == "fld" {
                        _ = r["id"]; r.skip("pPr")
                        if r["type"] == "slidenum" { field = .number; if t.isEmpty { t = "‹#›" } } else { lose("Dates that change by themselves (they become ordinary text)", p) }
                    }
                    if first == nil { first = look.size }
                    if !t.isEmpty { runs.append(Run(t, s, field: field)) }
                default: if r.name == "AlternateContent" || r.name == ":m" { r.isAsked(); r.skipAll(); lose("Formulas in text", p) }
                }
            }
            // Distances given as shares go by the size of the text that is there
            var whole = said.over(above[level])
            if let first { whole.size = first }
            let l = whole.level, b = base[level]
            var s = ParagraphStyle(level: level)
            if l.align != b.align { s.align = l.align }
            if l.list != b.list { s.list = l.list }
            if l.list == .bullet, l.bullet != b.bullet || b.list != .bullet { s.bullet = l.bullet }
            if l.list == .bullet, let c = said.bulletColour, c != above[level].level.bulletColour { lose("The colour of single bullets", p) }
            if l.indent != b.indent { s.indent = l.indent }
            if l.hang != b.hang { s.hang = l.hang }
            if l.spacing != b.spacing { s.spacing = l.spacing }
            if l.before != b.before { s.before = l.before }
            if l.after != b.after { s.after = l.after }
            out.append(Paragraph(runs, s))
        }
        return RichText(out).joined()
    }
    static func difference(_ l: LevelStyle, _ b: LevelStyle) -> RunStyle {
        var s = RunStyle()
        if l.size != b.size { s.size = l.size }
        if l.colour != b.colour { s.colour = l.colour }
        if l.font != b.font { s.font = l.font }
        if l.bold != b.bold { s.bold = l.bold }
        if l.italic != b.italic { s.italic = l.italic }
        return s
    }

    // MARK: Masters and layouts

    /// A place in a master or layout, with what the slides take from it.
    struct Holder { var type, idx: String; var frame: CGRect?; var looks: Looks; var box: TextBox; var fill: Filling?; var stroke: Border?; var form = Figure.rectangle; var adjust: [Double] = []; var outline: Outline?; var turn = 0.0; var id: ID? }
    struct MasterSource { var background: Filling?; var behind: [Item]; var free: [LevelStyle]; var freeLooks, title, body, other: Looks; var holders: [Holder] }
    struct LayoutSource { var palette: Palette; var master: MasterSource; var holders: [Holder] }

    private func background(_ root: Element, _ p: At) throws(Trouble) -> Filling? {
        guard let bg = root.first("cSld")?.first("bg") else { return nil }
        _ = bg["bwMode"]
        if let pr = bg.first("bgPr") {
            _ = pr["shadeToTitle"]
            if case .fill(let f)? = try fill(in: pr, p) { return f }
            return nil
        }
        guard let r = bg.first("bgRef"), let n = r.int("idx") else { return nil }
        var q = p
        q.phColour = colour(in: r, p)
        q.rels = p.palette.themeRels; q.part = p.palette.themePart
        let list = n > 1_000 ? p.palette.backs : p.palette.fills, k = n > 1_000 ? n - 1_001 : n - 1
        guard list.indices.contains(k) else { return nil }
        if case .fill(let f)? = try fill(list[k], q, nil) { return f }
        return nil
    }
    /// What moves in a master or layout. It would move on every slide made with it.
    private func moving(_ e: Element, _ p: At) {
        if e.first("transition") != nil || e.children.contains(where: { $0.name == "AlternateContent" && $0.contains("transition") }) { lose("Transitions", p) }
        for a in e.children where a.name == "AlternateContent" && a.contains("transition") { a.isAsked(); a.skipAll() }
        if e.first("timing")?.contains("childTnLst") == true { lose("Animations", p) }
        e.skip("timing", "transition", "hf")
    }
    private static func kind(_ type: String) -> Place.Kind? {
        switch type { case "title", "ctrTitle": .title; case "subTitle": .subtitle; case "pic": .picture; case "dt", "ftr", "sldNum", "hdr", "sldImg": nil; default: .text }
    }

    private func master(_ e: Element, _ p: At, _ defaults: Element?) throws(Trouble) -> MasterSource {
        _ = e["preserve"]
        let t = e.first("txStyles")
        var start = Look()
        start.size = 18; start.colour = p.palette.colour("tx1"); start.font = p.palette.font("+mn-lt")
        let base = Looks(repeating: start, count: 5)
        let title = merge(base, looks(t?.first("titleStyle"), p)), body = merge(base, looks(t?.first("bodyStyle"), p)), other = merge(base, looks(t?.first("otherStyle"), p)), free = merge(other, looks(defaults, p))
        var out = MasterSource(background: try background(e, p), behind: [], free: free.map(\.level), freeLooks: free, title: title, body: body, other: other, holders: [])
        moving(e, p)
        guard let tree = e.first("cSld")?.first("spTree") else { throw Self.notWhole }
        for s in tree.children where s.name == "sp" {
            guard let ph = s.first("nvSpPr")?.first("nvPr")?.first("ph") else { continue }
            let type = ph["type"] ?? "obj"
            out.holders.append(try holder(s, p, type: type, idx: ph["idx"] ?? "0", over: Holder(type: type, idx: "", frame: nil, looks: ["title", "ctrTitle"].contains(type) ? title : Self.kind(type) == nil ? other : body, box: TextBox())))
        }
        out.behind = try items(tree, p, Ground(levels: out.free, looks: free, holders: [], places: []), skippingPlaces: true)
        return out
    }
    private func holder(_ s: Element, _ p: At, type: String, idx: String, over: Holder) throws(Trouble) -> Holder {
        var h = over
        h.type = type; h.idx = idx
        s.isAsked()
        s.first("nvSpPr")?.skipAll(); s.skip("style")
        let pr = s.first("spPr")
        if let x = pr?.first("xfrm") { let f = frame(x); h.frame = f.frame; h.turn = f.turn }
        if let g = try geometry(pr, h.frame?.size ?? .zero, p) { (h.form, h.adjust, h.outline) = g }
        switch try fill(in: pr, p) { case .fill(let f)?: h.fill = f; case Paint.none?: h.fill = nil; case nil: break }
        if let l = pr?.first("ln") { h.stroke = try line(l, p, over: h.stroke, isLine: false) }
        let b = s.first("txBody")
        h.box = box(b?.first("bodyPr"), p, over: h.box).0
        h.looks = merge(h.looks, looks(b?.first("lstStyle"), p))
        // The words in it are only a request
        b?.skip("p")
        return h
    }

    private func layout(_ e: Element, _ p: At, _ m: MasterSource, id: ID, isMain: Bool) throws(Trouble) -> (SlideLayout, LayoutSource) {
        for a in ["preserve", "userDrawn", "matchingName"] { _ = e[a] }
        moving(e, p)
        guard let c = e.first("cSld"), let tree = c.first("spTree") else { throw Self.notWhole }
        let kind: SlideLayout.Kind = switch e["type"] { case "title"?: .title; case "obj"?: .content; case "twoObj"?: .columns; case "picTx"?: .picture; case "secHead"?: .section; case "titleOnly"?: .titleOnly; case "blank"?: .empty; default: .other }
        var out = SlideLayout(id: id, kind: kind, name: c["name"].map(XML.decoded) ?? "Layout", places: []), holders: [Holder] = [], counts: [String: Int] = [:]
        out.background = try background(e, p)
        out.showsTheme = e.isOn("showMasterSp", otherwise: true)
        for s in tree.children where s.name == "sp" {
            guard let ph = s.first("nvSpPr")?.first("nvPr")?.first("ph") else { continue }
            for a in ["orient", "sz"] { _ = ph[a] }
            if ph.isOn("hasCustomPrompt") { lose("Own hints in empty places", p) }
            let type = ph["type"] ?? "obj", idx = ph["idx"] ?? "0"
            let up = m.holders.first { h in h.type == type || type == "ctrTitle" && h.type == "title" } ?? (Self.kind(type) == nil || Self.kind(type) == .title ? nil : m.holders.first { $0.type == "body" })
            var h = try holder(s, p, type: type, idx: idx, over: up ?? Holder(type: type, idx: idx, frame: nil, looks: Self.kind(type) == .title ? m.title : Self.kind(type) == nil ? m.other : m.body, box: TextBox()))
            if let k = Self.kind(type) {
                counts[k.rawValue, default: 0] += 1
                let n = counts[k.rawValue]!, name = n == 1 ? k.rawValue : "\(k.rawValue)\(n)"
                h.id = name
                if h.fill != nil || h.stroke != nil || h.form != .rectangle { lose("Coloured places in the layouts (on the slides they stay)", nil) }
                out.places.append(Place(name, k, h.frame ?? CGRect(x: 60, y: 60, width: 400, height: 100), box: h.box, levels: h.looks.map(\.level)))
            }
            // The writer puts these three at the foot of each layout, where PowerPoint has them too
            if let f = h.frame, let usual = ["dt": 0.0667, "ftr": 0.33, "sldNum": 0.7333][type], abs(f.minX / size.width - usual) > 0.03 || abs(f.midY / size.height - 0.9525) > 0.03 { lose("Own places for date, footer and number (they go to the foot)", p) }
            holders.append(h)
        }
        out.behind = try items(tree, p, Ground(levels: m.free, looks: m.freeLooks, holders: [], places: []), skippingPlaces: true)
        if !isMain {
            // Its master is not the one of the presentation, so it brings everything along
            if out.background == nil { out.background = m.background ?? Filling(Colour(p.palette.rgb(.paper))) }
            if out.showsTheme { out.behind = Editor.renewed(Slide(layout: "", items: m.behind)).items + out.behind }
            out.showsTheme = false
        }
        return (out, LayoutSource(palette: p.palette, master: m, holders: holders))
    }

    // MARK: Slides

    private func slide(_ e: Element, _ p: At, _ l: SlideLayout, _ src: LayoutSource, _ free: [LevelStyle], id: ID) throws(Trouble) -> Slide {
        var s = Slide(id: id, layout: l.id)
        s.isHidden = !e.isOn("show", otherwise: true)
        if !e.isOn("showMasterSp", otherwise: true) { lose("Slides without the pictures behind them", p) }
        s.background = try background(e, p)
        guard let tree = e.first("cSld")?.first("spTree") else { throw Self.notWhole }
        _ = e.first("cSld")?["name"]
        s.items = try items(tree, p, Ground(levels: free, looks: src.master.freeLooks, holders: src.holders, places: l.places, other: src.master.other), skippingPlaces: false)
        s.transition = transition(e, p)
        if let t = e.first("timing") { if t.contains("childTnLst") { lose("Animations", p) }; t.skipAll() }
        for r in p.rels.values {
            switch r.kind {
            case "notesSlide" where !r.isOutside: s.notes = try notes(r.target, p)
            case "comments", "threadedComment": used.insert(r.target.lowercased()); lose("Comments", p)
            case "tags": used.insert(r.target.lowercased()); lose("Notes of add-ins", p)
            default: break
            }
        }
        rest(e, p)
        return s
    }
    private func transition(_ e: Element, _ p: At) -> Transition {
        var t = e.first("transition"), isNew = false
        for a in e.children where a.name == "AlternateContent" && a.contains("transition") {
            a.isAsked()
            let choice = a.first("Choice")?.first("transition")
            isNew = choice?.children.contains { $0.name.hasPrefix(":") } ?? false
            t = isNew ? a.first("Fallback")?.first("transition") ?? choice : choice ?? a.first("Fallback")?.first("transition")
            a.skipAll()
        }
        guard let t else { return .none }
        if t.attributes["advTm"] != nil || t.attributes["advClick"] == "0" { lose("Slides that go on by themselves", p) }
        let kinds = t.children.filter { !["extLst", "sndAc"].contains($0.name) }
        if t.first("sndAc") != nil { lose("Videos and sounds", p) }
        t.skipAll()
        guard let k = kinds.first else { return .none }
        if isNew { lose("Some transitions (they become a fade)", p); return .fade }
        switch k.name {
        case "fade": return .fade
        case "push": if (k.attributes["dir"] ?? "l") != "l" { lose("The direction of transitions", p) }; return .push
        case "wipe": if (k.attributes["dir"] ?? "l") != "l" { lose("The direction of transitions", p) }; return .wipe
        case "cut": return .none
        default: lose("Some transitions (they become a fade)", p); return .fade
        }
    }
    private func notes(_ name: String, _ p: At) throws(Trouble) -> String {
        guard let e = try xml(name), let tree = e.first("cSld")?.first("spTree") else { return "" }
        var out: [String] = [], isPlain = true
        for r in try rels(name).values where r.kind == "theme" || r.kind == "themeOverride" { used.insert(r.target.lowercased()) }
        for s in tree.children {
            if ["nvGrpSpPr", "grpSpPr", "extLst"].contains(s.name) { continue }
            guard s.name == "sp", let ph = s.first("nvSpPr")?.first("nvPr")?.first("ph") else { lose("Pictures and shapes on the notes pages", p); continue }
            guard ph["type"] == "body" else { continue }
            for q in s.first("txBody")?.all("p") ?? [] {
                out.append(q.children.map { r in r.name == "br" ? "\n" : r.name == "r" || r.name == "fld" ? XML.decoded(r.first("t")?.text ?? "") : "" }.joined())
                q.walk { r in if r.name == "rPr", r.attributes["b"] == "1" || r.attributes["i"] == "1" || (r.attributes["u"] ?? "none") != "none" || r.children.contains(where: { $0.name == "solidFill" || $0.name == "hlinkClick" }) { isPlain = false } }
            }
        }
        if !isPlain { lose("Bold, coloured and other formatting in the notes", p) }
        let t = out.joined(separator: "\n")
        guard t.utf16.count > Limits.notes else { return t }
        lose("Very long notes (they are cut)", p)
        return String(t.prefix(Limits.notes / 2))
    }

    // MARK: Things

    /// What free text and places look like where things are read.
    struct Ground { var levels: [LevelStyle]; var looks: Looks; var holders: [Holder]; var places: [Place]; var other: Looks? }
    struct Frame { var frame: CGRect; var turn: Double; var flipX, flipY: Bool }
    /// From the room inside a group to the one round it.
    struct Room { var out: Frame; var inside: CGRect
        func map(_ f: Frame) -> Frame {
            let kx = inside.width > 0 ? out.frame.width / inside.width : 1, ky = inside.height > 0 ? out.frame.height / inside.height : 1
            var g = f
            let m = f.frame.middle, isAcross = abs(sin(f.turn * .pi / 180)) > 0.70711, w = f.frame.width * (isAcross ? ky : kx), h = f.frame.height * (isAcross ? kx : ky), o = out.frame.middle
            var c = CGPoint(x: out.frame.minX + (m.x - inside.minX) * kx, y: out.frame.minY + (m.y - inside.minY) * ky)
            if out.flipX { c.x = 2 * o.x - c.x; g.flipX.toggle(); g.turn = -g.turn }
            if out.flipY { c.y = 2 * o.y - c.y; g.flipY.toggle(); g.turn = -g.turn }
            c = c.turned(out.turn, round: o)
            g.turn += out.turn
            g.frame = CGRect(x: c.x - w / 2, y: c.y - h / 2, width: w, height: h)
            return g
        }
    }
    /// In points, not rounded.
    private func frame(_ x: Element) -> Frame {
        let o = x.first("off"), e = x.first("ext")
        return Frame(frame: CGRect(x: (o?.number("x") ?? 0) / 12_700, y: (o?.number("y") ?? 0) / 12_700, width: max(0, e?.number("cx") ?? 0) / 12_700, height: max(0, e?.number("cy") ?? 0) / 12_700), turn: (x.number("rot") ?? 0) / 60_000, flipX: x.isOn("flipH"), flipY: x.isOn("flipV"))
    }

    /// Of the slides.
    private var size = CGSize(width: 960, height: 540)
    private var counter = 0
    /// The size of text in charts.
    private var textSize = 14.0
    private func nextID() -> ID { counter += 1; return "i\(counter)" }

    private func items(_ tree: Element, _ p: At, _ slot: Ground, skippingPlaces: Bool, rooms: [Room] = [], groups: [ID] = [], groupFill: Paint? = nil) throws(Trouble) -> [Item] {
        var out: [Item] = []
        tree.first("nvGrpSpPr")?.skipAll(); tree.first("grpSpPr")?.first("xfrm")?.skipAll()
        for e in tree.children {
            guard counter < 200_000 else { throw .damaged("The file has more things in it than Novrin Slides opens.") }
            func put(_ i: Item, _ f: Frame) {
                var i = i, f = f
                for r in rooms.reversed() { f = r.map(f) }
                i.frame = f.frame; i.turn = f.turn; i.flipX = f.flipX; i.flipY = f.flipY; i.groups = groups
                out.append(i)
            }
            switch e.name {
            case "nvGrpSpPr", "grpSpPr", "extLst": break
            case "sp", "cxnSp":
                e.isAsked()
                _ = e["useBgFill"]; _ = e["macro"]; _ = e["textlink"]; _ = e["modelId"]
                if e.attributes["useBgFill"] == "1" { lose("Shapes filled with the background", p) }
                let nv = e.first(e.name == "sp" ? "nvSpPr" : "nvCxnSpPr"), ph = nv?.first("nvPr")?.first("ph")
                if skippingPlaces, ph != nil { continue }
                if let (i, f) = try shape(e, nv, ph, p, slot, groupFill, isConnector: e.name == "cxnSp") { put(i, f) }
            case "pic":
                e.isAsked()
                let nv = e.first("nvPicPr"), ph = nv?.first("nvPr")?.first("ph")
                if skippingPlaces, ph != nil { e.skipAll(); continue }
                if let (i, f) = try picture(e, nv, ph, p, slot) { put(i, f) }
            case "grpSp":
                e.isAsked()
                let nv = e.first("nvGrpSpPr")?.first("cNvPr")
                if hidden(nv, p) { e.skipAll(); continue }
                if nv.map({ about($0, p) })?.isEmpty == false { lose("Descriptions of groups", p) }
                e.first("nvGrpSpPr")?.skip("cNvGrpSpPr", "nvPr")
                let pr = e.first("grpSpPr"), x = pr?.first("xfrm"), f = x.map(frame)
                _ = pr?["bwMode"]
                var inner = rooms
                if let x, let f { inner.append(Room(out: f, inside: CGRect(x: (x.first("chOff")?.number("x") ?? 0) / 12_700, y: (x.first("chOff")?.number("y") ?? 0) / 12_700, width: (x.first("chExt")?.number("cx") ?? 0) / 12_700, height: (x.first("chExt")?.number("cy") ?? 0) / 12_700))) }
                guard inner.count <= 60 else { throw Self.notWhole }
                let own = try fill(in: pr, p, group: groupFill)
                if groups.count >= Limits.groups { lose("Very deep groups", p) }
                out += try items(e, p, slot, skippingPlaces: skippingPlaces, rooms: inner, groups: groups.count < Limits.groups ? groups + ["g" + nextID()] : groups, groupFill: own ?? groupFill)
            case "graphicFrame":
                e.isAsked()
                let nv = e.first("nvGraphicFramePr"), f = e.first("xfrm").map(frame) ?? Frame(frame: .zero, turn: 0, flipX: false, flipY: false)
                nv?.skip("cNvGraphicFramePr", "nvPr")
                if hidden(nv?.first("cNvPr"), p) { e.skipAll(); continue }
                let about = nv?.first("cNvPr").map { self.about($0, p) } ?? ""
                guard let g = e.first("graphic")?.first("graphicData") else { continue }
                _ = g["uri"]; _ = e["macro"]; _ = e["bwMode"]
                if let t = g.first("tbl") {
                    var i = Item(.table, id: nextID(), at: f.frame)
                    i.table = try table(t, p, slot); i.about = about
                    if f.turn != 0 { lose("Turned tables", p) }
                    if rooms.contains(where: { $0.out.turn != 0 }) { lose("Turned tables", p) }
                    put(i, f)
                } else if let c = g.first("chart") {
                    var i = Item(.chart, id: nextID(), at: f.frame)
                    guard let r = c.link().flatMap({ p.rels[$0] }), !r.isOutside, let k = try chart(r.target, p) else { lose("Charts that are damaged (not shown)", p); continue }
                    i.chart = k; i.about = about
                    put(i, f)
                } else if let d = g.first("relIds") { try smartArt(d, p, slot, f, rooms, groups, &out) } else if g.contains("oleObj") {
                    // A picture of it is beside it
                    lose("Contents of other programs, such as Excel or Word (their picture stays when there is one)", p)
                    var pic: Element?
                    g.walk { if $0.name == "pic", pic == nil { pic = $0 } }
                    if let pic, let (i, q) = try picture(pic, pic.first("nvPicPr"), nil, p, slot) { put(i, q.frame.isEmpty ? f : q) }
                    g.skipAll()
                } else { lose("Things that Novrin Slides cannot show", p); g.skipAll() }
            case "AlternateContent":
                e.isAsked()
                for c in e.all("Choice") { c.skipAll() }
                lose("Things only newer PowerPoint versions know (their picture stays when there is one)", p)
                if let f = e.first("Fallback") { out += try items(f, p, slot, skippingPlaces: skippingPlaces, rooms: rooms, groups: groups, groupFill: groupFill) }
            default: break
            }
        }
        return out
    }
    private func hidden(_ c: Element?, _ p: At) -> Bool {
        guard c?.isOn("hidden") == true else { return false }
        lose("Hidden things on slides (left out)", p)
        return true
    }
    private func about(_ c: Element, _ p: At) -> String {
        for a in ["id", "name", "hidden"] { _ = c[a] }
        if let t = c["title"], !t.isEmpty { lose("Titles of descriptions", p) }
        if c.first("hlinkClick") != nil || c.first("hlinkHover") != nil { c.skip("hlinkClick", "hlinkHover"); lose("Links on shapes and pictures", p) }
        return XML.decoded(c["descr"] ?? "")
    }

    static let figures: [String: Figure] = ["rect": .rectangle, "roundRect": .rounded, "ellipse": .ellipse, "triangle": .triangle, "rtTriangle": .rightTriangle, "diamond": .diamond, "parallelogram": .parallelogram, "trapezoid": .trapezoid, "pentagon": .pentagon, "hexagon": .hexagon, "octagon": .octagon, "mathPlus": .plus, "plus": .plus, "star5": .star, "heart": .heart, "rightArrow": .arrowRight, "leftArrow": .arrowLeft, "upArrow": .arrowUp, "downArrow": .arrowDown, "leftRightArrow": .arrowBoth, "chevron": .chevron, "homePlate": .homePlate, "wedgeRoundRectCallout": .speech, "wedgeEllipseCallout": .roundSpeech, "donut": .ring, "frame": .frame, "can": .cylinder, "leftBracket": .bracketLeft, "rightBracket": .bracketRight, "moon": .moon, "cloud": .cloud,
        "flowChartProcess": .rectangle, "flowChartDecision": .diamond, "flowChartConnector": .ellipse, "flowChartAlternateProcess": .rounded, "flowChartTerminator": .rounded]
    static let adjustNames: [Figure: [String]] = [.hexagon: ["adj", "vf"], .star: ["adj", "hf", "vf"], .arrowRight: ["adj1", "adj2"], .arrowLeft: ["adj1", "adj2"], .arrowUp: ["adj1", "adj2"], .arrowDown: ["adj1", "adj2"], .arrowBoth: ["adj1", "adj2"], .speech: ["adj1", "adj2", "adj3"], .roundSpeech: ["adj1", "adj2"], .frame: ["adj1"]]

    private func geometry(_ pr: Element?, _ size: CGSize, _ p: At) throws(Trouble) -> (Figure, [Double], Outline?)? {
        if let g = pr?.first("prstGeom") {
            let name = g["prst"] ?? "rect", guides = g.first("avLst")?.all("gd") ?? []
            var given: [String: Double] = [:]
            for q in guides { if let n = q["name"], let f = q["fmla"], f.hasPrefix("val "), let v = Double(f.dropFirst(4)), v.isFinite { given[n] = v / 100_000 } }
            if name.hasPrefix("bentConnector") || name.hasPrefix("curvedConnector") { return (.free, [], Self.connector(name, given["adj1"] ?? 0.5, size)) }
            guard let f = Self.figures[name] else {
                if name != "line", name != "straightConnector1" { lose("The shape “\(name)” (it becomes a simpler one)", p) }
                return (name.contains("ound") ? .rounded : name.hasPrefix("star") || name.hasPrefix("irregular") ? .star : name.contains("Arrow") ? .arrowRight : name.contains("Callout") ? .speech : .rectangle, [], nil)
            }
            if name == "flowChartTerminator" { return (f, [0.5], nil) }
            // “mathPlus” has other proportions than ours
            if name == "mathPlus" { return (f, [0.38], nil) }
            guard let usual = Forms.usual[f] else { return (f, [], nil) }
            let names = Self.adjustNames[f] ?? ["adj"], all = usual.indices.map { n in given[names[n]] ?? (names[n] == "adj1" && given["adj"] != nil ? given["adj"]! : usual[n]) }
            return (f, all == usual ? [] : all, nil)
        }
        guard let g = pr?.first("custGeom") else { return nil }
        g.skip("avLst", "ahLst", "cxnLst")
        for q in g.first("pathLst")?.all("path") ?? [] { if (q["fill"] ?? "norm") != "norm" || !q.isOn("stroke", otherwise: true) { lose("Parts of free shapes that have no line or another filling", p) } }
        let out = custom(g, size)
        g.skipAll()
        guard let out else { lose("Free shapes that are damaged (they become rectangles)", p); return (.rectangle, [], nil) }
        return (.free, [], out)
    }
    private static func connector(_ name: String, _ a: Double, _ size: CGSize) -> Outline {
        let w = min(1e9, max(1, (size.width * 100).rounded())), h = min(1e9, max(1, (size.height * 100).rounded())), x = (w * min(max(a, -10), 10)).rounded()
        func n(_ v: Double) -> String { String(Int(v)) }
        let path = name == "bentConnector2" ? "M 0 0 L \(n(w)) 0 L \(n(w)) \(n(h))" : name == "curvedConnector2" ? "M 0 0 C \(n((w / 2).rounded())) 0 \(n(w)) \(n((h / 2).rounded())) \(n(w)) \(n(h))"
            : name.hasPrefix("curved") ? "M 0 0 C \(n(x)) 0 \(n(x)) \(n(h)) \(n(w)) \(n(h))" : "M 0 0 L \(n(x)) 0 L \(n(x)) \(n(h)) L \(n(w)) \(n(h))"
        return Outline(width: w, height: h, path: path)
    }

    /// The path of a free shape. Its places may be calculated by small formulas.
    private func custom(_ g: Element, _ size: CGSize) -> Outline? {
        let w = (size.width * 12_700).rounded(), h = (size.height * 12_700).rounded()
        var names: [String: Double] = ["l": 0, "t": 0, "r": w, "b": h, "w": w, "h": h, "hc": w / 2, "vc": h / 2, "ss": min(w, h), "ls": max(w, h), "cd2": 10_800_000, "cd4": 5_400_000, "cd8": 2_700_000, "3cd4": 16_200_000, "3cd8": 8_100_000, "5cd8": 13_500_000, "7cd8": 18_900_000]
        for n in [2, 3, 4, 5, 6, 8, 10, 12, 16, 32] { names["wd\(n)"] = w / Double(n); names["hd\(n)"] = h / Double(n); names["ssd\(n)"] = min(w, h) / Double(n) }
        func value(_ s: Substring) -> Double? { Double(s) ?? names[String(s)] }
        for list in ["avLst", "gdLst"] {
            for q in g.first(list)?.all("gd") ?? [] {
                guard let n = q["name"], let f = q["fmla"]?.split(separator: " "), let op = f.first else { return nil }
                let a = f.dropFirst().compactMap(value)
                guard a.count == f.count - 1 else { return nil }
                func x(_ n: Int) -> Double { n < a.count ? a[n] : 0 }
                func rad(_ v: Double) -> Double { v / 60_000 * .pi / 180 }
                let v: Double
                switch op {
                case "val": v = x(0)
                case "*/": v = x(2) == 0 ? 0 : x(0) * x(1) / x(2)
                case "+-": v = x(0) + x(1) - x(2)
                case "+/": v = x(2) == 0 ? 0 : (x(0) + x(1)) / x(2)
                case "?:": v = x(0) > 0 ? x(1) : x(2)
                case "abs": v = abs(x(0))
                case "min": v = min(x(0), x(1))
                case "max": v = max(x(0), x(1))
                case "sqrt": v = max(0, x(0)).squareRoot()
                case "mod": v = (x(0) * x(0) + x(1) * x(1) + x(2) * x(2)).squareRoot()
                case "pin": v = min(max(x(1), x(0)), x(2))
                case "sin": v = x(0) * sin(rad(x(1)))
                case "cos": v = x(0) * cos(rad(x(1)))
                case "tan": v = x(0) * tan(rad(x(1)))
                case "at2": v = atan2(x(1), x(0)) * 180 / .pi * 60_000
                case "cat2": v = x(0) * cos(atan2(x(2), x(1)))
                case "sat2": v = x(0) * sin(atan2(x(2), x(1)))
                default: return nil
                }
                names[n] = v
            }
        }
        let paths = g.first("pathLst")?.all("path") ?? []
        guard let first = paths.first, paths.count <= 1_000 else { return nil }
        func side(_ e: Element, _ n: String, _ other: Double) -> Double { let v = e.number(n) ?? 0; return v > 0 ? v : other }
        let pw = side(first, "w", w), ph = side(first, "h", h), out = CGMutablePath()
        for q in paths {
            // Several paths are brought to the size of the first
            let kx = side(q, "w", w) > 0 ? pw / side(q, "w", w) : 1, ky = side(q, "h", h) > 0 ? ph / side(q, "h", h) : 1
            for c in q.children {
                var points: [CGPoint] = []
                for t in c.all("pt") { guard let x = t["x"].flatMap({ value(Substring($0)) }), let y = t["y"].flatMap({ value(Substring($0)) }), abs(x) < 1e9, abs(y) < 1e9 else { return nil }; points.append(CGPoint(x: x * kx, y: y * ky)) }
                if c.name != "moveTo", out.isEmpty { return nil }
                switch (c.name, points.count) {
                case ("moveTo", 1): out.move(to: points[0])
                case ("lnTo", 1): out.addLine(to: points[0])
                case ("cubicBezTo", 3): out.addCurve(to: points[2], control1: points[0], control2: points[1])
                case ("quadBezTo", 2): out.addQuadCurve(to: points[1], control: points[0])
                case ("close", 0): out.closeSubpath()
                case ("arcTo", 0):
                    func a(_ n: String) -> Double { c[n].flatMap { value(Substring($0)) } ?? 0 }
                    Forms.arc(out, a("wR"), a("hR"), a("stAng") / 60_000, a("swAng") / 60_000, kx, ky)
                default: return nil
                }
            }
        }
        var isPossible = true
        out.applyWithBlock { e in for n in 0..<[1, 1, 2, 3, 0][Int(e.pointee.type.rawValue)] { let q = e.pointee.points[n]; if !q.x.isFinite || !q.y.isFinite { isPossible = false } } }
        guard isPossible else { return nil }
        // Whole numbers. When there are others, small boxes are made finer.
        var isWhole = true
        out.applyWithBlock { e in for n in 0..<[1, 1, 2, 3, 0][Int(e.pointee.type.rawValue)] { let q = e.pointee.points[n]; if q.x != q.x.rounded() || q.y != q.y.rounded() { isWhole = false } } }
        let k = !isWhole && max(pw, ph) < 100_000 ? 1_000.0 : 1.0, o = Outline(width: (pw * k).rounded(), height: (ph * k).rounded(), path: Self.words(out, k))
        return Forms.parse(o) == nil ? nil : o
    }
    static func words(_ p: CGPath, _ k: Double) -> String {
        var out: [String] = [], at = CGPoint.zero
        func n(_ q: CGPoint) -> String { func i(_ v: Double) -> String { String(Int(min(max(v * k, -1e9), 1e9).rounded())) }; return i(q.x) + " " + i(q.y) }
        p.applyWithBlock { e in
            let q = e.pointee.points
            switch e.pointee.type {
            case .moveToPoint: out.append("M " + n(q[0])); at = q[0]
            case .addLineToPoint: out.append("L " + n(q[0])); at = q[0]
            case .addCurveToPoint: out.append("C " + n(q[0]) + " " + n(q[1]) + " " + n(q[2])); at = q[2]
            case .addQuadCurveToPoint:
                let a = CGPoint(x: at.x + (q[0].x - at.x) * 2 / 3, y: at.y + (q[0].y - at.y) * 2 / 3), b = CGPoint(x: q[1].x + (q[0].x - q[1].x) * 2 / 3, y: q[1].y + (q[0].y - q[1].y) * 2 / 3)
                out.append("C " + n(a) + " " + n(b) + " " + n(q[1])); at = q[1]
            case .closeSubpath: out.append("Z")
            @unknown default: break
            }
        }
        return out.joined(separator: " ")
    }

    private func holder(_ ph: Element, _ s: Ground) -> Holder? {
        for a in ["orient", "sz", "hasCustomPrompt"] { _ = ph[a] }
        let type = ph["type"] ?? "obj", idx = ph["idx"] ?? "0", isTitle = Self.kind(type) == .title
        if isTitle { return s.holders.first { Self.kind($0.type) == .title } }
        if Self.kind(type) == nil { return s.holders.first { $0.type == type && $0.idx == idx } ?? s.holders.first { $0.type == type } }
        return s.holders.first { $0.idx == idx && Self.kind($0.type) != nil && Self.kind($0.type) != .title } ?? (ph.attributes["type"] == nil ? nil : s.holders.first { $0.type == type })
    }

    private func shape(_ e: Element, _ nv: Element?, _ ph: Element?, _ p: At, _ slot: Ground, _ groupFill: Paint?, isConnector: Bool) throws(Trouble) -> (Item, Frame)? {
        let c = nv?.first("cNvPr")
        if hidden(c, p) { e.skipAll(); return nil }
        let about = c.map { self.about($0, p) } ?? "", h = ph.flatMap { holder($0, slot) }, type = ph.map { $0["type"] ?? "obj" }
        let special = type.map { Self.kind($0) == nil } ?? false
        if type == "sldImg" || type == "hdr" { e.skipAll(); return nil }
        let cs = nv?.first(isConnector ? "cNvCxnSpPr" : "cNvSpPr"), isBox = cs?.isOn("txBox") ?? false
        if isConnector, cs?.first("stCxn") != nil || cs?.first("endCxn") != nil { lose("Lines that stick to shapes (they stay where they are)", p) }
        cs?.skipAll()
        nv?.first("nvPr").map { n in _ = n["userDrawn"]; _ = n["isPhoto"]; for x in n.children where ["videoFile", "audioFile", "quickTimeFile", "wavAudioFile", "audioCd"].contains(x.name) { x.isAsked(); x.skipAll(); lose("Videos and sounds", p) } }
        let pr = e.first("spPr"), x = pr?.first("xfrm")
        _ = pr?["bwMode"]
        let f = x.map(frame) ?? Frame(frame: h?.frame ?? CGRect(x: 60, y: 60, width: 300, height: 100), turn: h?.turn ?? 0, flipX: false, flipY: false)
        let preset = pr?.first("prstGeom")?.attributes["prst"], isLine = ["line", "straightConnector1"].contains(preset ?? "") || isConnector && pr?.first("custGeom") == nil && preset == nil

        // What a style of the theme says, then what the shape itself says
        var filling = h?.fill, border = h?.stroke, textColour: Colour?, textFont: String?
        if let s = e.first("style") {
            if let r = s.first("fillRef"), let n = r.int("idx") {
                var q = p
                q.phColour = colour(in: r, p); q.rels = p.palette.themeRels; q.part = p.palette.themePart
                let list = n > 1_000 ? p.palette.backs : p.palette.fills, k = n > 1_000 ? n - 1_001 : n - 1
                if list.indices.contains(k), case .fill(let g)? = try fill(list[k], q, nil) { filling = g }
            }
            if let r = s.first("lnRef"), let n = r.int("idx"), n > 0, p.palette.lines.indices.contains(n - 1) {
                var q = p
                q.phColour = colour(in: r, p)
                border = try line(p.palette.lines[n - 1], q, over: nil, isLine: isLine)
            }
            if let r = s.first("effectRef"), let n = r.int("idx"), n > 0, p.palette.effects.indices.contains(n - 1), pr?.children.contains(where: { $0.name == "effectLst" }) != true, p.palette.effects[n - 1].children.contains(where: { !$0.children.isEmpty }) { lose("Shadows and other effects", p) }
            if let r = s.first("fontRef") { textColour = colour(in: r, p); textFont = r["idx"] == "major" ? p.palette.font("+mj-lt") : r["idx"] == "minor" ? p.palette.font("+mn-lt") : nil }
            s.skipAll()
        }
        switch try fill(in: pr, p, group: groupFill) { case .fill(let g)?: filling = g; case Paint.none?: filling = nil; case nil: break }
        if let l = pr?.first("ln") { border = try line(l, p, over: border, isLine: isLine) }

        if isLine {
            var i = Item(.line, id: nextID(), at: f.frame)
            i.stroke = border; i.about = about
            pr?.skip("prstGeom")
            if let t = e.first("txBody") { if !(t.allText.isEmpty) { lose("Text on lines", p) }; t.skipAll() }
            return (i, f)
        }
        let isPlace = h?.id != nil && !special
        var i = Item(isPlace || special || isBox ? .text : .shape, id: nextID(), at: f.frame, place: isPlace ? h?.id : nil)
        i.about = about
        if let g = try geometry(pr, f.frame.size, p) { (i.form, i.adjust, i.outline) = g } else if let h { i.form = h.form; i.adjust = h.adjust; i.outline = h.outline }
        i.fill = filling; i.stroke = border
        let isBent = preset?.contains("Connector") ?? false
        if isBent { i.kind = .shape; i.fill = nil; if let l = pr?.first("ln"), l.children.contains(where: { ["headEnd", "tailEnd"].contains($0.name) && ($0.attributes["type"] ?? "none") != "none" }) { lose("The tips of bent lines", p) } }
        let body = e.first("txBody"), (b, isTurned) = box(body?.first("bodyPr"), p, over: h?.box ?? TextBox())
        i.box = b
        var mine = h?.looks ?? slot.looks
        if special, h == nil, let o = slot.other { mine = o }
        if textColour != nil || textFont != nil { mine = mine.map { var l = $0; l.colour = textColour ?? l.colour; l.font = textFont ?? l.font; return l } }
        let base = isPlace ? slot.places.first { $0.id == h?.id }?.levels ?? slot.levels : slot.levels
        i.text = text(body, p, mine, base: base)
        if !i.text.isEmpty, let r = pr?.first("custGeom")?.first("rect"), !Swift.zip(["l", "t", "r", "b"], [["0", "l"], ["0", "t"], ["r", "w"], ["b", "h"]]).allSatisfy({ a, usual in usual.contains(r.attributes[a] ?? usual[0]) }) { lose("Where the text stands in free shapes", p) }
        e.skip("txXfrm")
        if special {
            // Date, footer and number are drawn only when the slide itself has them
            if i.text.isEmpty { return nil }
            lose("The places for date, footer and number (they stay as ordinary text)", p)
        }
        if f.flipY != isTurned, !i.text.isEmpty { lose("Text standing on its head", p) }
        // An empty place shows nothing, whatever its layout would give it
        if isPlace, i.text.isEmpty, try fill(in: pr, p) == nil, pr?.first("ln") == nil { i.fill = nil; i.stroke = nil }
        if i.text.length > Limits.text { throw .damaged("A text is longer than \(Limits.text) characters. That is more than Novrin Slides opens.") }
        return (i, f)
    }

    private func picture(_ e: Element, _ nv: Element?, _ ph: Element?, _ p: At, _ slot: Ground) throws(Trouble) -> (Item, Frame)? {
        let c = nv?.first("cNvPr")
        if hidden(c, p) { e.skipAll(); return nil }
        let about = c.map { self.about($0, p) } ?? "", h = ph.flatMap { holder($0, slot) }
        nv?.skip("cNvPicPr")
        if let n = nv?.first("nvPr") {
            _ = n["userDrawn"]; _ = n["isPhoto"]
            for x in n.children where ["videoFile", "audioFile", "quickTimeFile", "wavAudioFile", "audioCd"].contains(x.name) { x.isAsked(); x.skipAll(); lose("Videos and sounds (their picture stays)", p) }
            if n.contains(":media") { n.skip("extLst"); lose("Videos and sounds (their picture stays)", p) }
        }
        e.skip("style")
        let pr = e.first("spPr"), f = pr?.first("xfrm").map(frame) ?? Frame(frame: h?.frame ?? CGRect(x: 60, y: 60, width: 300, height: 200), turn: 0, flipX: false, flipY: false), b = e.first("blipFill")
        _ = pr?["bwMode"]; _ = b?["dpi"]; _ = b?["rotWithShape"]
        b?.skip("stretch")
        if b?.first("tile") != nil { b?.skip("tile"); lose("Pictures repeated like tiles", p) }
        guard let id = try b?.first("blip").flatMap({ x throws(Trouble) in try blip(x, p) }) else { lose("Pictures that are missing in the file", p); return nil }
        var i = Item(.picture, id: nextID(), at: f.frame, place: h?.id), use = PictureUse(id)
        if let r = b?.first("srcRect") {
            func v(_ n: String) -> Double { ((r.number(n) ?? 0) / 100_000).rounded(to: 100_000) }
            use.left = v("l"); use.top = v("t"); use.right = v("r"); use.bottom = v("b")
            if use.left + use.right >= 1 || use.top + use.bottom >= 1 { use = PictureUse(id) }
        }
        i.picture = use; i.about = about
        if let g = try geometry(pr, f.frame.size, p) { (i.form, i.adjust, i.outline) = g }
        if case .fill? = try fill(in: pr, p) { lose("Colours behind pictures", p) }
        if let l = pr?.first("ln") { i.stroke = try line(l, p, over: nil, isLine: false) }
        return (i, f)
    }

    private func smartArt(_ d: Element, _ p: At, _ slot: Ground, _ f: Frame, _ rooms: [Room], _ groups: [ID], _ out: inout [Item]) throws(Trouble) {
        var drawing: String?
        if let data = d.link("dm").flatMap({ p.rels[$0]?.target }), let e = try xml(data) { e.walk { if $0.name == ":dataModelExt", let r = $0.attributes["relId"] { drawing = p.rels[r]?.target } } }
        d.skipAll()
        drawing = drawing ?? p.rels.values.first { $0.kind == "diagramDrawing" }?.target
        guard let drawing, let e = try xml(drawing), let tree = e.first("spTree") else { lose("SmartArt (not shown)", p); return }
        lose("SmartArt (it becomes ordinary shapes)", p)
        var q = p
        q.part = drawing; q.rels = try rels(drawing)
        let room = Room(out: f, inside: CGRect(origin: .zero, size: f.frame.size))
        out += try items(tree, q, slot, skippingPlaces: false, rooms: rooms + [room], groups: groups.count < Limits.groups ? groups + ["g" + nextID()] : groups)
    }

    // MARK: Tables

    static func levels(_ t: Table, _ row: Int, _ theme: (dark: Colour, light: Colour), _ free: [LevelStyle]) -> [LevelStyle] {
        guard t.look == .coloured else { return free.map { var l = $0; l.colour = Colour(.ink); l.bold = false; return l } }
        let isHead = t.hasHeader && row == 0
        return free.map { var l = $0; l.colour = isHead ? theme.light : theme.dark; l.bold = isHead; return l }
    }
    private func table(_ e: Element, _ p: At, _ slot: Ground) throws(Trouble) -> Table {
        let widths = e.first("tblGrid")?.all("gridCol").map { Self.pt($0.number("w") ?? 0) } ?? [], rows = e.all("tr"), pr = e.first("tblPr")
        guard 1...Limits.columns ~= widths.count, 1...Limits.rows ~= rows.count else { throw .damaged("A table is larger than \(Limits.rows) rows and \(Limits.columns) columns. That is more than Novrin Slides opens.") }
        e.first("tblGrid")?.skipAll()
        var t = Table(rows: rows.count, columns: widths.count, width: 100)
        t.columns = widths.map { max(1, $0) }; t.rows = rows.map { max(1, Self.pt($0.number("h") ?? 0)) }
        t.hasHeader = pr?.isOn("firstRow") ?? false; t.hasBands = pr?.isOn("bandRow") ?? false
        for a in ["firstCol", "lastCol", "lastRow", "bandCol"] where pr?.isOn(a) == true { lose("Special first or last rows and columns of tables", p) }
        if pr?.isOn("rtl") == true { lose("Writing from right to left", p) }
        switch pr?.first("tableStyleId")?.text.uppercased() ?? Self.plainTable {
        case Self.mainTable: t.look = .coloured
        case Self.lineTable: t.look = .lines
        case Self.plainTable: t.look = .none
        default: t.look = .coloured; lose("The look of tables (they get the ordinary one)", p)
        }
        if case .fill? = try fill(in: pr, p) { lose("Coloured tables", p) }
        // The two colours that tables of this look write with
        let dark = p.palette.colour("dk1") ?? Colour(.ink), light = p.palette.colour("lt1") ?? Colour(.paper)
        for (r, line) in rows.enumerated() {
            line.skip("extLst")
            let cells = line.all("tc"), base = Self.levels(t, r, (dark, light), slot.levels)
            for (k, c) in cells.enumerated() where k < widths.count {
                if (c.int("gridSpan") ?? 1) > 1 || (c.int("rowSpan") ?? 1) > 1 || c.isOn("hMerge") || c.isOn("vMerge") { lose("Joined table cells (they are apart)", p) }
                _ = c["id"]
                let body = c.first("txBody"), looks = Swift.zip(slot.looks, base).map { a, b in var l = a; l.colour = b.colour; l.bold = b.bold; return l }
                body?.skip("bodyPr")
                var cell = Table.Cell()
                cell.text = text(body, p, looks, base: base)
                if let q = c.first("tcPr") {
                    for (a, usual) in [("marL", 91_440.0), ("marR", 91_440), ("marT", 45_720), ("marB", 45_720)] { if let v = q.number(a), v != usual { lose("The margins of table cells", p) } }
                    if let a = q["anchor"], a != "t" { lose("Text in the middle or at the bottom of table cells (it moves to the top)", p) }
                    if let v = q["vert"], v != "horz" { lose("Upright text (it becomes ordinary)", p) }
                    _ = q["anchorCtr"]; _ = q["horzOverflow"]
                    switch try fill(in: q, p) { case .fill(let f)?: cell.fill = f; case Paint.none?: cell.fill = Filling(Colour(.paper, opacity: 0)); case nil: break }
                }
                t.cells[r][k] = cell
            }
        }
        return t
    }

    // MARK: Charts

    private func chart(_ name: String, _ p: At) throws(Trouble) -> Chart? {
        guard let root = try xml(name), let c = root.first("chart"), let area = c.first("plotArea") else { return nil }
        for r in try rels(name).values where !r.isOutside { used.insert(r.target.lowercased()) }
        let kinds = area.children.filter { $0.name.hasSuffix("Chart") }
        guard let k = kinds.first else { return nil }
        if kinds.count > 1 { lose("Charts of two kinds at once (only the first stays)", p) }
        let kind: Chart.Kind
        switch k.name {
        case "barChart":
            kind = .bars
            if k.first("barDir")?["val"] == "bar" { lose("Lying bars in charts (they stand)", p) }
            if let g = k.first("grouping")?["val"], g != "clustered" { lose("Bars on top of each other (they stand side by side)", p) }
        case "lineChart": kind = .line; if let g = k.first("grouping")?["val"], g != "standard" { lose("Stacked lines in charts", p) }
        case "pieChart": kind = .pie
        case "doughnutChart", "ofPieChart", "pie3DChart": kind = .pie; lose("Other kinds of charts (they become bars, lines or a pie)", p)
        case "areaChart", "area3DChart", "scatterChart", "stockChart", "radarChart", "line3DChart": kind = .line; lose("Other kinds of charts (they become bars, lines or a pie)", p)
        default: kind = .bars; lose("Other kinds of charts (they become bars, lines or a pie)", p)
        }
        func values(_ e: Element?) -> [Int: String] {
            var out: [Int: String] = [:], count = 0
            e?.walk { x in if ["strCache", "numCache", "strLit", "numLit"].contains(x.name) || x.name == "lvl" && out.isEmpty { for q in x.all("pt") { if let n = q.int("idx"), 0..<100_000 ~= n { out[n] = XML.decoded(q.first("v")?.text ?? "") } }; count = max(count, x.first("ptCount")?.int("val") ?? 0) } }
            if count > 0, count <= 100_000, out[count - 1] == nil { out[-1] = String(count) }
            return out
        }
        func list(_ v: [Int: String]) -> [String?] { let n = max((v.keys.max() ?? -1) + 1, v[-1].flatMap { Int($0) } ?? 0); return (0..<n).map { v[$0] } }
        var series: [Chart.Series] = [], labels: [String] = []
        for s in k.all("ser") {
            let l = list(values(s.first("cat") ?? s.first("xVal"))).map { $0 ?? "" }
            if l.count > labels.count { labels = l }
            series.append(Chart.Series(list(values(s.first("tx"))).first.flatMap { $0 } ?? s.first("tx")?.first("v").map { XML.decoded($0.text) } ?? "", list(values(s.first("val") ?? s.first("yVal"))).map { $0.flatMap(Double.init).flatMap { $0.isFinite ? $0 : nil } }))
        }
        guard !series.isEmpty else { return nil }
        if series.count > Limits.series || series.contains(where: { $0.values.count > Limits.values }) || labels.count > Limits.values {
            lose("Very large charts (only the first 200 values of 20 rows stay)", p)
            series = series.prefix(Limits.series).map { .init($0.name, Array($0.values.prefix(Limits.values))) }; labels = Array(labels.prefix(Limits.values))
        }
        var title = ""
        if !(c.first("autoTitleDeleted")?.isOn("val", otherwise: true) ?? false), let t = c.first("title") {
            title = XML.decoded(t.allText)
            // Without words of its own PowerPoint shows the name of the only row
            if title.isEmpty, series.count == 1 { title = series[0].name }
        }
        var out = Chart(kind, title: title, labels: labels, series: series)
        out = PptxWriter.full(out)
        // When we would write it in exactly this way, nothing is lost
        if let own = try? XML.read(Data(PptxWriter.chart(out, size: textSize).utf8)), own.signature == root.signature { return out }
        lose("The looks of charts, and the workbooks behind them (the numbers stay)", p)
        return out
    }
}

private extension RGB { var colour: Colour { Colour(self) } }
extension Element {
    /// Text wherever it stands, also outside `a:t`.
    var allText2: String { children.isEmpty ? text : children.map(\.allText2).joined() }
}
