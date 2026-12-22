import CoreGraphics

/// A capture that shows nothing: what macOS hands back before Screen Recording is allowed (black or the bare
/// desktop colour). Such a picture is never a step.
public enum BlankShot {
    /// True when almost every pixel of a small grey copy is the same shade.
    public static func isBlank(_ image: CGImage) -> Bool {
        let w = 32, h = 20
        var px = [UInt8](repeating: 0, count: w * h)
        let ok = px.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return false }
        return isBlank(pixels: px)
    }

    /// The test on grey pixels: 97% within a few shades of the most common one.
    public static func isBlank(pixels: [UInt8]) -> Bool {
        guard !pixels.isEmpty else { return true }
        var hist = [Int](repeating: 0, count: 256)
        for p in pixels { hist[Int(p)] += 1 }
        let peak = hist.indices.max { hist[$0] < hist[$1] }!
        let near = (max(0, peak - 6)...min(255, peak + 6)).reduce(0) { $0 + hist[$1] }
        return Double(near) / Double(pixels.count) >= 0.97
    }
}
