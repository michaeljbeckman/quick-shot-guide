import Testing
import Foundation
import CoreGraphics
@testable import QuickShotGuideKit

@Suite struct PasswordDotsTests {
    /// A dark field with `count` light dots, or a line of light "text" blocks of mixed widths.
    static func field(dots count: Int, text: Bool = false) -> CGImage {
        let ctx = CGContext(data: nil, width: 600, height: 120, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(gray: 0.08, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 600, height: 120))
        ctx.setFillColor(CGColor(gray: 0.92, alpha: 1))
        if text {
            var x = 20.0
            for wdt in [7.0, 12, 5, 9, 14, 6, 8, 11, 4, 10] { ctx.fill(CGRect(x: x, y: 52, width: wdt, height: 16)); x += wdt + 3 }
        } else {
            for i in 0..<count { ctx.fillEllipse(in: CGRect(x: 20 + Double(i) * 14, y: 55, width: 8, height: 8)) }
        }
        return ctx.makeImage()!
    }

    @Test func aRowOfDotsIsFound() throws {
        let found = PasswordDots.find(in: Self.field(dots: 12))
        let r = try #require(found.first)
        #expect(found.count == 1)
        #expect(r.minX < 20.0 / 600 && r.maxX > (20 + 11 * 14 + 8) / 600.0)
    }

    @Test func fewDotsOrTextAreNot() {
        #expect(PasswordDots.find(in: Self.field(dots: 3)).isEmpty)
        #expect(PasswordDots.find(in: Self.field(dots: 0, text: true)).isEmpty)
    }

    /// A made-up settings page rendered by Chrome: the password field is found, the email and buttons are not.
    @Test func realPasswordField() throws {
        let url = try #require(Bundle.module.url(forResource: "settings-made-up", withExtension: "png", subdirectory: "Fixtures"))
        let image = try #require(ImageProcessing.load(url: url))
        let found = PasswordDots.find(in: image)
        #expect(found.count == 1, "\(found)")
        let r = try #require(found.first)
        // The password field's dots: x 285–365, y 255–263 of 1280 × 800.
        #expect(r.midY > 0.30 && r.midY < 0.35, "\(r)")
        #expect(r.minX < 0.23 && r.maxX > 0.28, "\(r)")
    }

    /// Pictures with no password field: nothing is found.
    @Test func picturesWithoutPasswords() throws {
        for name in ["create-pr-made-up", "create-pr-twice-made-up"] {
            let url = try #require(Bundle.module.url(forResource: name, withExtension: "png", subdirectory: "Fixtures"))
            let image = try #require(ImageProcessing.load(url: url))
            #expect(PasswordDots.find(in: image).isEmpty, "\(name)")
        }
    }
}

