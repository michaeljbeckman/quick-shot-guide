import Testing
import Foundation
import CoreGraphics
@testable import QuickShotGuideKit

@Suite struct MarkListTests {
    static let page = ClickCaptionTests.page

    @Test func describesWhatAMarkPointsAt() {
        let circle = Mark(kind: .circle, start: CGPoint(x: 0.72, y: 0.80), end: CGPoint(x: 0.84, y: 0.88), color: "FF3B30")
        #expect(MarkList.describe(circle, text: Self.page).line == "Circle · Red · Save")
        let arrow = Mark(kind: .arrow, start: CGPoint(x: 0.5, y: 0.5), end: CGPoint(x: 0.2, y: 0.215), color: "0A84FF")
        #expect(MarkList.describe(arrow, text: Self.page).line == "Arrow · Blue · Notifications")
        let badge = Mark(kind: .number, start: CGPoint(x: 0.7, y: 0.82), number: 3)
        #expect(MarkList.describe(badge, text: Self.page).line == "Number 3 · Red · Save")
        let nowhere = Mark(kind: .box, start: CGPoint(x: 0.4, y: 0.6), end: CGPoint(x: 0.5, y: 0.68), color: "34C759")
        #expect(MarkList.describe(nowhere, text: Self.page).line == "Box · Green")
    }

    @Test func paletteNames() {
        #expect(MarkColours.name(nil) == "Red")
        #expect(MarkColours.name("FF3B30") == "Red")
        #expect(MarkColours.name("ffcc00") == "Yellow")
        #expect(MarkColours.name("123456") == "#123456")
    }

    @Test func movingKeepsTheMarkOnThePicture() {
        let m = Mark(kind: .box, start: CGPoint(x: 0.8, y: 0.1), end: CGPoint(x: 0.9, y: 0.2))
        let moved = m.offset(dx: 0.3, dy: -0.5)
        #expect(abs(moved.end.x - 1) < 0.0001 && abs(moved.start.y) < 0.0001)
        #expect(abs((moved.end.x - moved.start.x) - 0.1) < 0.0001)   // same size
        let small = m.offset(dx: -0.1, dy: 0.1)
        #expect(abs(small.start.x - 0.7) < 0.0001 && abs(small.start.y - 0.2) < 0.0001)
    }
}
