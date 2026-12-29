import Foundation

/// What went wrong with a file, in words for the user.
public enum Trouble: Error, Equatable, Sendable {
    case damaged(String)
    /// Made by a newer version of the app.
    case newer(Int)
    /// Somebody else wrote into the file since we read it.
    case changed
    /// The file is not where it was.
    case missing
    /// Something has this name already.
    case taken
    /// macOS said no, or we do. The text is the reason.
    case refused(String)

    public var text: String {
        switch self {
        case .damaged(let what): what
        case .newer(let v): "The file was made by a newer Novrin Slides (file format \(v), this app knows up to \(FileFormat.version)). It was not changed. Update the app to open it."
        case .changed: "Another program changed the file."
        case .missing: "The file is not there any more."
        case .taken: "There is a file with this name already."
        case .refused(let why): why
        }
    }
}

public enum Limits {
    static let place = 100_000.0, size = 0.0...100_000.0, lineWidth = 0.0...1_000.0, textSize = 1.0...400.0, slide = 72.0...4_032.0
    public static let slides = 1_000, items = 2_000, bytes = 500 << 20, part = 64 << 20, layouts = 300, groups = 20
    /// Of one text, counted as macOS does (UTF-16).
    public static let text = 20_000, notes = 100_000
    public static let rows = 100, columns = 50, values = 200, series = 20
}

/// Something in a PowerPoint file that Slides does not know.
public struct Loss: Equatable, Hashable, Sendable {
    public var what: String
    /// Counted from 1; empty when it belongs to the whole file.
    public var slides: [Int]
    public init(_ what: String, _ slides: [Int] = []) { self.what = what; self.slides = slides }
    public var text: String {
        guard !slides.isEmpty else { return what }
        var parts: [String] = [], n = 0
        while n < slides.count {
            var m = n
            while m + 1 < slides.count, slides[m + 1] == slides[m] + 1 { m += 1 }
            parts.append(m > n + 1 ? "\(slides[n])–\(slides[m])" : slides[n...m].map(String.init).joined(separator: ", "))
            n = m + 1
        }
        return "\(what) (\(slides.count == 1 ? "slide" : "slides") \(parts.joined(separator: ", ")))"
    }
}

/// A file that was read, of either kind.
public struct Opened: Sendable {
    public enum Kind: Sendable { case own, powerPoint, powerPointWithMacros }
    public var deck: Deck
    public var kind: Kind
    /// False when a file of ours holds something this version would lose by saving.
    public var isWhole = true
    /// What of a PowerPoint file is not in `deck`.
    public var losses: [Loss] = []
    /// What is kept but cannot be shown.
    public var hints: [String] = []

    /// By what is in it, not by its name.
    public static func read(_ data: Data) throws(Trouble) -> Opened {
        guard !data.isEmpty else { throw .damaged("The file is empty.") }
        // Old PowerPoint files, and new ones with a password
        if data.starts(with: [0xD0, 0xCF, 0x11, 0xE0]) { throw .damaged("This is a presentation of the old PowerPoint format (.ppt), or one with a password. Save it as .pptx in PowerPoint first.") }
        let zip = try Zip(data)
        if zip.has(FileFormat.part) { return try FileFormat.decode(zip) }
        if zip.has("[Content_Types].xml") { return try PptxReader.read(zip) }
        throw .damaged("This is not a presentation.")
    }
}

/// Our own file, version 1. Described in docs/design.md.
public enum FileFormat {
    public static let name = "novrin-slides", version = 1, ending = "novrinslides"
    static let part = "presentation.json"

    private struct Head: Decodable { let format: String?; let version: Int? }
    private struct Body: Codable { var format = FileFormat.name, version = FileFormat.version; let deck: Deck }

    /// Writes and reads back. Throws when it would not read as the same presentation.
    public static func encode(_ d: Deck) throws(Trouble) -> Data {
        let deck = d.inOrder(), e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let json: Data
        do { json = try e.encode(Body(deck: deck)) } catch { throw .refused("The presentation could not be turned into a file: \(error.localizedDescription)") }
        guard json.count <= Limits.part else { throw .refused("The presentation has more in it than fits into a file.") }
        let data = try Zip.write([(part, json)] + deck.pictures.sorted { $0.key < $1.key }.map { ("pictures/" + $0.key, $0.value) })
        guard data.count <= Limits.bytes else { throw .refused("The file would be larger than 500 MB. Nothing was saved. Use smaller pictures.") }
        let back: Opened
        do { back = try decode(Zip(data)) } catch { throw .refused("The presentation cannot be written so that it can be read again. Nothing was changed. (\(error.text))") }
        guard back.isWhole, back.deck == deck else { throw .refused("The presentation cannot be written so that it can be read again. Nothing was changed.") }
        return data
    }

    static func decode(_ z: Zip) throws(Trouble) -> Opened {
        var zip = z
        guard let json = try zip.read(part) else { throw .damaged("This is not a presentation.") }
        guard json.count <= Limits.part else { throw .damaged("The file has more in it than Novrin Slides opens.") }
        let d = JSONDecoder(), head: Head
        do { head = try d.decode(Head.self, from: json) } catch { throw bad(reason(error)) }
        guard head.format == name, let v = head.version, v >= 1 else { throw .damaged("This is not a presentation of Novrin Slides.") }
        guard v <= version else { throw .newer(v) }
        var deck: Deck
        do { deck = try d.decode(Body.self, from: json).deck } catch { throw bad(reason(error)) }
        for id in deck.usedPictures.sorted() {
            guard let p = try zip.read("pictures/" + id) else { throw bad("A picture is missing.") }
            guard Pictures.id(p) == id else { throw bad("A picture is not what it was.") }
            deck.pictures[id] = p
        }
        do { try check(deck) } catch { throw bad(error.text) }
        let isWhole = !hasStrangers(json, deck) && zip.names.count == deck.pictures.count + 1
        return Opened(deck: deck, kind: .own, isWhole: isWhole)
    }
    private static func bad(_ why: String) -> Trouble { .damaged("The file is damaged. It was not changed. \(why)") }

    private static func reason(_ error: any Error) -> String {
        func place(_ path: [any CodingKey]) -> String {
            let parts = path.map { $0.intValue.map { "\($0 + 1)" } ?? $0.stringValue }
            return parts.isEmpty ? "" : " (at \(parts.joined(separator: " ")))"
        }
        switch error {
        case DecodingError.keyNotFound(let key, let c): return "“\(key.stringValue)” is missing\(place(c.codingPath))."
        case DecodingError.typeMismatch(_, let c), DecodingError.valueNotFound(_, let c): return "Something has the wrong form\(place(c.codingPath))."
        case DecodingError.dataCorrupted(let c): return c.codingPath.isEmpty ? "The text breaks off or is not JSON." : "Something is not known\(place(c.codingPath))."
        default: return error.localizedDescription
        }
    }

    /// Whether the file has fields that this version does not know, and would drop when saving: everything in it must come out again.
    private static func hasStrangers(_ json: Data, _ deck: Deck) -> Bool {
        guard let again = try? JSONEncoder().encode(Body(deck: deck)), let a = try? JSONSerialization.jsonObject(with: json), let b = try? JSONSerialization.jsonObject(with: again) else { return true }
        func isIn(_ a: Any, _ b: Any?) -> Bool {
            if a is NSNull { return true }
            guard let b else { return false }
            if let a = a as? [String: Any] { guard let b = b as? [String: Any] else { return false }; return a.allSatisfy { isIn($0.value, b[$0.key]) } }
            if let a = a as? [Any] { guard let b = b as? [Any], a.count == b.count else { return false }; return zip(a, b).allSatisfy { isIn($0, $1) } }
            return true
        }
        return !isIn(a, b)
    }

    // MARK: Checking

    static func check(_ d: Deck) throws(Trouble) {
        func no(_ why: String) -> Trouble { .damaged(why) }
        func ok(_ v: Double, _ r: ClosedRange<Double>) -> Bool { v.isFinite && r ~= v }
        let anywhere = -Limits.place...Limits.place
        guard ok(d.width, Limits.slide), ok(d.height, Limits.slide) else { throw no("The slides have an impossible size.") }
        guard 1...Limits.slides ~= d.slides.count else { throw no("It has \(d.slides.count) slides; 1 to \(Limits.slides) are possible.") }

        func fill(_ f: Filling?) -> Bool {
            guard let f else { return true }
            return (f.picture != nil ? f.stops.isEmpty : 1...20 ~= f.stops.count) && f.stops.allSatisfy { ok($0.at, 0...1) } && ok(f.angle, -360...360)
        }
        func text(_ t: RichText) -> Bool {
            !t.paragraphs.isEmpty && t.length <= Limits.text && t.paragraphs.allSatisfy { p in
                0...4 ~= p.style.level && [p.style.indent, p.style.hang, p.style.before, p.style.after].allSatisfy { $0.map { ok($0, anywhere) } ?? true } && (p.style.spacing.map { ok($0, 0.1...10) } ?? true)
                    && p.runs.allSatisfy { r in !r.text.contains { $0.isNewline && $0 != "\u{2028}" } && (r.style.size.map { ok($0, Limits.textSize) } ?? true) }
            }
        }
        func box(_ b: TextBox) -> Bool { [b.left, b.right, b.top, b.bottom].allSatisfy { ok($0, anywhere) } }
        func levels(_ l: [LevelStyle]) -> Bool { l.count == 5 && l.allSatisfy { ok($0.size, Limits.textSize) && ok($0.indent, anywhere) && ok($0.hang, anywhere) && ok($0.before, anywhere) && ok($0.after, anywhere) && ok($0.spacing, 0.1...10) } }
        func items(_ all: [Item], _ place: String, _ l: SlideLayout?) throws(Trouble) {
            guard all.count <= Limits.items else { throw no("\(place): more than \(Limits.items) things.") }
            var used = Set<ID>()
            for i in all {
                let at = "\(place), \(i.name.lowercased())"
                guard !i.id.isEmpty else { throw no("\(at): it has no id.") }
                if l != nil { guard used.insert(i.id).inserted else { throw no("\(at): the id “\(i.id)” is used twice.") } }
                guard ok(i.x, anywhere), ok(i.y, anywhere), ok(i.width, Limits.size), ok(i.height, Limits.size), ok(i.turn, -360...360) else { throw no("\(at): an impossible place or size.") }
                guard i.adjust.count <= 8, i.adjust.allSatisfy({ ok($0, -1_000...1_000) }), i.groups.count <= Limits.groups else { throw no("\(at): an impossible form.") }
                guard fill(i.fill), i.stroke.map({ ok($0.width, Limits.lineWidth) }) ?? true, box(i.box) else { throw no("\(at): an impossible look.") }
                guard text(i.text) else { throw no("\(at): an impossible text, or one longer than \(Limits.text) characters.") }
                if let p = i.place { guard l?.places.contains(where: { $0.id == p }) == true, used.insert("place " + p).inserted else { throw no("\(at): the place “\(p)” is not there or used twice.") } }
                if let o = i.outline { guard i.form == .free, ok(o.width, 0...1e9), ok(o.height, 0...1e9), Forms.parse(o) != nil else { throw no("\(at): an impossible outline.") } }
                if let p = i.picture { guard [p.left, p.right, p.top, p.bottom].allSatisfy({ ok($0, -100...1) }), p.left + p.right < 1, p.top + p.bottom < 1 else { throw no("\(at): an impossible part of the picture.") } }
                guard (i.kind == .picture) == (i.picture != nil), (i.kind == .table) == (i.table != nil), (i.kind == .chart) == (i.chart != nil), (i.form == .free) == (i.outline != nil) else { throw no("\(at): its contents are missing or not its own.") }
                if let t = i.table {
                    guard 1...Limits.rows ~= t.rows.count, 1...Limits.columns ~= t.columns.count, t.cells.count == t.rows.count, t.cells.allSatisfy({ $0.count == t.columns.count }) else { throw no("\(at): rows and columns do not fit.") }
                    guard (t.rows + t.columns).allSatisfy({ ok($0, Limits.size) }), t.cells.allSatisfy({ $0.allSatisfy { text($0.text) && fill($0.fill) } }) else { throw no("\(at): something impossible in it.") }
                }
                if let c = i.chart {
                    guard c.labels.count <= Limits.values, 1...Limits.series ~= c.series.count, c.series.allSatisfy({ $0.values.count <= Limits.values && $0.values.allSatisfy { $0?.isFinite ?? true } }) else { throw no("\(at): something impossible in it.") }
                }
            }
        }
        let t = d.theme
        guard t.colours.count == Slot.allCases.count, levels(t.free), fill(t.background) else { throw no("The theme is not complete.") }
        guard 1...Limits.layouts ~= t.layouts.count, Set(t.layouts.map(\.id)).count == t.layouts.count else { throw no("The layouts are not complete.") }
        try items(t.behind, "Theme", nil)
        for l in t.layouts {
            guard Set(l.places.map(\.id)).count == l.places.count, l.places.count <= 100, fill(l.background), l.places.allSatisfy({ levels($0.levels) && box($0.box) && ok($0.x, anywhere) && ok($0.y, anywhere) && ok($0.width, Limits.size) && ok($0.height, Limits.size) }) else { throw no("Layout “\(l.name)” is not complete.") }
            try items(l.behind, "Layout “\(l.name)”", nil)
        }
        guard Set(d.slides.map(\.id)).count == d.slides.count, !d.slides.contains(where: \.id.isEmpty) else { throw no("Two slides have the same id.") }
        for (n, s) in d.slides.enumerated() {
            guard let l = t.layouts.first(where: { $0.id == s.layout }) else { throw no("Slide \(n + 1): its layout is not there.") }
            guard fill(s.background), s.notes.utf16.count <= Limits.notes else { throw no("Slide \(n + 1): an impossible background or notes.") }
            try items(s.items, "Slide \(n + 1)", l)
        }
    }
}

extension String {
    /// Without signs that no file can hold. `breaks` says what becomes of line breaks.
    func clean(breaks: String) -> String {
        guard unicodeScalars.contains(where: { $0.value < 32 || $0.value == 0x85 || $0.value == 0x2029 || $0.value == 0xFFFE || $0.value == 0xFFFF || $0.value == 0xFFFC || $0.value == 0xFEFF || breaks != "\u{2028}" && $0.value == 0x2028 }) else { return self }
        var out = "", wasReturn = false
        for u in unicodeScalars {
            switch u.value {
            case 9: out.unicodeScalars.append(u)
            case 10 where wasReturn: break
            case 10, 11, 12, 13, 0x85, 0x2028, 0x2029: out += breaks
            case 0..<32, 0xFEFF, 0xFFFC, 0xFFFE, 0xFFFF: break
            default: out.unicodeScalars.append(u)
            }
            wasReturn = u.value == 13
        }
        return out
    }
}

extension Double {
    func rounded(to places: Double) -> Double { let v = (self * places).rounded() / places; return v == 0 ? 0 : v }
}

extension Deck {
    /// Brought within the limits and rounded, so that what is written can always be read, in both kinds of files.
    public func inOrder() -> Deck {
        func r(_ v: Double, _ range: ClosedRange<Double> = -Limits.place...Limits.place, _ places: Double = 100) -> Double {
            guard v.isFinite else { return min(max(0, range.lowerBound), range.upperBound) }
            return min(max(v.rounded(to: places), range.lowerBound), range.upperBound)
        }
        func text(_ t: RichText) -> RichText {
            var t = t
            for p in t.paragraphs.indices {
                var s = t.paragraphs[p].style
                s.level = min(max(s.level, 0), 4)
                s.indent = s.indent.map { r($0, 0...4_000) }; s.hang = s.hang.map { r($0, -4_000...4_000) }; s.before = s.before.map { r($0, 0...1_500) }; s.after = s.after.map { r($0, 0...1_500) }; s.spacing = s.spacing.map { r($0, 0.1...10) }
                s.bullet = s.bullet.map { String($0.clean(breaks: "").prefix(1)) }.flatMap { $0.isEmpty ? nil : $0 }
                t.paragraphs[p].style = s
                for n in t.paragraphs[p].runs.indices {
                    t.paragraphs[p].runs[n].text = t.paragraphs[p].runs[n].text.clean(breaks: "\u{2028}")
                    t.paragraphs[p].runs[n].style.size = t.paragraphs[p].runs[n].style.size.map { r($0, Limits.textSize) }
                    t.paragraphs[p].runs[n].style.link = t.paragraphs[p].runs[n].style.link.map { $0.clean(breaks: "").replacingOccurrences(of: " ", with: "%20") }.flatMap { $0.isEmpty ? nil : $0 }
                }
            }
            return t.joined()
        }
        func fill(_ f: Filling?) -> Filling? {
            guard var f else { return nil }
            for n in f.stops.indices { f.stops[n].at = r(f.stops[n].at, 0...1, 100_000) }
            f.angle = f.stops.count > 1 ? r(f.angle.truncatingRemainder(dividingBy: 360), -360...360) : 0
            if f.angle < 0 { f.angle = r(f.angle + 360, 0...360) }
            if f.angle == 360 { f.angle = 0 }
            return f
        }
        func box(_ b: TextBox) -> TextBox { var b = b; b.left = r(b.left); b.right = r(b.right); b.top = r(b.top); b.bottom = r(b.bottom); return b }
        func item(_ i: Item) -> Item {
            var i = i
            i.x = r(i.x); i.y = r(i.y); i.width = r(i.width, Limits.size); i.height = r(i.height, Limits.size)
            i.turn = r(i.turn.truncatingRemainder(dividingBy: 360), -360...360)
            if i.turn < 0 { i.turn = r(i.turn + 360, 0...360) }
            if i.turn == 360 { i.turn = 0 }
            i.adjust = i.adjust.prefix(8).map { r($0, -1_000...1_000, 100_000) }
            i.fill = fill(i.fill); if let w = i.stroke?.width { i.stroke?.width = r(w, Limits.lineWidth) }
            if let o = i.outline, let p = Forms.parse(o) { i.outline!.path = PptxReader.words(p, 1) }
            i.box = box(i.box); i.text = text(i.text); i.about = i.about.clean(breaks: " ")
            if var p = i.picture {
                p.left = r(p.left, -100...1, 100_000); p.right = r(p.right, -100...1, 100_000); p.top = r(p.top, -100...1, 100_000); p.bottom = r(p.bottom, -100...1, 100_000)
                if p.left + p.right >= 1 { p.left = 0; p.right = 0 }
                if p.top + p.bottom >= 1 { p.top = 0; p.bottom = 0 }
                i.picture = p
            }
            if var t = i.table {
                t.columns = t.columns.map { r($0, 1...Limits.size.upperBound) }; t.rows = t.rows.map { r($0, 1...Limits.size.upperBound) }
                for a in t.cells.indices { for b in t.cells[a].indices { t.cells[a][b].text = text(t.cells[a][b].text); t.cells[a][b].fill = fill(t.cells[a][b].fill) } }
                i.table = t
                i.width = r(t.columns.reduce(0, +)); i.height = r(t.rows.reduce(0, +)); i.turn = 0
            }
            if var c = i.chart {
                c.title = c.title.clean(breaks: " "); c.labels = c.labels.map { $0.clean(breaks: " ") }
                for n in c.series.indices { c.series[n].name = c.series[n].name.clean(breaks: " "); c.series[n].values = c.series[n].values.map { $0.flatMap { $0.isFinite ? $0 : nil } } }
                i.chart = c; i.turn = 0
            }
            return i
        }
        func levels(_ l: [LevelStyle]) -> [LevelStyle] {
            l.map { var l = $0; l.size = r(l.size, Limits.textSize); l.indent = r(l.indent, 0...4_000); l.hang = r(l.hang, -4_000...4_000); l.before = r(l.before, 0...1_500); l.after = r(l.after, 0...1_500); l.spacing = r(l.spacing, 0.1...10); return l }
        }
        var d = self
        d.width = r(d.width, Limits.slide); d.height = r(d.height, Limits.slide)
        d.properties = d.properties.mapValues { $0.clean(breaks: " ") }.filter { !$0.value.isEmpty }
        d.theme.name = d.theme.name.clean(breaks: " ")
        d.theme.background = fill(d.theme.background)!; d.theme.free = levels(d.theme.free); d.theme.behind = Self.gathered(d.theme.behind.map(item))
        for n in d.theme.layouts.indices {
            var l = d.theme.layouts[n]
            l.name = l.name.clean(breaks: " ")
            l.background = fill(l.background); l.behind = Self.gathered(l.behind.map(item))
            for k in l.places.indices {
                var p = l.places[k]
                p.x = r(p.x); p.y = r(p.y); p.width = r(p.width, Limits.size); p.height = r(p.height, Limits.size); p.box = box(p.box); p.levels = levels(p.levels)
                l.places[k] = p
            }
            d.theme.layouts[n] = l
        }
        if d.slides.isEmpty { d.slides = [Self.newSlide(d.theme.layout(.title))] }
        var ids = Set<ID>()
        for n in d.slides.indices {
            var s = d.slides[n]
            if s.id.isEmpty || ids.contains(s.id) { s.id = freshID() }
            ids.insert(s.id)
            let l = d.layout(s)
            s.layout = l.id; s.background = fill(s.background); s.notes = s.notes.clean(breaks: "\n")
            var used = Set<ID>()
            s.items = Self.gathered(s.items.map { i in
                var i = item(i)
                if let id = i.place {
                    let p = l.places.first { $0.id == id }
                    if p == nil || !used.insert(id).inserted { i.place = nil }
                    // The second thing in a place becomes free, and says itself what the place said
                    if let p, i.place == nil, i.takesText { i.text = i.text.kept(p.levels, over: d.theme.free) }
                }
                return i
            })
            d.slides[n] = s
        }
        let here = d.usedPictures
        d.pictures = d.pictures.filter { here.contains($0.key) }
        return d
    }

    /// Things of one group directly above each other, where the uppermost of them is. A group of one is none.
    static func gathered(_ items: [Item], _ depth: Int = 0) -> [Item] {
        guard items.contains(where: { $0.groups.count > depth }) else { return items }
        guard depth < Limits.groups else { return items.map { var i = $0; i.groups = Array(i.groups.prefix(depth)); return i } }
        var last: [ID: Int] = [:], members: [ID: [Item]] = [:], out: [Item] = []
        for (n, i) in items.enumerated() where i.groups.count > depth { last[i.groups[depth]] = n; members[i.groups[depth], default: []].append(i) }
        for (n, i) in items.enumerated() {
            guard i.groups.count > depth else { out.append(i); continue }
            let g = i.groups[depth], all = members[g]!
            guard last[g] == n else { continue }
            if all.count == 1 { var i = i; i.groups = Array(i.groups.prefix(depth)); out.append(i) } else { out += gathered(all, depth + 1) }
        }
        return out
    }
}
