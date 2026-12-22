import Foundation
import CoreGraphics

/// Which way a guide's pages face. Automatic looks at the pictures as they will be shown (after framing):
/// when most are clearly wide, as whole Mac windows are, pages turn sideways so the pictures stay big;
/// tall or cropped pictures keep pages upright.
public enum PageOrientation: String, CaseIterable, Sendable {
    case automatic, portrait, landscape

    public func isLandscape(for guide: Guide) -> Bool {
        switch self {
        case .portrait: false
        case .landscape: true
        case .automatic: Self.prefersLandscape(guide)
        }
    }

    /// Wider than this reads better on a sideways page.
    static let wide: CGFloat = 1.45

    public static func prefersLandscape(_ guide: Guide) -> Bool {
        let aspects = guide.steps.compactMap { step -> CGFloat? in
            guard step.pixelSize.width > 0, step.pixelSize.height > 0 else { return nil }
            let f = Framing.visible(step) ?? CGRect(x: 0, y: 0, width: 1, height: 1)
            let w = step.pixelSize.width * f.width, h = step.pixelSize.height * f.height
            return h > 0 ? w / h : nil
        }
        guard !aspects.isEmpty else { return false }
        let wideCount = aspects.filter { $0 >= wide }.count
        return Double(wideCount) / Double(aspects.count) > 0.5
    }
}
