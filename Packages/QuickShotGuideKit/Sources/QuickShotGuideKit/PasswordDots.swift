import Foundation
import CoreGraphics

/// Finds password fields by their dots. Text recognition reads nothing at all for "••••••••", so the picture
/// itself is looked at: a row of six or more small, round, filled, same-sized blobs close together on one line.
public enum PasswordDots {
    /// Boxes round runs of password dots, in unit space (top-left origin), padded a little.
    public static func find(in image: CGImage) -> [CGRect] {
        // Work at most 1600 pixels wide: dots stay several pixels across, and it stays quick.
        let scale = min(1, 1600 / Double(max(image.width, 1)))
        let w = max(1, Int(Double(image.width) * scale)), h = max(1, Int(Double(image.height) * scale))
        var grey = [UInt8](repeating: 0, count: w * h)
        grey.withUnsafeMutableBytes { buffer in
            guard let ctx = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
            ctx.interpolationQuality = .high
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        // Light dots on a dark field and dark dots on a light one, looked for separately: the gaps between
        // dots stand out from the mean too, and would join the dots into one blob.
        let runs = dotRuns(components(grey, w, h, light: true)) + dotRuns(components(grey, w, h, light: false))
        return runs.map { r in
            CGRect(x: Double(r.minX) / Double(w), y: Double(r.minY) / Double(h), width: Double(r.width) / Double(w), height: Double(r.height) / Double(h))
                .insetBy(dx: -0.004, dy: -0.006)
                .intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        }
    }

    struct Blob { var box: CGRect; var area: Int }

    /// Small blobs that stand out from their surroundings (light on dark or dark on light).
    static func components(_ g: [UInt8], _ w: Int, _ h: Int, light: Bool) -> [Blob] {
        // Local mean over a 31 × 31 window, from an integral image.
        var integral = [Int](repeating: 0, count: (w + 1) * (h + 1))
        for y in 0..<h {
            var row = 0
            for x in 0..<w {
                row += Int(g[y * w + x])
                integral[(y + 1) * (w + 1) + x + 1] = integral[y * (w + 1) + x + 1] + row
            }
        }
        let r = 15
        var mask = [Bool](repeating: false, count: w * h)
        for y in 0..<h {
            let y0 = max(0, y - r), y1 = min(h, y + r + 1)
            for x in 0..<w {
                let x0 = max(0, x - r), x1 = min(w, x + r + 1)
                let sum = integral[y1 * (w + 1) + x1] - integral[y0 * (w + 1) + x1] - integral[y1 * (w + 1) + x0] + integral[y0 * (w + 1) + x0]
                let mean = sum / ((x1 - x0) * (y1 - y0))
                let d = Int(g[y * w + x]) - mean
                mask[y * w + x] = light ? d > 45 : d < -45
            }
        }
        // Connected components, keeping only small ones.
        var seen = [Bool](repeating: false, count: w * h)
        var blobs: [Blob] = []
        var stack: [Int] = []
        for start in 0..<(w * h) where mask[start] && !seen[start] {
            seen[start] = true
            stack.append(start)
            var minX = w, minY = h, maxX = 0, maxY = 0, area = 0
            var tooBig = false
            while let p = stack.popLast() {
                let x = p % w, y = p / w
                area += 1
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
                if maxX - minX > 40 || maxY - minY > 40 { tooBig = true }
                for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
                    let nx = x + dx, ny = y + dy
                    guard nx >= 0, ny >= 0, nx < w, ny < h else { continue }
                    let q = ny * w + nx
                    if mask[q] && !seen[q] { seen[q] = true; stack.append(q) }
                }
            }
            guard !tooBig else { continue }
            let bw = maxX - minX + 1, bh = maxY - minY + 1
            // A dot: 3 to 24 pixels across, nearly as wide as tall (a 0 is taller), and filled.
            // Two or three dots that touch (smoothing joins close ones) are split back into dots.
            guard (3...24).contains(bh), Double(area) / Double(bw * bh) > 0.72 else { continue }
            let pieces = max(1, Int((Double(bw) / Double(bh)).rounded()))
            guard pieces <= 3 else { continue }
            let pw = Double(bw) / Double(pieces)
            guard pw / Double(bh) > 0.75, pw / Double(bh) < 1.34 else { continue }
            for k in 0..<pieces {
                blobs.append(Blob(box: CGRect(x: Double(minX) + Double(k) * pw, y: Double(minY), width: pw, height: Double(bh)), area: area / pieces))
            }
        }
        return blobs
    }

    /// Six or more dots of one size on one line, close together.
    static func dotRuns(_ blobs: [Blob]) -> [CGRect] {
        let sorted = blobs.sorted { ($0.box.midY, $0.box.minX) < ($1.box.midY, $1.box.minX) }
        var used = Set<Int>()
        var runs: [CGRect] = []
        for i in sorted.indices where !used.contains(i) {
            let seed = sorted[i]
            // Everything on the same line and about the same size, left to right.
            let line = sorted.indices.filter { j in
                !used.contains(j) && abs(sorted[j].box.midY - seed.box.midY) <= max(2, seed.box.height * 0.3)
                    && abs(sorted[j].box.width - seed.box.width) <= max(1.5, seed.box.width * 0.3)
                    && abs(sorted[j].box.height - seed.box.height) <= max(1.5, seed.box.height * 0.3)
            }.sorted { sorted[$0].box.minX < sorted[$1].box.minX }
            // Split where the spacing breaks.
            var run: [Int] = []
            func close() {
                if run.count >= 6 {
                    runs.append(run.dropFirst().reduce(sorted[run[0]].box) { $0.union(sorted[$1].box) })
                    used.formUnion(run)
                }
                run = []
            }
            for j in line {
                if let last = run.last {
                    // Close together: dots that smoothing joined and split back are not perfectly even, so only the gap counts.
                    let gap = sorted[j].box.minX - sorted[last].box.maxX
                    if gap < -1 || gap > sorted[last].box.width * 3 { close() }
                }
                run.append(j)
            }
            close()
        }
        return runs
    }
}
