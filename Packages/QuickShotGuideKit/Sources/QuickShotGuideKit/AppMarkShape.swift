import CoreGraphics

/// The app's mark: the four corners of a capture frame around two numbered steps. One drawing, used by the menu
/// bar glyph and the iPhone and iPad app, in a 512-point square with a top-left origin.
public enum AppMarkShape {
    public static func path(steps: Bool = true) -> CGPath {
        let p = CGMutablePath()
        for x in [false, true] {
            for y in [false, true] {
                // One corner, mirrored into each quarter.
                let t = CGAffineTransform(a: x ? -1 : 1, b: 0, c: 0, d: y ? -1 : 1, tx: x ? 512 : 0, ty: y ? 512 : 0)
                let corner = CGMutablePath()
                corner.move(to: CGPoint(x: 68, y: 176))
                corner.addLine(to: CGPoint(x: 68, y: 116))
                corner.addArc(tangent1End: CGPoint(x: 68, y: 68), tangent2End: CGPoint(x: 116, y: 68), radius: 48)
                corner.addLine(to: CGPoint(x: 176, y: 68))
                p.addPath(corner.copy(strokingWithWidth: 48, lineCap: .round, lineJoin: .round, miterLimit: 10), transform: t)
            }
        }
        guard steps else { return p }
        for y in [202, 310] as [CGFloat] {
            p.addEllipse(in: CGRect(x: 140, y: y - 28, width: 56, height: 56))
            p.addRoundedRect(in: CGRect(x: 226, y: y - 22, width: 146, height: 44), cornerWidth: 22, cornerHeight: 22)
        }
        return p
    }
}
