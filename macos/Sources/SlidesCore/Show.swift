/// Where a presentation is, and what each key does. The window only follows.
public struct Show: Equatable, Sendable {
    public enum Key: Equatable, Sendable { case next, back, first, last, digit(Int), enter, black, white, escape }
    public enum Screen: Equatable, Sendable {
        /// The number of a slide of the presentation, from 0.
        case slide(Int)
        case black, white
        /// After the last slide.
        case end
    }

    /// The numbers of the slides that are shown.
    public let slides: [Int]
    /// Where in `slides`; the count means after the last one.
    public private(set) var at: Int
    private var cover: Screen?
    private var typed = 0
    public private(set) var isOver = false

    /// Hidden slides are left out, except the one it starts with.
    public init(_ hidden: [Bool], from start: Int = 0) {
        let start = min(max(0, start), max(0, hidden.count - 1))
        slides = hidden.indices.filter { !hidden[$0] || $0 == start && start > 0 }
        at = slides.firstIndex { $0 >= start } ?? 0
        // All are hidden: nothing to show
        if slides.isEmpty { isOver = true }
    }
    public var screen: Screen { cover ?? (at < slides.count ? .slide(slides[at]) : .end) }
    /// The slide that is there or would be there without the black.
    public var current: Int? { at < slides.count ? slides[at] : nil }
    public var next: Int? { at + 1 < slides.count ? slides[at + 1] : nil }

    public mutating func press(_ k: Key) {
        guard !isOver else { return }
        if k == .escape { isOver = true; return }
        if case .digit(let d) = k { typed = min(typed * 10 + d, 1_000_000); return }
        let number = typed
        typed = 0
        // Any other key only takes the black away
        if cover != nil, ![.black, .white].contains(k), k != .enter || number == 0 { cover = nil; return }
        switch k {
        case .enter where number > 0:
            // The number as it stands in the list; a hidden one goes to the next that is shown
            cover = nil
            at = slides.firstIndex { $0 >= number - 1 } ?? slides.count - 1
        case .next, .enter: if at >= slides.count { isOver = true } else { at += 1 }
        case .back: at = max(0, at - 1)
        case .first: at = 0
        case .last: at = slides.count - 1
        case .black: cover = cover == .black ? nil : .black
        case .white: cover = cover == .white ? nil : .white
        case .digit, .escape: break
        }
    }
}
