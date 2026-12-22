import Testing
import CoreGraphics
@testable import QuickShotGuideKit

@Suite struct BackChevronTests {
    /// A toolbar with one icon drawn at (60, 40) in a 1200 × 600 picture.
    func toolbar(_ draw: (CGContext) -> Void, dark: Bool = false) -> CGImage {
        let ctx = CGContext(data: nil, width: 1200, height: 600, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(dark ? CGColor(gray: 0.15, alpha: 1) : CGColor(gray: 0.96, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 1200, height: 600))
        ctx.setStrokeColor(dark ? CGColor(gray: 0.9, alpha: 1) : CGColor(gray: 0.25, alpha: 1))
        ctx.setFillColor(dark ? CGColor(gray: 0.9, alpha: 1) : CGColor(gray: 0.25, alpha: 1))
        ctx.setLineWidth(3)
        ctx.setLineCap(.round)
        draw(ctx)
        return ctx.makeImage()!
    }
    // CoreGraphics draws bottom-up: y 560 is 40 from the top.
    func chevron(_ ctx: CGContext, pointingLeft: Bool) {
        let x: CGFloat = 60, y: CGFloat = 560
        ctx.move(to: CGPoint(x: pointingLeft ? x + 6 : x - 6, y: y + 11))
        ctx.addLine(to: CGPoint(x: pointingLeft ? x - 6 : x + 6, y: y))
        ctx.addLine(to: CGPoint(x: pointingLeft ? x + 6 : x - 6, y: y - 11))
        ctx.strokePath()
    }
    let click = CGPoint(x: 60.0 / 1200, y: 40.0 / 600)

    @Test func backAndForward() {
        #expect(BackChevron.direction(in: toolbar { chevron($0, pointingLeft: true) }, at: click) == .back)
        #expect(BackChevron.direction(in: toolbar { chevron($0, pointingLeft: false) }, at: click) == .forward)
        #expect(BackChevron.direction(in: toolbar({ chevron($0, pointingLeft: true) }, dark: true), at: click) == .back)
    }

    @Test func otherIconsAreNotBack() {
        // A dot, a vertical bar, a box, nothing.
        #expect(BackChevron.direction(in: toolbar { $0.fillEllipse(in: CGRect(x: 54, y: 554, width: 12, height: 12)) }, at: click) == nil)
        #expect(BackChevron.direction(in: toolbar { $0.move(to: CGPoint(x: 60, y: 549)); $0.addLine(to: CGPoint(x: 60, y: 571)); $0.strokePath() }, at: click) == nil)
        #expect(BackChevron.direction(in: toolbar { $0.stroke(CGRect(x: 50, y: 550, width: 20, height: 20)) }, at: click) == nil)
        #expect(BackChevron.direction(in: toolbar { _ in }, at: click) == nil)
        // A chevron far from the click is not what was clicked.
        #expect(BackChevron.direction(in: toolbar { chevron($0, pointingLeft: true) }, at: CGPoint(x: 0.5, y: 0.5)) == nil)
    }
}
