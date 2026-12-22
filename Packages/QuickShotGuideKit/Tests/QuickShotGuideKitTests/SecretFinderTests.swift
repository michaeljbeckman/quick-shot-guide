import Testing
import Foundation
import CoreGraphics
@testable import QuickShotGuideKit

/// The shared secret finder (Mac auto-blur and the iPhone and iPad walk) on real screenshots.
@Suite struct SecretFinderTests {
    static func load(_ n: String) throws -> CGImage {
        let url = try #require(Bundle.module.url(forResource: n, withExtension: "png", subdirectory: "Fixtures"))
        return try #require(ImageProcessing.load(url: url))
    }

    @Test func findsEverySecretOnTheMadeUpSettingsPage() async throws {
        let found = await SecretFinder.find(in: try Self.load("settings-made-up"))
        // Email (y ≈ 0.24), password dots (≈ 0.32), API key (≈ 0.47), one-time code (≈ 0.52).
        for y in [0.24, 0.32, 0.47, 0.52] {
            #expect(found.contains { $0.minY <= y && $0.maxY >= y }, "nothing blurred at y \(y): \(found)")
        }
        // The buttons stay readable.
        #expect(!found.contains { $0.contains(CGPoint(x: 0.27, y: 0.64)) })
    }

    @Test func blursNothingWhereThereIsNothingSecret() async throws {
        #expect(await SecretFinder.find(in: try Self.load("create-pr-made-up")).isEmpty)
    }
}
