import CoreGraphics

/// Lets things click into line with others, and with the edges and the middle of the slide.
public struct Snapping: Sendable {
    public struct Guide: Equatable, Sendable { public let from, to: CGPoint }

    private let others: [CGRect]
    public init(_ slide: Slide, _ size: CGSize, without ids: Set<ID>) { others = [CGRect(origin: .zero, size: size)] + slide.items.filter { !ids.contains($0.id) }.map(\.bounds) }

    /// How much to add so that `r` is in line, and the guides to show. `reach` is how close is close.
    /// `across` and `down` limit which edges of `r` may click in: while resizing only the ones that move.
    public func snap(_ r: CGRect, reach: CGFloat, across: [CGFloat]? = nil, down: [CGFloat]? = nil) -> (CGVector, [Guide]) {
        let mineX = across ?? [r.minX, r.midX, r.maxX], mineY = down ?? [r.minY, r.midY, r.maxY]
        var dx: CGFloat?, dy: CGFloat?
        for o in others {
            for m in mineX { for v in [o.minX, o.midX, o.maxX] where abs(v - m) <= min(reach, abs(dx ?? reach)) { dx = v - m } }
            for m in mineY { for v in [o.minY, o.midY, o.maxY] where abs(v - m) <= min(reach, abs(dy ?? reach)) { dy = v - m } }
        }
        let d = CGVector(dx: dx ?? 0, dy: dy ?? 0), moved = r.offsetBy(dx: d.dx, dy: d.dy)
        var guides: [Guide] = []
        func add(_ v: CGFloat, upright: Bool) {
            var low = upright ? moved.minY : moved.minX, high = upright ? moved.maxY : moved.maxX, any = false
            for o in others {
                guard (upright ? [o.minX, o.midX, o.maxX] : [o.minY, o.midY, o.maxY]).contains(where: { abs($0 - v) < 0.01 }) else { continue }
                any = true
                low = min(low, upright ? o.minY : o.minX); high = max(high, upright ? o.maxY : o.maxX)
            }
            if any { guides.append(upright ? Guide(from: CGPoint(x: v, y: low), to: CGPoint(x: v, y: high)) : Guide(from: CGPoint(x: low, y: v), to: CGPoint(x: high, y: v))) }
        }
        if dx != nil { mineX.forEach { add($0 + d.dx, upright: true) } }
        if dy != nil { mineY.forEach { add($0 + d.dy, upright: false) } }
        return (d, guides)
    }
}
