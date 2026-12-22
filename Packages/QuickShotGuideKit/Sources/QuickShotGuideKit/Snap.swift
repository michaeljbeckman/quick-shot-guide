import Foundation
import CoreGraphics

/// Snapping a roughly drawn mark to something found in the screenshot (a button, a field, a line of text).
/// All rectangles are in the screenshot's unit space (0...1, top-left origin).
public enum SnapGeometry {
    /// How much two rectangles overlap: 0 (apart) to 1 (the same).
    public static func overlap(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let i = a.intersection(b)
        guard !i.isNull, i.width > 0, i.height > 0 else { return 0 }
        let inter = i.width * i.height
        let union = a.width * a.height + b.width * b.height - inter
        return union > 0 ? inter / union : 0
    }

    /// The found thing a drawn box most plainly means, or nil when nothing overlaps it enough to be sure.
    public static func snap(_ drawn: CGRect, to candidates: [CGRect], minimum: CGFloat = 0.3) -> CGRect? {
        var best: (rect: CGRect, score: CGFloat)?
        for c in candidates {
            let s = overlap(drawn, c)
            if s >= minimum, s > (best?.score ?? 0) { best = (c, s) }
        }
        return best?.rect
    }

    /// The smallest found thing under a point: what a plain click on the screenshot means.
    public static func hit(_ point: CGPoint, in candidates: [CGRect]) -> CGRect? {
        candidates.filter { $0.contains(point) }.min { $0.width * $0.height < $1.width * $1.height }
    }

    /// A little breathing room round a snapped box, kept inside the screenshot.
    public static func padded(_ r: CGRect, by pad: CGFloat = 0.006) -> CGRect {
        r.insetBy(dx: -pad, dy: -pad).intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
    }
}
