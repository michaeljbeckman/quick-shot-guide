import Foundation
import CoreGraphics

/// Whether a click's screenshot is a repeat of the step before (a misclick, or a click that changed nothing).
public enum ShotSimilarity {
    /// A screenshot shrunk to 32 × 32 grey pixels.
    public static func fingerprint(_ image: CGImage) -> [UInt8] {
        let side = 32
        var pixels = [UInt8](repeating: 0, count: side * side)
        pixels.withUnsafeMutableBytes { buffer in
            guard let ctx = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
            ctx.interpolationQuality = .medium
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        }
        return pixels
    }

    /// The mean difference between two fingerprints, 0 (same) to 1.
    public static func difference(_ a: [UInt8], _ b: [UInt8]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 1 }
        let total = zip(a, b).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
        return Double(total) / Double(a.count * 255)
    }

    public static let threshold = 0.015
    public static let clickDistance: CGFloat = 20

    /// A repeat: nearly the same picture (under 1.5% different) and a click within 20 points of the last one.
    public static func isRepeat(previous: [UInt8], current: [UInt8], previousClick: CGPoint, click: CGPoint) -> Bool {
        hypot(previousClick.x - click.x, previousClick.y - click.y) <= clickDistance && difference(previous, current) < threshold
    }
}
