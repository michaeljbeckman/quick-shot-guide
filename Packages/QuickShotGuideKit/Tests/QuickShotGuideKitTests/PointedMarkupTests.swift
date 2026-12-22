import Testing
import Foundation
import CoreGraphics
@testable import QuickShotGuideKit

/// "This", "that", "here" and "it" with nothing named or marked before mean the thing at the click.
@Suite struct PointedMarkupTests {
    static let page = ClickCaptionTests.page
    static let prefs = MarkPreferences(auto: .box, colorHex: "", spoken: true)
    static let onSave = CGPoint(x: 0.71, y: 0.85)       // the Save button's edge
    static let onNothing = CGPoint(x: 0.50, y: 0.65)    // empty space

    static func centre(_ m: Mark) -> CGPoint {
        CGPoint(x: (m.start.x + m.end.x) / 2, y: (m.start.y + m.end.y) / 2)
    }

    @Test func circleThisMeansTheClick() throws {
        let plan = SpokenMarkup.plan(spoken: "Circle this", text: Self.page, preferences: Self.prefs, hasClick: true, focus: Self.onSave)
        let mark = try #require(plan.marks.first)
        #expect(plan.marks.count == 1 && mark.kind == .circle)
        #expect(Self.page.lines[3].box.insetBy(dx: -0.05, dy: -0.05).contains(Self.centre(mark)))
        #expect(plan.missed.isEmpty)
        #expect(plan.caption == "Click Save")
    }

    @Test func boxItInGreen() throws {
        let plan = SpokenMarkup.plan(spoken: "box it in green", text: Self.page, preferences: Self.prefs, hasClick: true, focus: Self.onSave)
        let mark = try #require(plan.marks.first)
        #expect(mark.kind == .box && mark.color == "34C759")
        // A box takes the whole button.
        #expect(Self.page.controls[1].insetBy(dx: -0.03, dy: -0.03).contains(Self.centre(mark)))
    }

    @Test func arrowHere() throws {
        #expect(SpokenMarkup.request("arrow here")?.action == .mark(.arrow))
        #expect(SpokenMarkup.request("point there in blue")?.colorHex == "0A84FF")
        let plan = SpokenMarkup.plan(spoken: "Arrow here.", text: Self.page, preferences: Self.prefs, hasClick: true, focus: Self.onSave)
        #expect(plan.marks.first?.kind == .arrow)
        #expect(plan.missed.isEmpty)
    }

    @Test func blurThatBlursWhatIsUnderTheClick() throws {
        let row = CGPoint(x: 0.20, y: 0.21)
        let plan = SpokenMarkup.plan(spoken: "blur that", text: Self.page, preferences: Self.prefs, hasClick: true, focus: row)
        let blur = try #require(plan.blurs.first)
        #expect(blur.intersects(Self.page.lines[1].box))
        #expect(!blur.intersects(Self.page.lines[3].box))
    }

    @Test func nothingUnderTheClickStillMarksThePoint() throws {
        let plan = SpokenMarkup.plan(spoken: "circle here", text: Self.page, preferences: Self.prefs, hasClick: true, focus: Self.onNothing)
        let mark = try #require(plan.marks.first)
        #expect(hypot(Self.centre(mark).x - Self.onNothing.x, Self.centre(mark).y - Self.onNothing.y) < 0.06)
        #expect(plan.missed.isEmpty)
    }

    @Test func aNamedThingStillComesFirst() throws {
        // "Click Notifications, circle it": "it" is Notifications, even though the click was on Save.
        let plan = SpokenMarkup.plan(spoken: "Click Notifications, circle it", text: Self.page, preferences: Self.prefs, hasClick: true, focus: Self.onSave)
        let mark = try #require(plan.marks.first)
        #expect(Self.page.lines[1].box.insetBy(dx: -0.05, dy: -0.05).contains(Self.centre(mark)))
        #expect(plan.caption == "Click Notifications")
    }

    @Test func withoutAFocusNothingIsGuessed() {
        let plan = SpokenMarkup.plan(spoken: "circle this", text: Self.page, preferences: Self.prefs)
        #expect(plan.marks.isEmpty)
        #expect(plan.missed == ["it"])
    }

    /// iPhone and iPad: the last tap on the screenshot is the focus, and captions say "Tap".
    @Test func onIPhoneTheLastTapIsThis() throws {
        let plan = SpokenMarkup.plan(spoken: "Warning, this.", text: Self.page, preferences: Self.prefs, hasClick: false,
                                     focus: Self.onSave, actVerb: "Tap")
        let mark = try #require(plan.marks.first)
        #expect(mark.kind == .box && mark.color == "FF3B30")
        #expect(plan.caption == "Tap Save")
        #expect(ClickCaption.caption(at: Self.onSave, in: Self.page, app: nil, verb: "Tap") == "Tap Save")
        #expect(ClickCaption.hit(at: Self.onNothing, in: Self.page) == nil)   // no made-up caption from empty space
    }
}

