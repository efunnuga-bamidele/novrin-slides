import CoreGraphics
import Foundation

/// The outlines of the shapes, with the same proportions as in PowerPoint.
public enum Forms {
    public static func path(_ i: Item) -> CGPath {
        let r = i.frame
        if i.form == .free, let o = i.outline { return free(o, r) }
        return path(i.form, r, i.adjust)
    }
    /// Shapes with a hole.
    static func isEvenOdd(_ f: Figure) -> Bool { f == .ring || f == .frame || f == .free }
    /// How many handles PowerPoint has, with their usual values.
    static let usual: [Figure: [Double]] = [
        .rounded: [0.16667], .triangle: [0.5], .parallelogram: [0.25], .trapezoid: [0.25], .hexagon: [0.25, 1.1547], .octagon: [0.29289], .plus: [0.25], .star: [0.19098, 1.05146, 1.10557],
        .arrowRight: [0.5, 0.5], .arrowLeft: [0.5, 0.5], .arrowUp: [0.5, 0.5], .arrowDown: [0.5, 0.5], .arrowBoth: [0.5, 0.5], .chevron: [0.5], .homePlate: [0.5],
        .speech: [-0.20833, 0.625, 0.16667], .roundSpeech: [-0.20833, 0.625], .ring: [0.25], .frame: [0.125], .cylinder: [0.25], .bracketLeft: [0.08333], .bracketRight: [0.08333], .moon: [0.5],
    ]

    static func path(_ f: Figure, _ r: CGRect, _ adjust: [Double] = []) -> CGPath {
        let w = r.width, h = r.height, s = min(w, h), p = CGMutablePath(), usual = usual[f] ?? []
        func a(_ n: Int, _ range: ClosedRange<Double> = 0...1) -> Double { let v = n < adjust.count ? adjust[n] : usual[n]; return min(max(v.isFinite ? v : 0, range.lowerBound), range.upperBound) }
        func at(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: r.minX + x, y: r.minY + y) }
        func lines(_ all: [(Double, Double)]) { p.addLines(between: all.map { at($0.0, $0.1) }); p.closeSubpath() }
        guard w > 0, h > 0 else { p.move(to: r.origin); p.addLine(to: at(w, h)); return p }
        switch f {
        case .rectangle, .free: p.addRect(r)
        case .rounded: let k = s * a(0, 0...0.5); p.addRoundedRect(in: r, cornerWidth: k, cornerHeight: k)
        case .ellipse: p.addEllipse(in: r)
        case .triangle: lines([(w * a(0), 0), (w, h), (0, h)])
        case .rightTriangle: lines([(0, 0), (w, h), (0, h)])
        case .diamond: lines([(w / 2, 0), (w, h / 2), (w / 2, h), (0, h / 2)])
        case .parallelogram: let x = min(w, s * a(0, 0...10)); lines([(x, 0), (w, 0), (w - x, h), (0, h)])
        case .trapezoid: let x = min(w / 2, s * a(0, 0...10)); lines([(x, 0), (w - x, 0), (w, h), (0, h)])
        case .pentagon: lines([(w / 2, 0), (w, h * 0.38197), (w * 0.80902, h), (w * 0.19098, h), (0, h * 0.38197)])
        case .hexagon: let x = min(w / 2, s * a(0, 0...10)); lines([(x, 0), (w - x, 0), (w, h / 2), (w - x, h), (x, h), (0, h / 2)])
        case .octagon: let x = s * a(0, 0...0.5); lines([(x, 0), (w - x, 0), (w, x), (w, h - x), (w - x, h), (x, h), (0, h - x), (0, x)])
        case .plus: let x = s * a(0, 0...0.5); lines([(x, 0), (w - x, 0), (w - x, x), (w, x), (w, h - x), (w - x, h - x), (w - x, h), (x, h), (x, h - x), (0, h - x), (0, x), (x, x)])
        case .star:
            let inner = a(0, 0...0.5) / 0.5, rx = w / 2 * a(1, 0...2), ry = h / 2 * a(2, 0...2), cy = h / 2 * a(2, 0...2)
            lines((0..<10).map { n in let t = -Double.pi / 2 + Double(n) * .pi / 5, k = n % 2 == 0 ? 1 : inner; return (w / 2 + cos(t) * rx * k, cy + sin(t) * ry * k) })
        case .heart:
            p.move(to: at(w / 2, h / 4))
            p.addCurve(to: at(w / 2, h), control1: at(w / 2 + w * 10 / 48, -h / 3), control2: at(w / 2 + w * 49 / 48, h / 4))
            p.addCurve(to: at(w / 2, h / 4), control1: at(w / 2 - w * 49 / 48, h / 4), control2: at(w / 2 - w * 10 / 48, -h / 3))
            p.closeSubpath()
        case .arrowRight, .arrowLeft:
            let x = min(w, s * a(1, 0...10)), y = h * a(0) / 2
            let all: [(Double, Double)] = [(0, h / 2 - y), (w - x, h / 2 - y), (w - x, 0), (w, h / 2), (w - x, h), (w - x, h / 2 + y), (0, h / 2 + y)]
            lines(f == .arrowRight ? all : all.map { (w - $0.0, $0.1) })
        case .arrowUp, .arrowDown:
            let y = min(h, s * a(1, 0...10)), x = w * a(0) / 2
            let all: [(Double, Double)] = [(w / 2 - x, 0), (w / 2 - x, h - y), (0, h - y), (w / 2, h), (w, h - y), (w / 2 + x, h - y), (w / 2 + x, 0)]
            lines(f == .arrowDown ? all : all.map { ($0.0, h - $0.1) })
        case .arrowBoth:
            let x = min(w / 2, s * a(1, 0...10)), y = h * a(0) / 2
            lines([(0, h / 2), (x, 0), (x, h / 2 - y), (w - x, h / 2 - y), (w - x, 0), (w, h / 2), (w - x, h), (w - x, h / 2 + y), (x, h / 2 + y), (x, h)])
        case .chevron: let x = min(w, s * a(0, 0...10)); lines([(0, 0), (w - x, 0), (w, h / 2), (w - x, h), (0, h), (x, h / 2)])
        case .homePlate: let x = min(w, s * a(0, 0...10)); lines([(0, 0), (w - x, 0), (w, h / 2), (w - x, h), (0, h)])
        case .speech:
            let dx = w * a(0, -20...20), dy = h * a(1, -20...20), k = s * a(2, 0...0.5), tip = at(w / 2 + dx, h / 2 + dy), isAcross = abs(dx) * h > abs(dy) * w
            func corner(_ x: Double, _ y: Double, _ x2: Double, _ y2: Double) { p.addArc(tangent1End: at(x, y), tangent2End: at(x2, y2), radius: k) }
            func side(_ from: (Double, Double), _ to: (Double, Double), _ here: Bool, _ second: Bool) {
                guard here else { return }
                let (u, v) = second ? (7.0 / 12, 10.0 / 12) : (2.0 / 12, 5.0 / 12)
                p.addLine(to: at(from.0 + (to.0 - from.0) * u, from.1 + (to.1 - from.1) * u)); p.addLine(to: tip); p.addLine(to: at(from.0 + (to.0 - from.0) * v, from.1 + (to.1 - from.1) * v))
            }
            p.move(to: at(k, 0))
            side((0, 0), (w, 0), !isAcross && dy < 0, dx > 0); corner(w, 0, w, h)
            side((w, 0), (w, h), isAcross && dx > 0, dy > 0); corner(w, h, 0, h)
            side((w, h), (0, h), !isAcross && dy >= 0, dx <= 0); corner(0, h, 0, 0)
            side((0, h), (0, 0), isAcross && dx <= 0, dy <= 0); corner(0, 0, w, 0)
            p.closeSubpath()
        case .roundSpeech:
            let dx = w * a(0, -20...20), dy = h * a(1, -20...20), t = atan2(dy / h, dx / w), open = 11 * Double.pi / 180
            for n in 0...64 { let u = t + open + (2 * .pi - 2 * open) * Double(n) / 64, q = at(w / 2 + cos(u) * w / 2, h / 2 + sin(u) * h / 2); if n == 0 { p.move(to: q) } else { p.addLine(to: q) } }
            if (dx / w) * (dx / w) + (dy / h) * (dy / h) > 0.25 { p.addLine(to: at(w / 2 + dx, h / 2 + dy)) }
            p.closeSubpath()
        case .ring: p.addEllipse(in: r); p.addEllipse(in: r.insetBy(dx: s * a(0, 0...0.5), dy: s * a(0, 0...0.5)))
        case .frame: p.addRect(r); p.addRect(r.insetBy(dx: s * a(0, 0...0.5), dy: s * a(0, 0...0.5)))
        case .cylinder:
            let y = min(h / 2, s * a(0, 0...10) / 2)
            p.move(to: at(0, y)); arc(p, w / 2, y, 180, 180); p.addLine(to: at(w, h - y)); arc(p, w / 2, y, 0, 180); p.closeSubpath()
            p.move(to: at(w, y)); arc(p, w / 2, y, 0, 180)
        case .bracketLeft: let y = min(h / 2, s * a(0, 0...10)); p.move(to: at(w, h)); arc(p, w, y, 90, 90); p.addLine(to: at(0, y)); arc(p, w, y, 180, 90)
        case .bracketRight: let y = min(h / 2, s * a(0, 0...10)); p.move(to: at(0, 0)); arc(p, w, y, 270, 90); p.addLine(to: at(w, h - y)); arc(p, w, y, 0, 90)
        case .moon:
            let x = w * a(0, 0...0.875)
            p.move(to: at(w, h)); p.addCurve(to: at(0, h / 2), control1: at(w * 0.448, h), control2: at(0, h * 0.776)); p.addCurve(to: at(w, 0), control1: at(0, h * 0.224), control2: at(w * 0.448, 0))
            p.addCurve(to: at(w, h), control1: at(w - (w - x) * 1.33, h * 0.27), control2: at(w - (w - x) * 1.33, h * 0.73)); p.closeSubpath()
        case .cloud:
            let kx = w / 43_200, ky = h / 43_200
            p.move(to: at(3_900 * kx, 14_370 * ky))
            for (x, y, from, by) in [(6_753.0, 9_190.0, -11_429_249.0, 7_426_832.0), (5_333, 7_267, -8_646_143, 5_396_714), (4_365, 5_945, -8_748_475, 5_983_381), (4_857, 6_595, -7_859_164, 7_034_504), (5_333, 7_273, -4_722_533, 6_541_615), (6_775, 9_220, -2_776_035, 7_816_140), (5_785, 7_867, 37_501, 6_842_000), (6_752, 9_215, 1_347_096, 6_910_353), (7_720, 10_543, 3_974_558, 4_542_661), (4_360, 5_918, -16_496_525, 8_804_134), (4_345, 5_945, -14_809_710, 9_151_131)] {
                // The angles are those in the box of 43,200, before it is stretched
                arc(p, x, y, from / 60_000, by / 60_000, kx, ky)
            }
            p.closeSubpath()
        }
        return p
    }

    /// Goes on from where the path is, along an ellipse, as PowerPoint's `arcTo` does. Angles are clockwise, seen from the middle.
    static func arc(_ p: CGMutablePath, _ rx: Double, _ ry: Double, _ from: Double, _ by: Double, _ kx: Double = 1, _ ky: Double = 1) {
        guard rx > 0, ry > 0, by != 0, by.isFinite, from.isFinite else { return }
        func inner(_ d: Double) -> Double {
            // The same turn of the circle that the ellipse is stretched from
            let a = d * .pi / 180, whole = (a / (2 * .pi)).rounded(.down) * 2 * .pi, t = a - whole
            let u = atan2(rx * sin(t), ry * cos(t))
            return whole + (u < 0 ? u + 2 * .pi : u)
        }
        let by = min(max(by, -360), 360), a = inner(from), b = abs(by) == 360 ? a + (by > 0 ? 2 * .pi : -2 * .pi) : inner(from + by), start = p.currentPoint
        let middle = CGPoint(x: start.x - cos(a) * rx * kx, y: start.y - sin(a) * ry * ky)
        let count = max(1, Int((abs(b - a) / (.pi / 4)).rounded(.up))), step = (b - a) / Double(count), k = 4 / 3 * tan(step / 4)
        for n in 0..<count {
            let t = a + Double(n) * step, u = t + step
            func q(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: middle.x + x * rx * kx, y: middle.y + y * ry * ky) }
            p.addCurve(to: q(cos(u), sin(u)), control1: q(cos(t) - k * sin(t), sin(t) + k * cos(t)), control2: q(cos(u) + k * sin(u), sin(u) - k * cos(u)))
        }
    }

    // MARK: Free outlines

    static func parse(_ o: Outline) -> CGPath? {
        let p = CGMutablePath()
        var numbers: [Double] = [], command: Character?, isFine = true
        func flush() {
            guard let c = command else { isFine = isFine && numbers.isEmpty; return }
            func q(_ n: Int) -> CGPoint { CGPoint(x: numbers[n], y: numbers[n + 1]) }
            switch (c, numbers.count) {
            case ("M", 2): p.move(to: q(0))
            case ("L", 2) where !p.isEmpty: p.addLine(to: q(0))
            case ("C", 6) where !p.isEmpty: p.addCurve(to: q(4), control1: q(0), control2: q(2))
            case ("Z", 0): if !p.isEmpty { p.closeSubpath() }
            default: isFine = false
            }
            numbers = []
        }
        for word in o.path.split(separator: " ") {
            if let c = word.first, "MLCZ".contains(c), word.utf8.count == 1 { flush(); command = c; continue }
            guard let n = Int(word), abs(n) <= 1_000_000_000 else { return nil }
            let v = Double(n)
            numbers.append(v)
        }
        flush()
        return isFine && !p.isEmpty ? p : nil
    }
    private static func free(_ o: Outline, _ r: CGRect) -> CGPath {
        guard let p = parse(o), o.width > 0 || o.height > 0 else { return CGPath(rect: r, transform: nil) }
        var t = CGAffineTransform(a: o.width > 0 ? r.width / o.width : 1, b: 0, c: 0, d: o.height > 0 ? r.height / o.height : 1, tx: r.minX, ty: r.minY)
        return p.copy(using: &t) ?? p
    }

    // MARK: Room for text

    /// Where text goes in a shape, before the margins of the text box.
    static func room(_ i: Item) -> CGRect {
        let r = i.frame, w = r.width, h = r.height, s = min(w, h)
        func a(_ n: Int) -> Double { n < i.adjust.count ? i.adjust[n] : (usual[i.form] ?? [])[n] }
        func part(_ x: Double, _ y: Double, _ x2: Double, _ y2: Double) -> CGRect { CGRect(x: r.minX + x, y: r.minY + y, width: max(1, x2 - x), height: max(1, y2 - y)) }
        switch i.form {
        case .rounded: let k = s * min(max(a(0), 0), 0.5) * 0.29289; return r.insetBy(dx: k, dy: k)
        case .ellipse, .roundSpeech, .ring: return part(w * 0.14645, h * 0.14645, w * 0.85355, h * 0.85355)
        case .triangle: let x = w * min(max(a(0), 0), 1) / 2; return part(x, h / 2, x + w / 2, h)
        case .rightTriangle: return part(w / 12, h * 7 / 12, w * 7 / 12, h * 11 / 12)
        case .diamond: return part(w / 4, h / 4, w * 3 / 4, h * 3 / 4)
        case .parallelogram: return part(w * 0.15, h * 0.1, w * 0.85, h * 0.9)
        case .trapezoid: return part(w * 0.12, h * 0.25, w * 0.88, h)
        case .pentagon: return part(w * 0.19, h * 0.22, w * 0.81, h)
        case .hexagon, .octagon: return part(w * 0.1, h * 0.1, w * 0.9, h * 0.9)
        case .plus: let y = s * min(max(a(0), 0), 0.5); return part(0, y, w, h - y)
        case .star: return part(w * 0.3, h * 0.38, w * 0.7, h * 0.78)
        case .heart: return part(w / 6, h / 4, w * 5 / 6, h * 2 / 3)
        case .arrowRight, .arrowLeft, .arrowBoth: let y = h * (1 - min(max(a(0), 0), 1)) / 2; return part(i.form == .arrowRight ? 0 : w * 0.1, y, i.form == .arrowLeft ? w : w * 0.9, h - y)
        case .arrowUp, .arrowDown: let x = w * (1 - min(max(a(0), 0), 1)) / 2; return part(x, 0, w - x, h)
        case .chevron: let x = min(w / 2.2, s * max(a(0), 0)); return part(x, 0, w - x, h)
        case .homePlate: return part(0, 0, w - min(w, s * max(a(0), 0)) / 2, h)
        case .cylinder: return part(0, min(h / 2, s * max(a(0), 0)), w, h)
        case .frame: let k = s * min(max(a(0), 0), 0.5); return r.insetBy(dx: k, dy: k)
        case .cloud: return part(w * 0.13, h * 0.15, w * 0.8, h * 0.82)
        default: return r
        }
    }
}
