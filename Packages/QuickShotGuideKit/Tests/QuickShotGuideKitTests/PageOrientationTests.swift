import Testing
import CoreGraphics
@testable import QuickShotGuideKit

@Suite struct PageOrientationTests {
    func guide(_ steps: [Step]) -> Guide { Guide(title: "T", steps: steps) }
    func step(_ w: CGFloat, _ h: CGFloat, framing: CGRect? = nil) -> Step {
        var s = Step(imageFile: "a.png", pixelSize: CGSize(width: w, height: h), scale: 2)
        s.framing = framing
        return s
    }

    @Test func wholeMacWindowsGoSideways() {
        #expect(PageOrientation.automatic.isLandscape(for: guide([step(2880, 1800), step(3024, 1700), step(1200, 1400)])))
    }

    @Test func croppedPicturesStayUpright() {
        let crop = CGRect(x: 0.3, y: 0.2, width: 0.4, height: 0.5)
        #expect(!PageOrientation.automatic.isLandscape(for: guide([step(2880, 1800, framing: crop), step(2880, 1800, framing: crop)])))
    }

    @Test func phoneScreensStayUpright() {
        #expect(!PageOrientation.automatic.isLandscape(for: guide([step(1320, 2868), step(1320, 2868)])))
    }

    @Test func chosenWayWins() {
        let g = guide([step(2880, 1800)])
        #expect(!PageOrientation.portrait.isLandscape(for: g))
        #expect(PageOrientation.landscape.isLandscape(for: guide([step(1320, 2868)])))
        #expect(!PageOrientation.automatic.isLandscape(for: guide([])))
    }
}
