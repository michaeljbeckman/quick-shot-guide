import Testing
import Foundation
import CoreGraphics
@testable import QuickShotGuideKit

@Suite struct ShotSimilarityTests {
    /// A grey picture with a dark block at `block`.
    static func picture(block: CGRect, size: CGSize = CGSize(width: 320, height: 200)) -> CGImage {
        let ctx = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(gray: 0.85, alpha: 1)); ctx.fill(CGRect(origin: .zero, size: size))
        ctx.setFillColor(CGColor(gray: 0.1, alpha: 1)); ctx.fill(block)
        return ctx.makeImage()!
    }

    @Test func theSameShotTwiceIsARepeat() {
        let a = ShotSimilarity.fingerprint(Self.picture(block: CGRect(x: 40, y: 40, width: 80, height: 40)))
        let b = ShotSimilarity.fingerprint(Self.picture(block: CGRect(x: 40, y: 40, width: 80, height: 40)))
        #expect(ShotSimilarity.difference(a, b) < 0.001)
        #expect(ShotSimilarity.isRepeat(previous: a, current: b, previousClick: CGPoint(x: 100, y: 100), click: CGPoint(x: 110, y: 108)))
    }

    @Test func aFarClickIsNotARepeat() {
        let a = ShotSimilarity.fingerprint(Self.picture(block: CGRect(x: 40, y: 40, width: 80, height: 40)))
        #expect(!ShotSimilarity.isRepeat(previous: a, current: a, previousClick: CGPoint(x: 100, y: 100), click: CGPoint(x: 140, y: 100)))
    }

    @Test func aChangedScreenIsNotARepeat() {
        let a = ShotSimilarity.fingerprint(Self.picture(block: CGRect(x: 40, y: 40, width: 80, height: 40)))
        let b = ShotSimilarity.fingerprint(Self.picture(block: CGRect(x: 180, y: 100, width: 100, height: 60)))
        #expect(ShotSimilarity.difference(a, b) > ShotSimilarity.threshold)
        #expect(!ShotSimilarity.isRepeat(previous: a, current: b, previousClick: .zero, click: .zero))
    }

    @Test func aSmallChangeIsStillARepeat() {
        // A caret blinking or a hover tint: a few pixels.
        let a = ShotSimilarity.fingerprint(Self.picture(block: CGRect(x: 40, y: 40, width: 80, height: 40)))
        let b = ShotSimilarity.fingerprint(Self.picture(block: CGRect(x: 40, y: 40, width: 82, height: 40)))
        #expect(ShotSimilarity.isRepeat(previous: a, current: b, previousClick: .zero, click: CGPoint(x: 5, y: 5)))
    }

    @Test func differentSizesNeverMatch() {
        #expect(ShotSimilarity.difference([1, 2], [1]) == 1)
    }
}
