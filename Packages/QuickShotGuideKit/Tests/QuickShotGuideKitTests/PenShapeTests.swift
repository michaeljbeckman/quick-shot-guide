import Testing
import CoreGraphics
import Foundation
@testable import QuickShotGuideKit

@Suite struct PenShapeTests {
    func loop(cx: CGFloat, cy: CGFloat, r: CGFloat, wobble: CGFloat = 0.004) -> [CGPoint] {
        (0...40).map { i in
            let t = CGFloat(i) / 40 * 2 * .pi
            let w = (i % 3 == 0 ? wobble : -wobble)
            return CGPoint(x: cx + (r + w) * cos(t), y: cy + (r + w) * sin(t))
        }
    }

    @Test func aRoughLoopIsACircle() throws {
        let r = try #require(PenShape.recognize(loop(cx: 0.5, cy: 0.5, r: 0.1)))
        #expect(r.kind == .circle)
        #expect(abs(r.start.x - 0.4) < 0.02 && abs(r.end.y - 0.6) < 0.02)
    }

    @Test func aRoughRectangleIsABox() throws {
        var pts: [CGPoint] = []
        for i in 0...10 { pts.append(CGPoint(x: 0.2 + 0.03 * CGFloat(i), y: 0.30 + (i % 2 == 0 ? 0.002 : -0.002))) }
        for i in 0...10 { pts.append(CGPoint(x: 0.5, y: 0.30 + 0.02 * CGFloat(i))) }
        for i in 0...10 { pts.append(CGPoint(x: 0.5 - 0.03 * CGFloat(i), y: 0.5)) }
        for i in 0...10 { pts.append(CGPoint(x: 0.2, y: 0.5 - 0.02 * CGFloat(i))) }
        #expect(try #require(PenShape.recognize(pts)).kind == .box)
    }

    @Test func aStraightLineIsAnArrowToWhereItEnded() throws {
        let pts = (0...20).map { CGPoint(x: 0.2 + 0.02 * CGFloat($0), y: 0.6 + ($0 % 2 == 0 ? 0.003 : 0)) }
        let r = try #require(PenShape.recognize(pts))
        #expect(r.kind == .arrow)
        #expect(r.end.x > r.start.x)
    }

    @Test func aScribbleOrADotIsHandledQuietly() {
        #expect(PenShape.recognize([CGPoint(x: 0.5, y: 0.5), CGPoint(x: 0.5005, y: 0.5)]) == nil)
        let zigzag = (0...20).map { CGPoint(x: 0.2 + 0.02 * CGFloat($0), y: $0 % 2 == 0 ? 0.4 : 0.55) }
        #expect(PenShape.recognize(zigzag)?.kind == .circle)
    }
}
