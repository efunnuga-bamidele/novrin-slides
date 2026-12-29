import AppKit
import ImageIO
import UniformTypeIdentifiers

/// Pages and pictures, drawn by the same painter as the window.
public enum Export {
    /// What a page of a PDF or of paper has on it.
    public enum Page: String, CaseIterable, Sendable { case slide, notes, three, six
        public var title: String { switch self { case .slide: "One slide on each page"; case .notes: "Slides with notes"; case .three: "Three slides on a page, with lines to write on"; case .six: "Six slides on a page" } }
        var count: Int { switch self { case .slide, .notes: 1; case .three: 3; case .six: 6 } }
    }
    /// Which slides: hidden ones are left out unless asked for.
    public static func numbers(_ d: Deck, hidden: Bool) -> [Int] { d.slides.indices.filter { hidden || !d.slides[$0].isHidden } }

    /// Long notes need more pages than one, so the pages are known only after laying out.
    public struct Pages {
        public struct One { let slides: [Int]; let notes: NSRange? }
        let deck: Deck, kind: Page
        public let size: CGSize, all: [One]
        let painter = Painter()
        private let area: CGRect
        private let texts: [Int: NSAttributedString]

        /// `area` is where the printer can print, with y down.
        public init(_ d: Deck, _ numbers: [Int], _ kind: Page, size: CGSize, area: CGRect? = nil) {
            deck = d; self.kind = kind; self.size = size
            let area = area ?? CGRect(origin: .zero, size: size).insetBy(dx: 42, dy: 42)
            self.area = area
            var pages: [One] = [], texts: [Int: NSAttributedString] = [:]
            if kind == .notes {
                for n in numbers {
                    let t = Pages.notes(d.slides[n].notes), first = Pages.under(d, area)
                    texts[n] = t
                    var at = 0, isFirst = true
                    repeat {
                        let fits = Pages.fits(t, from: at, isFirst ? first : Pages.body(area))
                        let length = max(fits, t.length > at ? 1 : 0)
                        pages.append(One(slides: isFirst ? [n] : [], notes: NSRange(location: at, length: length)))
                        owner[pages.count - 1] = n
                        at += length; isFirst = false
                    } while at < t.length
                }
            } else {
                for start in stride(from: 0, to: numbers.count, by: kind.count) { pages.append(One(slides: Array(numbers[start..<min(numbers.count, start + kind.count)]), notes: nil)) }
            }
            all = pages; self.texts = texts
        }
        private var owner: [Int: Int] = [:]

        private static func notes(_ t: String) -> NSAttributedString {
            let p = NSMutableParagraphStyle()
            p.paragraphSpacing = 5; p.lineHeightMultiple = 1.1
            return NSAttributedString(string: t, attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.black, .paragraphStyle: p])
        }
        private static func slide(_ d: Deck, _ area: CGRect) -> CGRect {
            let k = min(area.width / d.width, area.height * 0.46 / d.height)
            return CGRect(x: area.midX - d.width * k / 2, y: area.minY, width: d.width * k, height: d.height * k)
        }
        private static func under(_ d: Deck, _ area: CGRect) -> CGRect { let s = slide(d, area); return CGRect(x: area.minX, y: s.maxY + 20, width: area.width, height: area.maxY - 18 - s.maxY - 20) }
        private static func body(_ area: CGRect) -> CGRect { CGRect(x: area.minX, y: area.minY, width: area.width, height: area.height - 18) }
        private static func fits(_ t: NSAttributedString, from: Int, _ r: CGRect) -> Int {
            guard t.length > from else { return 0 }
            let f = CTFramesetterCreateWithAttributedString(t)
            var range = CFRange()
            _ = CTFramesetterSuggestFrameSizeWithConstraints(f, CFRange(location: from, length: 0), nil, r.size, &range)
            return range.length
        }

        /// Into a context whose y goes down.
        public func draw(_ n: Int, in c: CGContext) { TextLock.run { drawAll(n, in: c) } }
        private func drawAll(_ n: Int, in c: CGContext) {
            let page = all[n]
            func slide(_ k: Int, _ r: CGRect, framed: Bool) {
                c.saveGState()
                c.translateBy(x: r.minX, y: r.minY)
                c.scaleBy(x: r.width / deck.width, y: r.height / deck.height)
                painter.draw(deck.slides[k], deck, number: k + 1, in: c, Painter.Options(scale: 3))
                c.restoreGState()
                if framed { c.setStrokeColor(CGColor(gray: 0.7, alpha: 1)); c.setLineWidth(0.5); c.stroke(r) }
            }
            func small(_ t: String, _ x: CGFloat, _ y: CGFloat, right: Bool = false) {
                let l = CTLineCreateWithAttributedString(NSAttributedString(string: t, attributes: [.font: NSFont.systemFont(ofSize: 9), NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0.4, alpha: 1)]))
                c.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
                c.textPosition = CGPoint(x: right ? x - CTLineGetTypographicBounds(l, nil, nil, nil) : x, y: y)
                CTLineDraw(l, c)
            }
            switch kind {
            case .slide:
                // As large as the page allows, or exactly when the page is the slide
                let box = size == deck.size ? CGRect(origin: .zero, size: size) : area, k = min(box.width / deck.width, box.height / deck.height)
                slide(page.slides[0], CGRect(x: box.midX - deck.width * k / 2, y: box.midY - deck.height * k / 2, width: deck.width * k, height: deck.height * k), framed: size != deck.size)
            case .notes:
                let k = owner[n]!, isFirst = !page.slides.isEmpty
                if isFirst { slide(k, Self.slide(deck, area), framed: true) }
                if let r = page.notes, r.length > 0, let t = texts[k] {
                    let box = isFirst ? Self.under(deck, area) : Self.body(area)
                    c.saveGState()
                    c.textMatrix = .identity
                    c.translateBy(x: box.minX, y: box.maxY); c.scaleBy(x: 1, y: -1)
                    CTFrameDraw(CTFramesetterCreateFrame(CTFramesetterCreateWithAttributedString(t), CFRange(location: r.location, length: r.length), CGPath(rect: CGRect(origin: .zero, size: box.size), transform: nil), nil), c)
                    c.restoreGState()
                }
                small("\(k + 1)", area.maxX, area.maxY, right: true)
            case .three:
                let high = (area.height - 18) / 3
                for (m, k) in page.slides.enumerated() {
                    let wide = min(area.width * 0.52, (high - 22) * deck.width / deck.height), h = wide * deck.height / deck.width, y = area.minY + Double(m) * high
                    slide(k, CGRect(x: area.minX, y: y, width: wide, height: h), framed: true)
                    small("\(k + 1)", area.minX, y + h + 11)
                    c.setStrokeColor(CGColor(gray: 0.75, alpha: 1)); c.setLineWidth(0.5)
                    for line in stride(from: y + 22, through: y + max(h, 60), by: 22) { c.move(to: CGPoint(x: area.minX + wide + 20, y: line)); c.addLine(to: CGPoint(x: area.maxX, y: line)) }
                    c.strokePath()
                }
            case .six:
                let across = size.width > size.height ? 3 : 2, down = 6 / across, w = (area.width - 18 * Double(across - 1)) / Double(across), high = (area.height - 18) / Double(down)
                for (m, k) in page.slides.enumerated() {
                    let wide = min(w, (high - 22) * deck.width / deck.height), h = wide * deck.height / deck.width, x = area.minX + Double(m % across) * (w + 18), y = area.minY + Double(m / across) * high
                    slide(k, CGRect(x: x, y: y, width: wide, height: h), framed: true)
                    small("\(k + 1)", x, y + h + 11)
                }
            }
        }
    }

    public static func pdf(_ d: Deck, _ numbers: [Int], _ kind: Page = .slide, paper: CGSize = CGSize(width: 595, height: 842), title: String) throws(Trouble) -> Data {
        guard !numbers.isEmpty else { throw .refused("There is no slide to export. All slides are hidden.") }
        let pages = Pages(d, numbers, kind, size: kind == .slide ? d.size : paper), data = NSMutableData()
        var box = CGRect(origin: .zero, size: pages.size)
        guard let consumer = CGDataConsumer(data: data), let c = CGContext(consumer: consumer, mediaBox: &box, [kCGPDFContextTitle: title, kCGPDFContextCreator: "Novrin Slides"] as CFDictionary) else { throw .refused("The PDF could not be made.") }
        for n in pages.all.indices {
            c.beginPDFPage(nil)
            c.translateBy(x: 0, y: box.height); c.scaleBy(x: 1, y: -1)
            pages.draw(n, in: c)
            c.endPDFPage()
        }
        c.closePDF()
        return data as Data
    }

    public static func png(_ d: Deck, _ n: Int, width: Int = 1_920) throws(Trouble) -> Data {
        let data = NSMutableData()
        guard let i = Painter().image(d.slides[n], d, number: n + 1, width: min(max(16, width), 8_000)), let to = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { throw .refused("The picture could not be made.") }
        CGImageDestinationAddImage(to, i, nil)
        guard CGImageDestinationFinalize(to) else { throw .refused("The picture could not be made.") }
        return data as Data
    }
}
