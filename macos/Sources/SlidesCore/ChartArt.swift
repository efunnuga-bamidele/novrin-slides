import AppKit

/// Draws a chart in the colours of the theme.
struct ChartArt {
    let theme: Theme
    /// The size of its text.
    let size: Double
    private var ink: CGColor { theme.cg(Colour(.ink)) }
    private var soft: CGColor { theme.cg(Colour(.ink2)) }
    private var rule: CGColor { theme.rgb(Colour(.paper)).mixed(theme[.ink], 0.14).cg() }
    private var rest: CGColor { theme.rgb(Colour(.paper)).mixed(theme[.ink], 0.45).cg() }

    /// Six of the theme, then lighter and darker ones.
    static func colour(_ n: Int) -> Colour { Colour(Slot.accents[n % 6], [0, 40, -35, 65][n / 6 % 4]) }

    private func line(_ t: String, _ size: Double, _ c: CGColor, bold: Bool = false, most: Double = .infinity) -> (CTLine, Double) {
        let f = Fonts.font(theme.bodyFont, size, bold: bold)
        func make(_ s: String) -> CTLine { CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [.font: f, NSAttributedString.Key(kCTForegroundColorAttributeName as String): c])) }
        var l = make(String(t.prefix(400)).split(whereSeparator: \.isNewline).joined(separator: " "))
        if CTLineGetTypographicBounds(l, nil, nil, nil) > most { l = CTLineCreateTruncatedLine(l, max(10, most), .end, make("…")) ?? make("…") }
        return (l, CTLineGetTypographicBounds(l, nil, nil, nil))
    }
    private func put(_ l: CTLine, _ x: Double, _ base: Double, _ c: CGContext) { c.textMatrix = CGAffineTransform(scaleX: 1, y: -1); c.textPosition = CGPoint(x: x, y: base); CTLineDraw(l, c) }

    /// A number for the axis: 12,000 becomes 12K.
    static func short(_ d: Double, step: Double) -> String {
        func plain(_ v: Double, _ places: Int) -> String {
            let f = NumberFormatter()
            f.numberStyle = .decimal; f.maximumFractionDigits = places; f.locale = Locale(identifier: "en_US")
            return f.string(from: NSNumber(value: v)) ?? ""
        }
        for (k, letter) in [(1e12, "T"), (1e9, "B"), (1e6, "M"), (1e3, "K")] where max(abs(d), step) >= max(k, 1e4) && d != 0 { return plain(d / k, 2) + letter }
        return plain(d, step >= 1 || step == 0 ? 0 : min(9, Int(-log10(step).rounded(.down))))
    }
    /// 1, 2 or 5 times a power of ten.
    static func steps(_ low: Double, _ high: Double, _ count: Int) -> (low: Double, high: Double, step: Double) {
        let raw = max(high - low, .leastNormalMagnitude) / Double(max(1, count)), p = pow(10, log10(raw).rounded(.down)), m = raw / p
        let step = (m <= 1 ? 1 : m <= 2 ? 2 : m <= 5 ? 5 : 10) * p
        return ((low / step).rounded(.down) * step, (high / step).rounded(.up) * step, step)
    }

    func draw(_ chart: Chart, in box: CGRect, _ c: CGContext) {
        c.saveGState()
        defer { c.restoreGState() }
        c.clip(to: box.insetBy(dx: -1, dy: -1))
        var r = box
        if !chart.title.isEmpty {
            let (l, w) = line(chart.title, size * 1.2, ink, bold: true, most: r.width)
            put(l, r.midX - w / 2, r.minY + size * 1.2, c)
            r = CGRect(x: r.minX, y: r.minY + size * 2.2, width: r.width, height: max(1, r.height - size * 2.2))
        }
        guard r.width > size * 4, r.height > size * 3 else { return }
        guard chart.series.contains(where: { $0.values.contains { $0 != nil } }) else {
            let (l, w) = line("No numbers yet", size, soft, most: r.width)
            put(l, r.midX - w / 2, r.midY, c)
            return
        }
        if chart.kind == .pie { pie(chart, r, c); return }
        if chart.series.count > 1 { r = legend(chart.series.map(\.name), r, c) }
        bars(chart, r, c)
    }
    private func square(_ x: Double, _ middle: Double, _ n: Int, _ c: CGContext) {
        let k = size * 0.75
        c.addPath(CGPath(roundedRect: CGRect(x: x, y: middle - k / 2, width: k, height: k), cornerWidth: k / 5, cornerHeight: k / 5, transform: nil)); c.setFillColor(theme.cg(Self.colour(n))); c.fillPath()
    }
    private func legend(_ names: [String], _ r: CGRect, _ c: CGContext) -> CGRect {
        var x = r.minX, y = r.minY
        for (n, name) in names.enumerated() {
            let (l, w) = line(name, size * 0.9, soft, most: min(size * 14, r.width - size * 1.2))
            if x + w + size * 1.2 > r.maxX, x > r.minX { x = r.minX; y += size * 1.5 }
            square(x, y + size * 0.6, n, c)
            put(l, x + size * 1.15, y + size * 0.92, c)
            x += w + size * 2.6
        }
        let used = y - r.minY + size * 1.9
        return CGRect(x: r.minX, y: r.minY + used, width: r.width, height: max(1, r.height - used))
    }

    private func bars(_ chart: Chart, _ r: CGRect, _ c: CGContext) {
        let data = chart.series, count = max(1, max(chart.labels.count, data.map(\.values.count).max() ?? 0)), all = data.flatMap { $0.values.compactMap { $0 } }
        var low = all.min()!, high = all.max()!
        // Bars stand on zero. A line may start higher when its numbers lie close together.
        if chart.kind == .bars || low > 0 && low < (high - low) * 2 { low = min(0, low) }
        if chart.kind == .bars || high < 0 && -high < (high - low) * 2 { high = max(0, high) }
        if low == high { if low == 0 { high = 1 } else { low = min(0, low); high = max(0, high) } }
        let text = size * 0.88, (a, b, step) = Self.steps(low, high, max(2, Int(r.height / (size * 3.6))))
        guard a.isFinite, b.isFinite, step.isFinite, step > 0, b > a, (b - a) / step < 100 else { return }
        let ticks = (0...Int(((b - a) / step).rounded())).map { n -> (Double, CTLine, Double) in let v = a + Double(n) * step, w = abs(v) < step / 1e6 ? 0 : v, l = line(Self.short(w, step: step), text, soft); return (w, l.0, l.1) }
        let side = min(r.width / 3, (ticks.map(\.2).max() ?? 0) + size * 0.6)
        let plot = CGRect(x: r.minX + side, y: r.minY + text / 2, width: r.width - side, height: r.height - text / 2 - text * 1.8)
        guard plot.height > size, plot.width > size else { return }
        func y(_ v: Double) -> Double { plot.maxY - (v - a) / (b - a) * plot.height }
        for (v, l, w) in ticks {
            c.setFillColor(v == 0 ? rest : rule)
            c.fill(CGRect(x: plot.minX, y: y(v) - 0.5, width: plot.width, height: 1))
            put(l, plot.minX - size * 0.6 - w, y(v) + text * 0.34, c)
        }
        let band = plot.width / Double(count)
        func middle(_ n: Int) -> Double { plot.minX + (Double(n) + 0.5) * band }
        // As many labels as fit side by side
        let texts = (0..<count).map { $0 < chart.labels.count ? chart.labels[$0] : "" }
        let widest = texts.map { line($0, text, soft, most: size * 9).1 }.max() ?? 0, every = max(1, Int(((widest + size * 0.6) / band).rounded(.up)))
        for n in stride(from: 0, to: count, by: every) {
            let (l, w) = line(texts[n], text, soft, most: max(band * Double(every) - size * 0.4, size * 2))
            put(l, min(max(middle(n) - w / 2, plot.minX), max(plot.minX, plot.maxX - w)), plot.maxY + text * 1.4, c)
        }
        if chart.kind == .bars {
            let room = band * 0.7, gap = room > size * 2 ? 2.0 : 0, wide = max(0.5, (room - gap * Double(data.count - 1)) / Double(data.count))
            for (s, d) in data.enumerated() {
                c.setFillColor(theme.cg(Self.colour(s)))
                for (n, v) in d.values.enumerated() {
                    guard let v else { continue }
                    let x = middle(n) - room / 2 + Double(s) * (wide + gap)
                    c.fill(CGRect(x: x, y: min(y(v), y(0)), width: wide, height: abs(y(v) - y(0))))
                }
            }
            return
        }
        for (s, d) in data.enumerated() {
            let colour = theme.cg(Self.colour(s)), p = CGMutablePath()
            var isDrawing = false
            for (n, v) in d.values.enumerated() {
                guard let v else { isDrawing = false; continue }
                let q = CGPoint(x: middle(n), y: y(v))
                if isDrawing { p.addLine(to: q) } else { p.move(to: q); isDrawing = true }
            }
            c.addPath(p); c.setStrokeColor(colour); c.setLineWidth(size * 0.2); c.setLineJoin(.round); c.setLineCap(.round); c.strokePath()
            guard band >= size * 0.9 || count == 1 else { continue }
            c.setFillColor(colour)
            for (n, v) in d.values.enumerated() { if let v { c.fillEllipse(in: CGRect(x: middle(n), y: y(v), width: 0, height: 0).insetBy(dx: -size * 0.28, dy: -size * 0.28)) } }
        }
    }

    /// The first row of numbers as parts of a whole.
    private func pie(_ chart: Chart, _ r: CGRect, _ c: CGContext) {
        let parts = chart.series[0].values.enumerated().compactMap { n, v in v.flatMap { $0 > 0 && $0.isFinite ? (n, n < chart.labels.count ? chart.labels[n] : "", $0) : nil } }, sum = parts.reduce(0) { $0 + $1.2 }
        guard sum > 0, sum.isFinite else { let (l, w) = line("A pie needs numbers above zero", size, soft, most: r.width); put(l, r.midX - w / 2, r.midY, c); return }
        let across = min(r.height, r.width * 0.56), radius = across / 2 - 2, middle = CGPoint(x: r.minX + across / 2, y: r.midY)
        var from = -Double.pi / 2
        for (n, _, v) in parts {
            let to = from + v / sum * 2 * .pi, p = CGMutablePath()
            p.move(to: middle); p.addArc(center: middle, radius: radius, startAngle: from, endAngle: to, clockwise: false); p.closeSubpath()
            c.addPath(p); c.setFillColor(theme.cg(Self.colour(n))); c.fillPath()
            if parts.count > 1 { c.addPath(p); c.setStrokeColor(theme.cg(Colour(.paper))); c.setLineWidth(1.5); c.strokePath() }
            from = to
        }
        let row = min(size * 1.7, r.height / Double(parts.count)), top = r.midY - row * Double(parts.count) / 2, x = r.minX + across + size * 1.6, text = min(size, row * 0.8)
        guard text > 3, r.maxX - x > size * 4 else { return }
        for (k, (n, name, v)) in parts.enumerated() {
            let y = top + row * (Double(k) + 0.5), share = v / sum * 100, (q, w) = line(share < 9.5 && share != share.rounded() ? String(format: "%.1f%%", share) : String(format: "%.0f%%", share), text, ink, bold: true)
            square(x, y, n, c)
            put(line(name, text, soft, most: max(10, r.maxX - w - size - x - size * 1.2)).0, x + size * 1.2, y + text * 0.35, c)
            put(q, r.maxX - w, y + text * 0.35, c)
        }
    }
}
