import Foundation

/// An element of an XML part. Remembers what was asked for, so that the rest can be named to the user.
final class Element {
    let name: String
    var attributes: [String: String]
    var children: [Element] = []
    var text = ""
    private var asked = Set<String>()
    private(set) var isKnown = false
    func isAsked() { isKnown = true }

    init(_ name: String, _ attributes: [String: String]) { self.name = name; self.attributes = attributes }

    subscript(_ a: String) -> String? { asked.insert(a); return attributes[a] }
    /// `r:id`, `r:embed` and so on, whatever the prefix is.
    func link(_ name: String = "id") -> String? { guard let k = attributes.keys.first(where: { $0.hasSuffix(":" + name) }) else { return nil }; return self[k] }
    func isOn(_ a: String, otherwise: Bool = false) -> Bool { self[a].map { $0 == "1" || $0 == "true" || $0 == "on" } ?? otherwise }
    func number(_ a: String) -> Double? { self[a].flatMap(XML.number) }
    /// None that is so large that reckoning with it could overflow.
    func int(_ a: String) -> Int? { self[a].flatMap { Int($0) }.flatMap { -1_000_000_000_000...1_000_000_000_000 ~= $0 ? $0 : nil } }

    func first(_ n: String) -> Element? { let e = children.first { $0.name == n }; e?.isKnown = true; return e }
    func all(_ n: String) -> [Element] { let e = children.filter { $0.name == n }; for x in e { x.isKnown = true }; return e }
    /// These may go without a word.
    func skip(_ names: String...) { for n in names { asked.insert(n); for e in children where e.name == n { e.isKnown = true; e.skipAll() } } }
    func skipAll() { asked.formUnion(attributes.keys); for e in children { e.isKnown = true; e.skipAll() } }

    /// Everything nobody asked for: elements, and attributes as `element@attribute`.
    func rest(_ body: (Element, String?) -> Void) {
        for a in attributes.keys where !asked.contains(a) && !XML.isHarmless(a) { body(self, a) }
        for e in children { if e.isKnown { e.rest(body) } else { body(e, nil) } }
    }
    /// This element and all in it.
    func walk(_ body: (Element) -> Void) { body(self); for e in children { e.walk(body) } }
    func contains(_ n: String) -> Bool { name == n || children.contains { $0.contains(n) } }
    var allText: String { name == "t" ? text : children.map(\.allText).joined() }
    /// For comparing two trees, without the values that are kept beside a reference.
    var signature: String {
        if name == "strCache" || name == "numCache" { return "" }
        return "<" + (name == "numRef" ? "strRef" : name) + attributes.filter { !XML.isHarmless($0.key) }.sorted { $0.key < $1.key }.map { " \($0.key)=\($0.value)" }.joined() + ">" + (children.isEmpty ? text : "") + children.map(\.signature).joined() + "</>"
    }
}

/// Reads the XML parts with Foundation's parser, with nothing from outside and no entities.
enum XML {
    private static let known: Set<String> = [
        "http://schemas.openxmlformats.org/presentationml/2006/main", "http://purl.oclc.org/ooxml/presentationml/main",
        "http://schemas.openxmlformats.org/drawingml/2006/main", "http://purl.oclc.org/ooxml/drawingml/main",
        "http://schemas.openxmlformats.org/drawingml/2006/chart", "http://purl.oclc.org/ooxml/drawingml/chart",
        "http://schemas.openxmlformats.org/drawingml/2006/table", "http://schemas.openxmlformats.org/markup-compatibility/2006",
        "http://schemas.openxmlformats.org/package/2006/relationships", "http://schemas.openxmlformats.org/package/2006/content-types",
        "http://schemas.openxmlformats.org/package/2006/metadata/core-properties", "http://purl.org/dc/elements/1.1/", "http://purl.org/dc/terms/",
        "http://schemas.microsoft.com/office/drawing/2008/diagram",
    ]
    /// Also as the strict kind of the standard writes them: `75%` is 75000, and a length may have a unit, which becomes EMU.
    static func number(_ s: String) -> Double? {
        let units: [(String, Double)] = [("%", 1_000), ("in", 914_400), ("cm", 360_000), ("mm", 36_000), ("pt", 12_700), ("pc", 152_400), ("pi", 152_400)]
        let u = s.last?.isNumber == true ? nil : units.first { s.hasSuffix($0.0) }
        guard let v = Double(u.map { s.dropLast($0.0.count) } ?? s[...]).map({ u == nil ? $0 : ($0 * u!.1).rounded(to: 1_000) }), v.isFinite else { return nil }
        return v
    }
    static func isHarmless(_ a: String) -> Bool { a.hasPrefix("xmlns") || a == "mc:Ignorable" || a == "xml:space" || a == "id" }

    static func read(_ data: Data) throws(Trouble) -> Element {
        // Entities can make a few bytes into gigabytes, or read other files. PowerPoint never writes them.
        guard data.range(of: Data("<!DOCTYPE".utf8)) == nil, data.range(of: Data("<!ENTITY".utf8)) == nil else { throw .damaged("The file has something in it that no presentation has (a document type). It was not opened.") }
        let head = String(decoding: data.prefix(200), as: UTF8.self)
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) || data.prefix(4).contains(0) { throw odd }
        if let r = head.range(of: "encoding=[\"'][^\"']*[\"']", options: .regularExpression), head.hasPrefix("<?xml") || head.hasPrefix("\u{FEFF}<?xml"), r.lowerBound < head.range(of: "?>")?.lowerBound ?? head.endIndex {
            let e = head[r].dropFirst(10).dropLast().lowercased()
            guard ["utf-8", "utf8", "us-ascii"].contains(e) else { throw odd }
        }
        let d = Delegate(), p = XMLParser(data: data)
        p.shouldResolveExternalEntities = false
        p.delegate = d
        let isFine = p.parse()
        if let t = d.trouble { throw t }
        guard isFine, let root = d.root else { throw .damaged("The file is damaged or not complete. It was not changed.") }
        return root
    }
    private static let odd = Trouble.damaged("The file is written with letters in a way that Novrin Slides does not know (not UTF-8).")

    private final class Delegate: NSObject, XMLParserDelegate {
        var root: Element?, stack: [Element] = [], trouble: Trouble?
        var text = "", depth = 0, count = 0
        /// What the prefixes mean, by the depth where they were declared.
        var scopes: [(depth: Int, map: [String: Bool])] = [(0, [:])]

        /// Elements of languages that are not known get a colon in front.
        func name(_ q: String) -> String {
            let map = scopes[scopes.count - 1].map
            guard let c = q.utf8.firstIndex(of: 58) else { return map[""] == false ? ":" + q : q }
            let n = String(q[q.index(after: c)...])
            return map[String(q[..<c])] == true ? n : ":" + n
        }
        func stop(_ p: XMLParser, _ t: Trouble) { if trouble == nil { trouble = t }; p.abortParsing() }

        func parser(_ p: XMLParser, didStartElement q: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String]) {
            depth += 1; count += 1
            if depth > 200 || count > 3_000_000 { stop(p, .damaged("The file is damaged, or far larger than any presentation. It was not changed.")); return }
            var map = scopes[scopes.count - 1].map, isNew = false
            for (k, v) in a where k.hasPrefix("xmlns") { map[k == "xmlns" ? "" : String(k.dropFirst(6))] = XML.known.contains(v); isNew = true }
            if isNew { scopes.append((depth, map)) }
            let e = Element(name(q), a)
            if let up = stack.last { up.children.append(e) } else { root = e }
            stack.append(e)
            text = ""
        }
        func parser(_ p: XMLParser, foundCharacters s: String) { text += s }
        func parser(_ p: XMLParser, foundCDATA d: Data) { text += String(decoding: d, as: UTF8.self) }
        func parser(_ p: XMLParser, didEndElement q: String, namespaceURI: String?, qualifiedName: String?) {
            if stack.last?.children.isEmpty == true { stack.last?.text = text }
            if !stack.isEmpty { stack.removeLast() }
            text = ""
            if scopes[scopes.count - 1].depth == depth { scopes.removeLast() }
            depth -= 1
        }
    }

    // MARK: Texts

    /// `_x000D_` stands for a sign that XML cannot have.
    static func decoded(_ s: String) -> String {
        guard s.utf8.contains(95), s.contains("_x") else { return s }
        let u = Array(s.utf16)
        var out: [UInt16] = [], n = 0
        func hex(_ c: UInt16) -> UInt16? { switch c { case 48...57: c - 48; case 65...70: c - 55; case 97...102: c - 87; default: nil } }
        while n < u.count {
            if u[n] == 95, n + 6 < u.count, u[n + 1] == 120, u[n + 6] == 95, let a = hex(u[n + 2]), let b = hex(u[n + 3]), let c = hex(u[n + 4]), let d = hex(u[n + 5]) { out.append(a << 12 | b << 8 | c << 4 | d); n += 7 } else { out.append(u[n]); n += 1 }
        }
        return String(decoding: out, as: UTF16.self)
    }
    static func escaped(_ s: String) -> String { var o: [UInt8] = []; write(s, &o); return String(decoding: o, as: UTF8.self) }
    static func write(_ s: String, _ out: inout [UInt8]) {
        let u = Array(s.utf8)
        for (n, b) in u.enumerated() {
            switch b {
            case 38: out += Array("&amp;".utf8)
            case 60: out += Array("&lt;".utf8)
            case 62: out += Array("&gt;".utf8)
            case 34: out += Array("&quot;".utf8)
            case 9: out += Array("&#9;".utf8)
            case 10: out += Array("&#10;".utf8)
            case 0..<32: out += Array(("_x00" + (b < 16 ? "0" : "") + String(b, radix: 16, uppercase: true) + "_").utf8)
            // A text that looks like such a sign is not one
            case 95 where n + 6 < u.count && u[n + 1] == 120 && u[n + 6] == 95 && u[n + 2...n + 5].allSatisfy({ 48...57 ~= $0 || 65...70 ~= $0 || 97...102 ~= $0 }): out += Array("_x005F_".utf8)
            // U+FFFE and U+FFFF
            case 0xEF where n + 2 < u.count && u[n + 1] == 0xBF && u[n + 2] >= 0xBE: out += Array((u[n + 2] == 0xBE ? "_xFFFE_" : "_xFFFF_").utf8)
            case 0xBF where n > 0 && u[n - 1] == 0xEF && n + 1 < u.count && u[n + 1] >= 0xBE: break
            case 0xBE...0xBF where n > 1 && u[n - 1] == 0xBF && u[n - 2] == 0xEF: break
            default: out.append(b)
            }
        }
    }
}
