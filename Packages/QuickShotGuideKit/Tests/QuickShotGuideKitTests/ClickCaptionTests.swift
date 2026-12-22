import Testing
import Foundation
import CoreGraphics
@testable import QuickShotGuideKit

@Suite struct ClickCaptionTests {
    /// A settings page: a title, a row, a sentence with a link in it, and a Save button in its control.
    static let page = ShotText(lines: [
        ReadLine("Account settings", box: CGRect(x: 0.05, y: 0.05, width: 0.40, height: 0.05)),
        ReadLine("Notifications", box: CGRect(x: 0.08, y: 0.20, width: 0.25, height: 0.03)),
        ReadLine("By saving you agree to the privacy policy and the terms of use.", box: CGRect(x: 0.08, y: 0.40, width: 0.80, height: 0.03)),
        ReadLine("Save", box: CGRect(x: 0.74, y: 0.82, width: 0.08, height: 0.03)),
    ], controls: [
        CGRect(x: 0.05, y: 0.18, width: 0.90, height: 0.07),   // the Notifications row
        CGRect(x: 0.70, y: 0.80, width: 0.16, height: 0.07),   // the Save button
    ])

    @Test func aButton() {
        // Clicked on the button's edge, not on its word: the label inside the button still wins.
        #expect(ClickCaption.caption(at: CGPoint(x: 0.71, y: 0.85), in: Self.page, app: "Notes") == "Click Save")
        #expect(ClickCaption.hit(at: CGPoint(x: 0.71, y: 0.85), in: Self.page)?.control == Self.page.controls[1])
    }

    @Test func aRow() {
        // The far right of the row, a long way from its text: the row is the control that holds the click.
        #expect(ClickCaption.caption(at: CGPoint(x: 0.90, y: 0.21), in: Self.page, app: nil) == "Click Notifications")
    }

    @Test func aLinkInsideASentence() {
        // On "privacy" in the middle of a long sentence: the words around it, not the whole sentence.
        let line = Self.page.lines[2]
        let privacy = try! #require(line.words.firstIndex { $0.text == "privacy" })
        let w = line.words[privacy].box
        let caption = ClickCaption.caption(at: CGPoint(x: w.midX, y: w.midY), in: Self.page, app: nil)
        #expect(caption.contains("privacy"))
        #expect(caption.split(separator: " ").count <= 1 + ClickCaption.maxWords)
        #expect(caption != "Click " + line.text)
    }

    @Test func nothingNear() {
        #expect(ClickCaption.caption(at: CGPoint(x: 0.50, y: 0.65), in: Self.page, app: "Safari") == "Click in Safari")
        #expect(ClickCaption.caption(at: CGPoint(x: 0.50, y: 0.65), in: Self.page, app: nil) == "Click here")
        #expect(ClickCaption.caption(at: CGPoint(x: 0.5, y: 0.5), in: .empty, app: " ") == "Click here")
    }

    @Test func nearButNotOn() {
        // Just below the title, within reach.
        #expect(ClickCaption.caption(at: CGPoint(x: 0.20, y: 0.13), in: Self.page, app: nil) == "Click Account settings")
    }

    @Test func longLabelsAreTrimmed() {
        let shot = ShotText(lines: [ReadLine("Export the whole guide as a PowerPoint file now please", box: CGRect(x: 0.1, y: 0.5, width: 0.8, height: 0.03))],
                            controls: [CGRect(x: 0.08, y: 0.48, width: 0.84, height: 0.07)])
        let caption = ClickCaption.caption(at: CGPoint(x: 0.5, y: 0.51), in: shot, app: nil)
        #expect(caption.split(separator: " ").count <= 1 + ClickCaption.maxWords)
    }

    @Test func punctuationOnlyIsNotALabel() {
        let shot = ShotText(lines: [ReadLine("•", box: CGRect(x: 0.5, y: 0.5, width: 0.02, height: 0.02))])
        #expect(ClickCaption.caption(at: CGPoint(x: 0.5, y: 0.5), in: shot, app: "Mail") == "Click in Mail")
    }

    /// A made-up capture: a click on the lower Create PR button (a split button with a chevron).
    @Test func splitCreatePRButton() async throws {
        let url = try #require(Bundle.module.url(forResource: "create-pr-made-up", withExtension: "png", subdirectory: "Fixtures"))
        let image = try #require(ImageProcessing.load(url: url))
        let text = await ShotTextReader.read(image)
        let button = try #require(TargetFinder.find("Create PR", in: text, focus: CGPoint(x: 0.6, y: 0.77)))
        let caption = ClickCaption.caption(at: CGPoint(x: button.box.midX, y: button.box.midY), in: text, app: "Claude")
        #expect(caption == "Click Create PR")
        // Just to the left of the words, still on the button.
        let edge = ClickCaption.caption(at: CGPoint(x: button.box.minX - 0.01, y: button.box.midY), in: text, app: "Claude")
        #expect(edge == "Click Create PR")
    }

    /// An icon read as text beside the label ("‹› Code" on GitHub's Code button) is left out.
    @Test func iconsAreNotLabels() {
        let shot = ShotText(lines: [ReadLine("‹› Code ⌄", box: CGRect(x: 0.66, y: 0.33, width: 0.08, height: 0.03))],
                            controls: [CGRect(x: 0.645, y: 0.32, width: 0.11, height: 0.05)])
        #expect(ClickCaption.caption(at: CGPoint(x: 0.69, y: 0.345), in: shot, app: nil) == "Click Code")
    }

    /// The same capture, said "Circle, create PR in red" with the click on the lower button: the lower one is circled.
    @Test func theClickedButtonIsTheOneMarked() async throws {
        let url = try #require(Bundle.module.url(forResource: "create-pr-made-up", withExtension: "png", subdirectory: "Fixtures"))
        let image = try #require(ImageProcessing.load(url: url))
        let text = await ShotTextReader.read(image)
        let prefs = MarkPreferences(auto: .box, colorHex: "", spoken: true)
        for click in [CGPoint(x: 0.59, y: 0.765), CGPoint(x: 0.59, y: 0.62)] {
            let plan = SpokenMarkup.plan(spoken: "Circle, create PR in red.", text: text, preferences: prefs, hasClick: true, focus: click)
            let mark = try #require(plan.marks.first)
            #expect(abs((mark.start.y + mark.end.y) / 2 - click.y) < 0.06, "click \(click) circle \(mark.start)-\(mark.end)")
            #expect(plan.caption == "Click Create PR", "\(plan.caption)")
        }
    }
}

