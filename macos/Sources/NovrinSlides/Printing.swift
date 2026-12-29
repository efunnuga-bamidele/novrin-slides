import AppKit
import SlidesCore

/// Pages for paper, drawn by the same code as the PDF.
@MainActor enum Printing {
    static func operation(_ m: DeckModel, _ c: DeckModel.ExportChoice, _ info: NSPrintInfo = NSPrintInfo.shared.copy() as! NSPrintInfo) -> NSPrintOperation? {
        let numbers = c.onlyThis ? [m.editor.index] : Export.numbers(m.deck, hidden: c.hidden)
        guard !numbers.isEmpty else { return nil }
        for side in [\NSPrintInfo.leftMargin, \.rightMargin, \.topMargin, \.bottomMargin] { info[keyPath: side] = 0 }
        info.orientation = c.page == .slide ? (m.deck.width > m.deck.height ? .landscape : .portrait) : .portrait
        info.horizontalPagination = .clip
        info.verticalPagination = .clip
        info.isHorizontallyCentered = false
        info.isVerticallyCentered = false
        let o = NSPrintOperation(view: PrintView(m.deck, numbers, c.page, info), printInfo: info)
        o.jobTitle = m.title
        o.printPanel.options.formUnion([.showsOrientation, .showsPaperSize, .showsPageRange, .showsPreview])
        return o
    }
    static func start(_ m: DeckModel) {
        guard let w = m.window else { return }
        guard let o = operation(m, m.exportChoice) else { m.say("There is nothing to print", "All slides are hidden. Show one, or print the hidden ones too."); return }
        o.runModal(for: w, delegate: nil, didRun: nil, contextInfo: nil)
    }

    private final class PrintView: NSView {
        let deck: Deck, numbers: [Int], kind: Export.Page
        var pages: Export.Pages
        private var measured: [CGFloat] = []
        init(_ d: Deck, _ n: [Int], _ k: Export.Page, _ info: NSPrintInfo) {
            deck = d; numbers = n; kind = k
            pages = Self.pages(d, n, k, info)
            super.init(frame: .zero)
            fit(info)
        }
        required init?(coder: NSCoder) { fatalError("not used") }
        override var isFlipped: Bool { true }
        /// At least a centimetre from the edge, more when the printer needs it.
        private static func area(_ info: NSPrintInfo) -> CGRect {
            let p = CGRect(origin: .zero, size: info.paperSize), i = info.imageablePageBounds, r = CGRect(x: i.minX, y: p.height - i.maxY, width: i.width, height: i.height)
            let a = p.insetBy(dx: 28, dy: 28).intersection(r)
            return a.width > 72 && a.height > 72 ? a : p.insetBy(dx: 28, dy: 28)
        }
        private static func pages(_ d: Deck, _ n: [Int], _ k: Export.Page, _ info: NSPrintInfo) -> Export.Pages { Export.Pages(d, n, k, size: info.paperSize, area: area(info)) }
        /// The paper may be changed in the print window, and with it how many pages there are.
        private func fit(_ info: NSPrintInfo) {
            let a = Self.area(info), now = [info.paperSize.width, info.paperSize.height, a.minX, a.minY, a.width, a.height]
            if now != measured { measured = now; pages = Self.pages(deck, numbers, kind, info) }
            setFrameSize(NSSize(width: pages.size.width, height: pages.size.height * CGFloat(pages.all.count)))
        }
        override func knowsPageRange(_ range: NSRangePointer) -> Bool {
            if let info = NSPrintOperation.current?.printInfo { fit(info) }
            range.pointee = NSRange(location: 1, length: pages.all.count)
            return true
        }
        override func rectForPage(_ page: Int) -> NSRect { NSRect(x: 0, y: pages.size.height * CGFloat(page - 1), width: pages.size.width, height: pages.size.height) }
        override func draw(_ dirty: NSRect) {
            guard let c = NSGraphicsContext.current?.cgContext else { return }
            for n in pages.all.indices {
                let r = rectForPage(n + 1)
                guard r.insetBy(dx: 1, dy: 1).intersects(dirty) else { continue }
                c.saveGState()
                c.translateBy(x: 0, y: r.minY)
                pages.draw(n, in: c)
                c.restoreGState()
            }
        }
    }
}
