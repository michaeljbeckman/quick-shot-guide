import SwiftUI

/// Quick Shot Guide's look: the system's own. Liquid Glass surfaces, SF Pro, near-monochrome text, and one restrained
/// colour, the red of recording. No background art. Light and dark follow the Mac or the device.
public enum QuickTheme {
    /// Text.
    public static let text = Color.primary
    /// Quieter text.
    public static let muted = Color.secondary
    /// Hairlines.
    public static let line = Color.primary.opacity(0.08)
    /// A raised surface on glass (thumbnails waiting to draw).
    public static let surface = Color.primary.opacity(0.06)
    /// Recording, the only colour.
    public static let record = Color.red

    /// Headings: SF Pro, semibold.
    public static func display(_ size: CGFloat) -> Font { .system(size: size, weight: .semibold) }
    public static func body(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font { .system(size: size, weight: weight) }

    /// The spring everything settles with.
    public static let spring = Animation.spring(response: 0.32, dampingFraction: 0.86)
}
