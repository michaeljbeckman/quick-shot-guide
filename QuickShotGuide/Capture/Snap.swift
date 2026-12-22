import CoreGraphics

/// Finds the things in a screenshot a mark is likely to mean: lines of text and box-shaped controls
/// (buttons, fields, panels). See `ShotReader`.
nonisolated enum SnapFinder {
    /// Rectangles in the screenshot's unit space (0...1, top-left origin).
    static func find(in image: CGImage) async -> [CGRect] {
        await ShotReader.read(image, snap: true, blur: false).snapTargets
    }
}
