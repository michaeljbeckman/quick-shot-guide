import Foundation
import CoreGraphics

/// A stroke drawn over the screen while recording, read as a mark: a rough loop is a clean circle, a rough
/// rectangle a box, a straight line an arrow (pointing where the stroke ended). Points are in a picture's unit
/// space (top-left origin); `aspect` is the picture's width over its height, so "round" is judged as seen.
public enum PenShape {
    public struct Result: Equatable, Sendable {
        public var kind: MarkKind
        public var start: CGPoint
        public var end: CGPoint
    }

    public static func recognize(_ points: [CGPoint], aspect: CGFloat = 1) -> Result? {
        guard points.count >= 2 else { return nil }
        // Work in a square space so a circle on a wide picture is still round.
        let a = max(aspect, 0.01)
        let p = points.map { CGPoint(x: $0.x * a, y: $0.y) }
        let xs = p.map(\.x), ys = p.map(\.y)
        let box = CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
        let diag = hypot(box.width, box.height)
        guard diag > 0.01 else { return nil }
        func unit(_ r: CGRect) -> (CGPoint, CGPoint) {
            (CGPoint(x: r.minX / a, y: r.minY), CGPoint(x: r.maxX / a, y: r.maxY))
        }
        let closed = hypot(p.first!.x - p.last!.x, p.first!.y - p.last!.y) < diag * 0.3
        if closed {
            // A box: most points lie near the bounding box's edges and the corners are visited.
            let tol = diag * 0.08
            let nearEdge = p.filter { q in
                min(abs(q.x - box.minX), abs(q.x - box.maxX), abs(q.y - box.minY), abs(q.y - box.maxY)) < tol
            }.count
            let corners = [CGPoint(x: box.minX, y: box.minY), CGPoint(x: box.maxX, y: box.minY),
                           CGPoint(x: box.minX, y: box.maxY), CGPoint(x: box.maxX, y: box.maxY)]
            let visited = corners.filter { c in p.contains { hypot($0.x - c.x, $0.y - c.y) < diag * 0.15 } }.count
            let (s, e) = unit(box)
            if Double(nearEdge) / Double(p.count) > 0.8 && visited >= 3 { return Result(kind: .box, start: s, end: e) }
            return Result(kind: .circle, start: s, end: e)
        }
        // A straight stroke: an arrow from where it began to where it ended.
        let s = p.first!, e = p.last!
        let len = hypot(e.x - s.x, e.y - s.y)
        let off = p.map { q -> CGFloat in
            guard len > 0 else { return 0 }
            return abs((e.x - s.x) * (s.y - q.y) - (s.x - q.x) * (e.y - s.y)) / len
        }.max() ?? 0
        if len > 0, off < len * 0.15 {
            return Result(kind: .arrow, start: CGPoint(x: s.x / a, y: s.y), end: CGPoint(x: e.x / a, y: e.y))
        }
        // Not sure: a circle round what was drawn over.
        let (bs, be) = unit(box)
        return Result(kind: .circle, start: bs, end: be)
    }
}
