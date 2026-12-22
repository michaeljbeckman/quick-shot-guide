import Testing
import Foundation
import CoreGraphics
@testable import QuickShotGuideKit

/// The first real-voice test, on a window with a "Create PR" button. The recogniser
/// heard "Red Circle around create PR." and no circle was drawn (that capture was made by the old 1.0 (5)
/// app, but build 12 missed it too). Build 13 reads markup with no verb and with no comma before it.
@Suite struct SpokenMarkupRealVoiceTests {
    static let shot = ShotText(lines: [
        ReadLine("Pull requests", box: CGRect(x: 0.05, y: 0.08, width: 0.30, height: 0.04)),
        ReadLine("Ready to merge into main", box: CGRect(x: 0.05, y: 0.30, width: 0.45, height: 0.03)),
        ReadLine("Create PR", box: CGRect(x: 0.58, y: 0.59, width: 0.12, height: 0.03)),
        ReadLine("Cancel", box: CGRect(x: 0.40, y: 0.59, width: 0.10, height: 0.03)),
    ], controls: [CGRect(x: 0.56, y: 0.58, width: 0.18, height: 0.055)])
    static let prefs = MarkPreferences(auto: .box, colorHex: "", spoken: true)

    static func redCircles(_ plan: MarkPlan) -> Int {
        plan.marks.filter { $0.kind == .circle && $0.color == "FF3B30" }.count
    }

    @Test func circleCreatePRInRedWorks() {
        let plan = SpokenMarkup.plan(spoken: "Circle Create PR in red.", text: Self.shot, preferences: Self.prefs)
        #expect(Self.redCircles(plan) == 1)
        // Markup alone still leaves a caption, in the words on the screen.
        #expect(plan.caption == "Click Create PR")
    }

    @Test func withACommaItWorks() {
        let plan = SpokenMarkup.plan(spoken: "Click Create PR, circle it in red.", text: Self.shot, preferences: Self.prefs)
        #expect(Self.redCircles(plan) == 1)
        #expect(plan.caption == "Click Create PR")
    }

    /// Exactly what the recogniser heard: markup with no verb.
    @Test func heardWithNoVerb() {
        let plan = SpokenMarkup.plan(spoken: "Red Circle around create PR.", text: Self.shot, preferences: Self.prefs)
        #expect(Self.redCircles(plan) == 1)
        #expect(plan.caption == "Click Create PR")
        #expect(plan.missed.isEmpty)
    }

    /// The recogniser often leaves out the comma.
    @Test func withoutTheComma() {
        let plan = SpokenMarkup.plan(spoken: "Click Create PR circle it in red", text: Self.shot, preferences: Self.prefs)
        #expect(Self.redCircles(plan) == 1)
        #expect(plan.caption == "Click Create PR")
        let boxed = SpokenMarkup.plan(spoken: "Click Create PR box it in blue", text: Self.shot, preferences: Self.prefs)
        #expect(boxed.marks.count == 1 && boxed.marks.first?.kind == .box && boxed.marks.first?.color == "0A84FF")
        #expect(boxed.caption == "Click Create PR")
    }

    @Test func markupWithNoVerb() {
        #expect(SpokenMarkup.request("Red circle around Create PR") == MarkRequest(action: .mark(.circle), target: "Create PR", colorHex: "FF3B30", number: nil, certain: true, named: false))
        #expect(SpokenMarkup.request("a red box around Save")?.action == .mark(.box))
        #expect(SpokenMarkup.request("a red box around Save")?.colorHex == "FF3B30")
        #expect(SpokenMarkup.request("arrow to Refund")?.action == .mark(.arrow))
        #expect(SpokenMarkup.request("circle around the Cancel button in green")?.colorHex == "34C759")
        let plan = SpokenMarkup.plan(spoken: "Box around Cancel.", text: Self.shot, preferences: Self.prefs, actVerb: "Tap")
        #expect(plan.marks.count == 1 && plan.marks.first?.kind == .box)
        #expect(plan.caption == "Tap Cancel")
    }

    /// Words that only look like markup stay in the caption, and nothing extra is cut.
    @Test func ordinaryWordsAreNotCut() {
        for said in ["Click the circle icon", "Open the Box app", "Tap a box to choose it", "Pick your outline style",
                     "Use this highlight colour", "Click Save to blur the background"] {
            #expect(SpokenMarkup.clauses(said).count == 1, "\(said)")
            #expect(!SpokenMarkup.asksForMarkup(said), "\(said)")
        }
        #expect(SpokenMarkup.request("The circle around the logo is the brand mark") == nil)
        #expect(SpokenMarkup.clauses("Click Create PR circle it in red").map(\.body) == ["Click Create PR", "circle it in red"])
        #expect(SpokenMarkup.clauses("Select Total highlight it").map(\.body) == ["Select Total", "highlight it"])
        #expect(SpokenMarkup.clauses("Open Settings point to Wi-Fi").map(\.body) == ["Open Settings", "point to Wi-Fi"])
    }

    /// A shape word said on its own: the recogniser puts a comma or "and" after the pause.
    @Test func aBareShapeJoinsTheNextWords() {
        #expect(SpokenMarkup.clauses("Circle, create PR in red.").map(\.body) == ["Circle create PR in red."])
        #expect(SpokenMarkup.clauses("Circle and create PR in red.").map(\.body) == ["Circle create PR in red."])
        #expect(SpokenMarkup.clauses("Click Save, box uh the total").map(\.body) == ["Click Save", "box the total"])
        // "circle" that does not start a clause is left alone.
        #expect(SpokenMarkup.clauses("Click the circle, then press Save").map(\.body) == ["Click the circle", "press Save"])
        let plan = SpokenMarkup.plan(spoken: "Circle and Cancel", text: Self.shot, preferences: Self.prefs)
        #expect(plan.marks.count == 1 && plan.marks.first?.kind == .circle)
    }

    @Test func noiseBeforeTheNameIsDropped() {
        #expect(SpokenMarkup.locate("and create PR", in: Self.shot)?.line == 2)
        #expect(SpokenMarkup.locate("uh the Cancel button", in: Self.shot)?.line == 3)
        #expect(SpokenMarkup.locate("and nothing here", in: Self.shot) == nil)
    }

    /// A made-up capture with two Create PR buttons, read with Vision. Every way the
    /// recogniser wrote "circle Create PR in red" must put one red circle on a Create PR button.
    @Test func everyWayItWasHeard() async throws {
        let url = try #require(Bundle.module.url(forResource: "create-pr-made-up", withExtension: "png", subdirectory: "Fixtures"))
        let image = try #require(ImageProcessing.load(url: url))
        let text = await ShotTextReader.read(image)
        let button = try #require(TargetFinder.find("Create PR", in: text))
        let said: [(String, [String])] = [
            ("Circle, create PR in red.", ["Click Create PR"]),
            ("Circle and create PR in red.", ["Click Create PR"]),
            ("Circle create PR in red", ["Click Create PR"]),
            ("circle on Create PR in red", ["Click Create PR"]),
            ("Red circle around create PR.", ["Click Create PR"]),
            ("Click Create PR circle it in red", ["Click Create PR"]),
            ("Click Create PR, circle it in red.", ["Click Create PR"]),
        ]
        for (words, captions) in said {
            let plan = SpokenMarkup.plan(spoken: words, text: text, preferences: Self.prefs)
            #expect(Self.redCircles(plan) == 1, "\(words)")
            #expect(plan.marks.count == 1, "\(words)")
            #expect(plan.missed.isEmpty, "\(words)")
            #expect(captions.contains(plan.caption), "\(words) → \(plan.caption)")
            // The circle is on a Create PR button, not on the sentence at the top that also says "Create PR".
            if let mark = plan.marks.first {
                let centre = CGPoint(x: (mark.start.x + mark.end.x) / 2, y: (mark.start.y + mark.end.y) / 2)
                #expect(centre.y > 0.45, "\(words): circle at \(centre)")
                #expect(abs(centre.x - button.box.midX) < 0.15, "\(words): circle at \(centre)")
            }
        }
    }

    /// A build 14 test: a captured chat message that says "Create PR" twice,
    /// once mid-sentence and once at the start of the next line, and no button. The step got a circle but
    /// no caption. The one nearest the pointer is marked, and the step says "Click Create PR".
    static let twice = ShotText(lines: [
        ReadLine("Until the old copy is gone, Spotlight or the Dock may still open the earlier version of the app. The build",
                 box: CGRect(x: 0.02, y: 0.30, width: 0.95, height: 0.04)),
        ReadLine("14 window that's open now is the right one for the voice test: press drag over Create PR, and say circle",
                 box: CGRect(x: 0.02, y: 0.36, width: 0.95, height: 0.04)),
        ReadLine("Create PR in red.", box: CGRect(x: 0.02, y: 0.42, width: 0.18, height: 0.04)),
    ])

    @Test func sameWordsTwiceNearestWins() {
        let left = SpokenMarkup.plan(spoken: "Circle Create PR in red.", text: Self.twice, preferences: Self.prefs, focus: CGPoint(x: 0.08, y: 0.44))
        #expect(Self.redCircles(left) == 1)
        #expect(left.caption == "Click Create PR")
        let leftX = left.marks.first.map { ($0.start.x + $0.end.x) / 2 } ?? 1
        #expect(leftX < 0.3)
        let right = SpokenMarkup.plan(spoken: "Circle Create PR in red.", text: Self.twice, preferences: Self.prefs, focus: CGPoint(x: 0.66, y: 0.38))
        #expect(Self.redCircles(right) == 1)
        let rightX = right.marks.first.map { ($0.start.x + $0.end.x) / 2 } ?? 0
        #expect(rightX > 0.4)
    }

    /// A blur alone is not something to click: no caption is made up for it.
    @Test func blurAloneMakesNoCaption() {
        let plan = SpokenMarkup.plan(spoken: "Blur Cancel", text: Self.shot, preferences: Self.prefs)
        #expect(plan.blurs.count == 1)
        #expect(plan.caption.isEmpty)
    }

    /// A made-up capture of a chat message that says "Create PR" twice, both inside
    /// sentences, no button. Neither is the whole of its line, so the one nearest the pointer wins.
    @Test func inSentenceMatchesGoByNearness() async throws {
        let url = try #require(Bundle.module.url(forResource: "create-pr-twice-made-up", withExtension: "png", subdirectory: "Fixtures"))
        let image = try #require(ImageProcessing.load(url: url))
        let text = await ShotTextReader.read(image)
        let centre = SpokenMarkup.plan(spoken: "Circle Create PR in red.", text: text, preferences: Self.prefs, focus: CGPoint(x: 0.5, y: 0.5))
        #expect(centre.caption == "Click Create PR")
        let mark = try #require(centre.marks.first)
        // The end of line 2 ("…drag over Create PR, and say …"), not the start of line 3.
        #expect((mark.start.x + mark.end.x) / 2 > 0.5, "circle at \(mark.start)-\(mark.end)")
        let left = SpokenMarkup.plan(spoken: "Circle Create PR in red.", text: text, preferences: Self.prefs, focus: CGPoint(x: 0.1, y: 0.42))
        let other = try #require(left.marks.first)
        #expect((other.start.x + other.end.x) / 2 < 0.3, "circle at \(other.start)-\(other.end)")
    }

    @Test func aStrayTailFromADividerGoes() {
        #expect(SpokenMarkup.trimmingStrayTail("Create PRI", named: "create PR") == "Create PR")
        #expect(SpokenMarkup.trimmingStrayTail("Create PR", named: "create PR") == "Create PR")
        #expect(SpokenMarkup.trimmingStrayTail("Save All", named: "Save Al") == "Save All")   // a real word stays
        #expect(SpokenMarkup.trimmingStrayTail("Wi-Fi", named: "wifi") == "Wi-Fi")
    }
}

