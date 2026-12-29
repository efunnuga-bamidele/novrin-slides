import CoreGraphics
import Foundation

public typealias ID = String

/// Ten letters and digits: 3.6 × 10^15 possibilities.
public func freshID() -> ID {
    let letters = Array("abcdefghijklmnopqrstuvwxyz0123456789")
    return String((0..<10).map { _ in letters.randomElement()! })
}

public struct Deck: Equatable, Codable, Sendable {
    public var width, height: Double
    public var theme: Theme
    public var slides: [Slide]
    /// Title, author and so on, as a PowerPoint file has them.
    public var properties: [String: String] = [:]
    /// The contents of the picture files, by the start of their SHA-256. Beside the JSON, not in it.
    public var pictures: [ID: Data] = [:]

    enum CodingKeys: String, CodingKey { case width, height, theme, slides, properties }

    public init(width: Double = 960, height: Double = 540, theme: Theme? = nil, slides: [Slide] = []) {
        self.width = width; self.height = height
        self.theme = theme ?? Theme.daylight(CGSize(width: width, height: height))
        self.slides = slides
    }
    public var size: CGSize { CGSize(width: width, height: height) }
    public var bounds: CGRect { CGRect(origin: .zero, size: size) }
    public func layout(_ s: Slide) -> SlideLayout { theme.layouts.first { $0.id == s.layout } ?? theme.layouts[0] }
    public func place(_ i: Item, _ s: Slide) -> Place? { i.place.flatMap { p in layout(s).places.first { $0.id == p } } }
    /// Every picture anything shows.
    public var usedPictures: Set<ID> {
        var out = Set<ID>()
        func add(_ all: [Item]) { for i in all { if let p = i.picture?.id { out.insert(p) }; if let p = i.fill?.picture { out.insert(p) } } }
        add(theme.behind)
        if let p = theme.background.picture { out.insert(p) }
        for l in theme.layouts { add(l.behind); if let p = l.background?.picture { out.insert(p) } }
        for s in slides { add(s.items); if let p = s.background?.picture { out.insert(p) } }
        return out
    }
}

public enum Transition: String, Codable, CaseIterable, Sendable { case none, fade, push, wipe }

public struct Slide: Equatable, Codable, Identifiable, Sendable {
    public var id: ID = freshID()
    /// The id of a layout of the theme.
    public var layout: ID
    /// From back to front.
    public var items: [Item] = []
    public var notes = ""
    public var isHidden = false
    public var transition = Transition.none
    /// nil: as in the layout or theme.
    public var background: Filling?
    public init(id: ID = freshID(), layout: ID, items: [Item] = [], notes: String = "") { self.id = id; self.layout = layout; self.items = items; self.notes = notes }

    /// What the slide is called in lists: its title, or the first text on it.
    public var title: String {
        let texts = items.filter { $0.place == "title" } + items.filter { $0.place != "title" }
        for i in texts { let t = i.text.plain.split(whereSeparator: { $0.isNewline || $0 == "\u{2028}" }).first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""; if !t.isEmpty { return String(t.prefix(120)) } }
        return ""
    }
}

public enum Kind: String, Codable, CaseIterable, Sendable { case text, shape, line, picture, table, chart }

public struct Item: Equatable, Codable, Identifiable, Sendable {
    public var id: ID = freshID()
    public var kind: Kind
    /// The place of the layout it belongs to. Its text takes its looks from there.
    public var place: ID?
    public var x, y, width, height: Double
    /// Degrees, clockwise, round the middle.
    public var turn = 0.0
    public var flipX = false, flipY = false
    /// The outline of a shape, text box or picture.
    public var form = Figure.rectangle
    /// What the yellow handles change in PowerPoint; empty means the usual.
    public var adjust: [Double] = []
    /// For `form == .free`.
    public var outline: Outline?
    public var fill: Filling?
    public var stroke: Border?
    public var box = TextBox()
    public var text = RichText()
    public var picture: PictureUse?
    public var table: Table?
    public var chart: Chart?
    /// The groups it is in, the outermost first.
    public var groups: [ID] = []
    /// What a picture shows, for people who cannot see it.
    public var about = ""

    public init(_ kind: Kind, id: ID = freshID(), at r: CGRect, place: ID? = nil) {
        self.id = id; self.kind = kind; self.place = place
        x = r.minX; y = r.minY; width = r.width; height = r.height
    }
    public var frame: CGRect {
        get { CGRect(x: x, y: y, width: width, height: height) }
        set { x = newValue.origin.x; y = newValue.origin.y; width = newValue.size.width; height = newValue.size.height }
    }
    /// The upright rectangle round the turned item.
    public var bounds: CGRect {
        guard turn != 0 else { return frame }
        let a = turn * .pi / 180, w = abs(width * cos(a)) + abs(height * sin(a)), h = abs(width * sin(a)) + abs(height * cos(a))
        return CGRect(x: frame.midX - w / 2, y: frame.midY - h / 2, width: w, height: h)
    }
    public var takesText: Bool { kind == .text || kind == .shape }
    /// A place nobody has put anything in. Only the editor shows it.
    public var isEmptyPlace: Bool { place != nil && kind == .text && text.isEmpty && fill == nil && stroke == nil }
    /// The two ends of a line.
    public var ends: (CGPoint, CGPoint) {
        let a = CGPoint(x: flipX ? frame.maxX : frame.minX, y: flipY ? frame.maxY : frame.minY), b = CGPoint(x: flipX ? frame.minX : frame.maxX, y: flipY ? frame.minY : frame.maxY)
        guard turn != 0 else { return (a, b) }
        return (a.turned(turn, round: frame.middle), b.turned(turn, round: frame.middle))
    }
    public mutating func setEnds(_ a: CGPoint, _ b: CGPoint) {
        turn = 0
        frame = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
        flipX = a.x > b.x; flipY = a.y > b.y
    }
    public var name: String {
        switch kind {
        case .text: "Text"
        case .shape: form.title
        case .line: "Line"
        case .picture: "Picture"
        case .table: "Table"
        case .chart: "Chart"
        }
    }
}

public enum Figure: String, Codable, CaseIterable, Sendable {
    case rectangle, rounded, ellipse, triangle, rightTriangle, diamond, parallelogram, trapezoid, pentagon, hexagon, octagon
    case plus, star, heart, arrowRight, arrowLeft, arrowUp, arrowDown, arrowBoth, chevron, homePlate, speech, roundSpeech, ring, frame, cylinder, bracketLeft, bracketRight, moon, cloud
    /// Any outline from a PowerPoint file.
    case free

    public var title: String {
        switch self {
        case .rectangle: "Rectangle"
        case .rounded: "Rounded rectangle"
        case .ellipse: "Ellipse"
        case .triangle: "Triangle"
        case .rightTriangle: "Right triangle"
        case .diamond: "Diamond"
        case .parallelogram: "Parallelogram"
        case .trapezoid: "Trapezoid"
        case .pentagon: "Pentagon"
        case .hexagon: "Hexagon"
        case .octagon: "Octagon"
        case .plus: "Plus"
        case .star: "Star"
        case .heart: "Heart"
        case .arrowRight: "Arrow right"
        case .arrowLeft: "Arrow left"
        case .arrowUp: "Arrow up"
        case .arrowDown: "Arrow down"
        case .arrowBoth: "Arrow both ways"
        case .chevron: "Chevron"
        case .homePlate: "Step arrow"
        case .speech: "Speech bubble"
        case .roundSpeech: "Round speech bubble"
        case .ring: "Ring"
        case .frame: "Frame"
        case .cylinder: "Cylinder"
        case .bracketLeft: "Left bracket"
        case .bracketRight: "Right bracket"
        case .moon: "Moon"
        case .cloud: "Cloud"
        case .free: "Free shape"
        }
    }
    /// Offered in the app.
    public static let offered: [Figure] = [.rectangle, .rounded, .ellipse, .triangle, .diamond, .pentagon, .hexagon, .star, .heart, .arrowRight, .arrowLeft, .arrowBoth, .arrowUp, .arrowDown, .homePlate, .chevron, .speech, .roundSpeech, .plus, .ring, .cylinder, .cloud]
}

/// A path in the language of SVG with only M L C Z and whole numbers, in a box of its own size that is stretched to the item's frame.
public struct Outline: Equatable, Codable, Sendable {
    public var width, height: Double
    public var path: String
}

/// One colour, several in a row, or a picture.
public struct Filling: Equatable, Codable, Sendable {
    public struct Stop: Equatable, Codable, Sendable {
        /// 0 to 1.
        public var at: Double
        public var colour: Colour
        public init(_ at: Double, _ colour: Colour) { self.at = at; self.colour = colour }
    }
    public var stops: [Stop]
    /// Where the colours go: 0 to the right, 90 downwards.
    public var angle = 0.0
    public var picture: ID?
    public init(_ c: Colour) { stops = [Stop(0, c)] }
    public init(_ stops: [Stop], angle: Double) { self.stops = stops; self.angle = angle }
    public init(picture: ID) { stops = []; self.picture = picture }
    /// The colour, when it is only one.
    public var plain: Colour? { stops.count == 1 && picture == nil ? stops[0].colour : nil }
}

public enum Pattern: String, Codable, CaseIterable, Sendable { case solid, dashed, dotted }
public enum Tip: String, Codable, CaseIterable, Sendable { case none, arrow, open, dot }

public struct Border: Equatable, Codable, Sendable {
    public var colour: Colour
    public var width: Double
    public var pattern = Pattern.solid
    public var startTip = Tip.none, endTip = Tip.none
    public init(_ colour: Colour, _ width: Double, endTip: Tip = .none) { self.colour = colour; self.width = width; self.endTip = endTip }
}

public struct PictureUse: Equatable, Codable, Sendable {
    public var id: ID
    /// The parts cut off, 0 to 1 of the picture's size. Below 0 there is a margin.
    public var left = 0.0, top = 0.0, right = 0.0, bottom = 0.0
    public init(_ id: ID) { self.id = id }
}

public struct Table: Equatable, Codable, Sendable {
    public struct Cell: Equatable, Codable, Sendable {
        public var text = RichText()
        public var fill: Filling?
        public init(_ t: String = "") { text = RichText(t) }
    }
    public enum Look: String, Codable, CaseIterable, Sendable { case coloured, lines, none }
    /// The widths and the smallest heights.
    public var columns, rows: [Double]
    /// Row by row.
    public var cells: [[Cell]]
    public var look = Look.coloured
    public var hasHeader = true, hasBands = true
    public init(rows: Int, columns: Int, width: Double, rowHeight: Double = 34) {
        self.columns = Array(repeating: width / Double(columns), count: columns)
        self.rows = Array(repeating: rowHeight, count: rows)
        cells = Array(repeating: Array(repeating: Cell(), count: columns), count: rows)
    }
}

public struct Chart: Equatable, Codable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable { case bars, line, pie }
    public struct Series: Equatable, Codable, Sendable {
        public var name: String
        /// nil: no number there.
        public var values: [Double?]
        public init(_ name: String, _ values: [Double?]) { self.name = name; self.values = values }
    }
    public var kind: Kind
    public var title = ""
    public var labels: [String]
    public var series: [Series]
    public init(_ kind: Kind, title: String = "", labels: [String], series: [Series]) { self.kind = kind; self.title = title; self.labels = labels; self.series = series }
}

extension CGRect {
    public var middle: CGPoint { CGPoint(x: midX, y: midY) }
    func grown(_ by: CGFloat) -> CGRect { insetBy(dx: -by, dy: -by) }
    public static func around(_ all: some Sequence<CGRect>) -> CGRect { all.reduce(CGRect.null) { $0.union($1) } }
}
extension CGPoint {
    static func + (a: CGPoint, b: CGVector) -> CGPoint { CGPoint(x: a.x + b.dx, y: a.y + b.dy) }
    static func - (a: CGPoint, b: CGPoint) -> CGVector { CGVector(dx: a.x - b.x, dy: a.y - b.y) }
    public func distance(to p: CGPoint) -> CGFloat { hypot(x - p.x, y - p.y) }
    /// Clockwise, as y goes down.
    public func turned(_ degrees: Double, round m: CGPoint) -> CGPoint {
        let a = degrees * .pi / 180, dx = x - m.x, dy = y - m.y
        return CGPoint(x: m.x + dx * cos(a) - dy * sin(a), y: m.y + dx * sin(a) + dy * cos(a))
    }
}

extension Table {
    /// A new row or column looks like the one beside it. Nothing happens at the largest size.
    public mutating func insertRow(at n: Int) {
        guard rows.count < Limits.rows, 0...rows.count ~= n else { return }
        let like = min(max(0, n - 1), rows.count - 1)
        cells.insert(cells[like].map { Self.empty($0) }, at: n); rows.insert(rows[like], at: n)
    }
    public mutating func insertColumn(at n: Int) {
        guard columns.count < Limits.columns, 0...columns.count ~= n else { return }
        let like = min(max(0, n - 1), columns.count - 1), all = columns.reduce(0, +)
        for r in cells.indices { cells[r].insert(Self.empty(cells[r][like]), at: n) }
        columns.insert(columns[like], at: n)
        // The table keeps its width
        let k = all / columns.reduce(0, +)
        columns = columns.map { max(8, $0 * k) }
    }
    public mutating func removeRow(_ n: Int) { guard rows.count > 1, rows.indices.contains(n) else { return }; rows.remove(at: n); cells.remove(at: n) }
    public mutating func removeColumn(_ n: Int) { guard columns.count > 1, columns.indices.contains(n) else { return }; columns.remove(at: n); for r in cells.indices { cells[r].remove(at: n) } }
    private static func empty(_ c: Cell) -> Cell { var new = Cell(); new.fill = c.fill; new.text.paragraphs[0].style = c.text.paragraphs[0].style; return new }
}
