import Foundation
import CoreGraphics

/// A toolbar Back or Forward button: an icon with no text, so text recognition reads nothing and the click
/// caption had only the app ("Click in System Settings"). The picture is looked at instead: the mark nearest
/// the click, small and taller than wide, whose left edge (Back, "‹") or right edge (Forward, "›") comes to a
/// point in the middle while its other side is level top and bottom.
public enum BackChevron {
    public enum Direction: Sendable, Equatable { case back, forward }

    /// The chevron at `click` (unit space, top-left origin), if that is what was clicked.
    public static func direction(in image: CGImage, at click: CGPoint) -> Direction? {
        // A patch round the click, about 4% of the width each way (a toolbar button is ~2–3%).
        let w = image.width, h = image.height
        guard w > 20, h > 20 else { return nil }
        let r = max(10, Int(Double(w) * 0.025))
        let cx = Int(click.x * Double(w)), cy = Int(click.y * Double(h))
        let x0 = max(0, cx - r), y0 = max(0, cy - r), x1 = min(w, cx + r), y1 = min(h, cy + r)
        let pw = x1 - x0, ph = y1 - y0
        guard pw > 8, ph > 8, let patch = image.cropping(to: CGRect(x: x0, y: y0, width: pw, height: ph)) else { return nil }
        var grey = [UInt8](repeating: 0, count: pw * ph)
        grey.withUnsafeMutableBytes { buffer in
            guard let ctx = CGContext(data: buffer.baseAddress, width: pw, height: ph, bitsPerComponent: 8, bytesPerRow: pw,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
            ctx.draw(patch, in: CGRect(x: 0, y: 0, width: pw, height: ph))
        }
        // The background is the most common shade; ink is anything well away from it (dark or light mode).
        var histogram = [Int](repeating: 0, count: 256)
        for v in grey { histogram[Int(v)] += 1 }
        let background = histogram.indices.max { histogram[$0] < histogram[$1] } ?? 255
        let ink = grey.map { abs(Int($0) - background) > 70 }
        // Connected pieces of ink; the one nearest the click.
        var seen = [Bool](repeating: false, count: pw * ph)
        var best: (dist: Double, pixels: [(Int, Int)])?
        let click = (Double(cx - x0), Double(cy - y0))
        for start in 0..<(pw * ph) where ink[start] && !seen[start] {
            var stack = [start], pixels: [(Int, Int)] = []
            seen[start] = true
            while let p = stack.popLast() {
                let x = p % pw, y = p / pw
                pixels.append((x, y))
                for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1), (1, 1), (-1, -1), (1, -1), (-1, 1)] {
                    let nx = x + dx, ny = y + dy
                    guard nx >= 0, ny >= 0, nx < pw, ny < ph else { continue }
                    let q = ny * pw + nx
                    if ink[q] && !seen[q] { seen[q] = true; stack.append(q) }
                }
            }
            guard pixels.count >= 6 else { continue }
            let d = pixels.map { hypot(Double($0.0) - click.0, Double($0.1) - click.1) }.min() ?? .infinity
            if d < (best?.dist ?? .infinity) { best = (d, pixels) }
        }
        guard let (dist, pixels) = best, dist <= Double(r) * 0.8 else { return nil }
        let xs = pixels.map(\.0), ys = pixels.map(\.1)
        let minX = xs.min()!, maxX = xs.max()!, minY = ys.min()!, maxY = ys.max()!
        let bw = maxX - minX + 1, bh = maxY - minY + 1
        // Small, taller than wide, and a stroke (not a filled blob or a letter's bowl).
        guard bh >= 6, bh <= 2 * r, Double(bh) >= Double(bw) * 1.2, Double(bw) >= Double(bh) * 0.3,
              Double(pixels.count) < Double(bw * bh) * 0.6 else { return nil }
        // Leftmost and rightmost ink in each row.
        var left = [Int](repeating: Int.max, count: bh), right = [Int](repeating: Int.min, count: bh)
        for (x, y) in pixels { left[y - minY] = min(left[y - minY], x); right[y - minY] = max(right[y - minY], x) }
        let band = max(1, bh / 6)
        func avg(_ a: [Int], _ range: Range<Int>) -> Double { Double(range.map { a[$0] }.reduce(0, +)) / Double(range.count) }
        let top = 0..<band, mid = (bh / 2 - band / 2)..<(bh / 2 - band / 2 + band), bottom = (bh - band)..<bh
        guard left.allSatisfy({ $0 != Int.max }) else { return nil }
        let span = Double(bw)
        // Back: the left edge reaches furthest left in the middle; the top and bottom rows sit to the right.
        let leftPoint = (avg(left, top) + avg(left, bottom)) / 2 - avg(left, mid)
        let rightPoint = avg(right, mid) - (avg(right, top) + avg(right, bottom)) / 2
        if leftPoint > span * 0.45, rightPoint < span * 0.25 { return .back }
        if rightPoint > span * 0.45, leftPoint < span * 0.25 { return .forward }
        return nil
    }

    /// "Go back" or "Go forward".
    public static func caption(_ d: Direction) -> String { d == .back ? "Go back" : "Go forward" }
}
