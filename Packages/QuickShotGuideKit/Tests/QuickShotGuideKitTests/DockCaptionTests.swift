import Testing
import Foundation
import CoreGraphics
@testable import QuickShotGuideKit

@Suite struct DockCaptionTests {
    /// A 640 × 200 band round the Dock: the tooltip "Finder" above the clicked icon, a clock in the menu-less band.
    static let band = ShotText(lines: [
        ReadLine("Finder", box: CGRect(x: 0.46, y: 0.30, width: 0.08, height: 0.08)),
        ReadLine("Downloads", box: CGRect(x: 0.85, y: 0.05, width: 0.12, height: 0.06)),
    ])
    static let onIcon = CGPoint(x: 0.5, y: 0.75)

    @Test func theAppThatCameToTheFrontWins() {
        #expect(DockCaption.caption(activated: "Safari", text: Self.band, click: Self.onIcon) == "Open Safari.")
    }

    @Test func elseTheTooltipNamesIt() {
        #expect(DockCaption.caption(activated: nil, text: Self.band, click: Self.onIcon) == "Open Finder.")
        #expect(DockCaption.caption(activated: "  ", text: Self.band, click: Self.onIcon) == "Open Finder.")
    }

    @Test func elseTheDock() {
        #expect(DockCaption.caption(activated: nil, text: .empty, click: Self.onIcon) == "Click in the Dock.")
        // A label far to the side is another thing, not this icon's tooltip.
        #expect(DockCaption.tooltip(in: ShotText(lines: [Self.band.lines[1]]), above: CGPoint(x: 0.2, y: 0.75)) == nil)
        // A long line is not a tooltip.
        let long = ShotText(lines: [ReadLine("Your download finished in the background just now", box: CGRect(x: 0.2, y: 0.3, width: 0.6, height: 0.05))])
        #expect(DockCaption.tooltip(in: long, above: Self.onIcon) == nil)
    }

    /// The live run on build 20: Finder clicked in the Dock while Finder was already in front, so no app came to
    /// the front. The tooltip in the shot names it.
    @Test func dockShot() async throws {
        let url = try #require(Bundle.module.url(forResource: "dock-finder-made-up", withExtension: "png", subdirectory: "Fixtures"))
        let image = try #require(ImageProcessing.load(url: url))
        let text = await ShotTextReader.read(image)
        #expect(DockCaption.caption(activated: nil, text: text, click: CGPoint(x: 0.5, y: 0.795)) == "Open Finder.")
    }
}

