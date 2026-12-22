import Testing
import Foundation
import CoreGraphics
@testable import QuickShotGuideKit

@Suite struct SpokenMarkupTests {
    /// A refund sheet: a title, an amount beside its label, an email, three reasons and a button in a control.
    static let shot = ShotText(lines: [
        ReadLine("Refund", box: CGRect(x: 0.05, y: 0.08, width: 0.30, height: 0.04)),
        ReadLine("Order #1042 · Dana Reyes", box: CGRect(x: 0.05, y: 0.13, width: 0.50, height: 0.02)),
        ReadLine("Total", box: CGRect(x: 0.05, y: 0.20, width: 0.10, height: 0.02)),
        ReadLine("$86.00", box: CGRect(x: 0.80, y: 0.20, width: 0.14, height: 0.02)),
        ReadLine("Receipt to dana@example.com", box: CGRect(x: 0.05, y: 0.25, width: 0.60, height: 0.02)),
        ReadLine("Damaged item", box: CGRect(x: 0.08, y: 0.40, width: 0.26, height: 0.02)),
        ReadLine("Wrong item", box: CGRect(x: 0.08, y: 0.45, width: 0.22, height: 0.02)),
        ReadLine("Issue Refund", box: CGRect(x: 0.36, y: 0.62, width: 0.28, height: 0.025)),
        ReadLine("Wi-Fi", box: CGRect(x: 0.08, y: 0.80, width: 0.10, height: 0.02)),
    ], controls: [CGRect(x: 0.05, y: 0.595, width: 0.90, height: 0.075), CGRect(x: 0.30, y: 0.60, width: 0.40, height: 0.065)])
    static let prefs = MarkPreferences(auto: .box, colorHex: "", spoken: true)

    @Test func readsMarkupClauses() {
        #expect(SpokenMarkup.request("circle Save in red") == MarkRequest(action: .mark(.circle), target: "Save", colorHex: "FF3B30", number: nil, certain: true, named: false))
        #expect(SpokenMarkup.request("put a blue box around the Issue Refund button")?.target == "Issue Refund button")
        #expect(SpokenMarkup.withoutKind("Issue Refund button") == "Issue Refund")
        #expect(SpokenMarkup.locate("Issue Refund button", in: Self.shot)?.line == 7)
        #expect(SpokenMarkup.locate("Damaged item", in: Self.shot)?.whole == true)
        #expect(SpokenMarkup.request("put a blue box around the Issue Refund button")?.colorHex == "0A84FF")
        #expect(SpokenMarkup.request("and then number it two") == MarkRequest(action: .mark(.number), target: "", colorHex: nil, number: 2, certain: true, named: false))
        #expect(SpokenMarkup.request("blur the email")?.action == .blur)
        #expect(SpokenMarkup.request("point to Wrong item")?.action == .mark(.arrow))
        #expect(SpokenMarkup.request("make it green")?.action == .recolor)
        #expect(SpokenMarkup.request("Tap Refund") == nil)
        #expect(SpokenMarkup.request("Pick a reason") == nil)
        #expect(SpokenMarkup.request("highlight the cells you want")?.certain == false)
    }

    @Test func findsWhatWasNamed() throws {
        let button = try #require(TargetFinder.find("issue refund", in: Self.shot))
        #expect(button.line == 7)
        // The page title, not the button, is what "Refund" alone means: it is the whole of its line.
        #expect(TargetFinder.find("Refund", in: Self.shot)?.line == 0)
        #expect(TargetFinder.find("wifi", in: Self.shot)?.line == 8)
        #expect(TargetFinder.find("damaged items", in: Self.shot)?.line == 5)
        #expect(TargetFinder.find("damaged items", in: Self.shot, fuzzy: false) == nil)
        #expect(TargetFinder.find("Reyes", in: Self.shot)?.words == 4..<5)
        #expect(TargetFinder.find("Subscribe", in: Self.shot) == nil)
        #expect(TargetFinder.control(around: button.box, in: Self.shot.controls) == Self.shot.controls[1])
    }

    /// "Blur the developer name, Harbor Works." once blurred nothing and left "Harbor Works." as the caption.
    @Test func aNameAfterACommaIsWhatWasMeant() {
        let plan = SpokenMarkup.plan(spoken: "Blur the customer name, Dana Reyes.", text: Self.shot, preferences: Self.prefs)
        #expect(plan.blurs.count == 1)
        #expect(plan.missed.isEmpty)
        #expect(plan.caption.isEmpty)
        let circled = SpokenMarkup.plan(spoken: "Circle the reason, wrong item.", text: Self.shot, preferences: Self.prefs)
        #expect(circled.marks.count == 1)
        #expect(circled.missed.isEmpty)
        // Not a name on the screen: still missed, and the words stay in the caption.
        let other = SpokenMarkup.plan(spoken: "Blur the customer name, then tap Refund.", text: Self.shot, preferences: Self.prefs)
        #expect(other.missed == ["customer name"])
        #expect(other.caption == "Tap Refund.")
    }

    @Test func followsSpokenMarkupAndTakesItOutOfTheCaption() {
        let plan = SpokenMarkup.plan(spoken: "Pick a reason and tap Issue Refund, circle Issue Refund in red, number it two, and blur the email.",
                                     text: Self.shot, preferences: Self.prefs)
        #expect(plan.caption == "Pick a reason and tap Issue Refund")
        #expect(plan.marks.map(\.kind) == [.circle, .number])
        #expect(plan.marks[0].color == "FF3B30")
        #expect(plan.marks[1].number == 2)
        #expect(plan.blurs.count == 1)
        #expect(plan.missed.isEmpty)
        // The email is the last word of its line.
        #expect(plan.blurs[0].minX > 0.25 && plan.blurs[0].maxX > 0.6)
    }

    @Test func marksTheThingTheStepNamesWhenNothingIsAsked() {
        let plan = SpokenMarkup.plan(spoken: "Pick a reason and tap Issue Refund.", text: Self.shot, preferences: Self.prefs)
        #expect(plan.caption == "Pick a reason and tap Issue Refund.")
        #expect(plan.marks.count == 1)
        #expect(plan.marks[0].kind == .box)
        // The box goes round the button, not just its words.
        #expect(plan.marks[0].start.x < 0.31 && plan.marks[0].end.x > 0.69)

        let off = SpokenMarkup.plan(spoken: "Tap Issue Refund.", text: Self.shot, preferences: MarkPreferences(auto: .off))
        #expect(off.marks.isEmpty)
        let clicked = SpokenMarkup.plan(spoken: "Tap Issue Refund.", text: Self.shot, preferences: Self.prefs, hasClick: true)
        #expect(clicked.marks.isEmpty)
        let nothing = SpokenMarkup.plan(spoken: "Wait for the page to load.", text: Self.shot, preferences: Self.prefs)
        #expect(nothing.marks.isEmpty && nothing.caption == "Wait for the page to load.")
    }

    @Test func aNamedLabelBlursTheValueBesideIt() {
        let plan = SpokenMarkup.plan(spoken: "Check the amount. Blur the total.", text: Self.shot, preferences: MarkPreferences(auto: .off))
        #expect(plan.caption == "Check the amount.")
        #expect(plan.blurs.count == 1)
        #expect(plan.blurs[0].minX > 0.7)
        let name = SpokenMarkup.plan(spoken: "Blur Dana Reyes", text: Self.shot, preferences: MarkPreferences(auto: .off))
        #expect(name.blurs.count == 1 && name.caption.isEmpty)
    }

    @Test func wordsThatOnlySoundLikeMarkupStayInTheCaption() {
        let plan = SpokenMarkup.plan(spoken: "Highlight the cells you want, then press Delete.", text: Self.shot, preferences: MarkPreferences(auto: .off))
        #expect(plan.caption == "Highlight the cells you want, then press Delete.")
        #expect(plan.isEmpty)
        let missed = SpokenMarkup.plan(spoken: "Tap Wrong item, circle Subscribe", text: Self.shot, preferences: MarkPreferences(auto: .off))
        #expect(missed.caption == "Tap Wrong item")
        #expect(missed.missed == ["Subscribe"])
        let quiet = SpokenMarkup.plan(spoken: "Tap Wrong item, circle Save", text: Self.shot, preferences: MarkPreferences(auto: .off, spoken: false))
        #expect(quiet.caption == "Tap Wrong item, circle Save" && quiet.isEmpty)
    }

    @Test func namesTheThingsAStepActsOn() {
        #expect(SpokenMarkup.namedThings(in: "Open Counter and tap Orders.") == [["Orders"], ["Counter"]])
        #expect(SpokenMarkup.namedThings(in: "Go to the Schedule tab to check cover").last == ["Schedule"])
        #expect(SpokenMarkup.namedThings(in: "Click New Invoice, then choose Every Week!").first?.first == "Every Week")
        #expect(SpokenMarkup.namedThings(in: "Wait a moment.").isEmpty)
    }

    @Test func marksKeepInsideTheScreenshot() {
        let edge = CGRect(x: 0.9, y: 0.92, width: 0.09, height: 0.05)
        for kind in MarkKind.allCases {
            let m = SpokenMarkup.mark(kind, on: edge, color: "", number: 3)
            #expect(m.color == nil)
            for p in [m.start, m.end] { #expect(p.x >= 0 && p.x <= 1 && p.y >= 0 && p.y <= 1) }
        }
    }
}
