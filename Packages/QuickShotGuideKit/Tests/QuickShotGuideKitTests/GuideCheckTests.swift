import Testing
import Foundation
import CoreGraphics
@testable import QuickShotGuideKit

@Suite struct GuideCheckTests {
    static let page = ClickCaptionTests.page   // "Save" button at x 0.74, y 0.82

    static func with(_ save: ReadLine) -> ShotText {
        var lines = page.lines
        lines[3] = save
        return ShotText(lines: lines, controls: page.controls)
    }

    static var step: Step {
        var s = Step(imageFile: "s.png", pixelSize: CGSize(width: 100, height: 100), scale: 1)
        s.marks = [Mark(kind: .click, start: CGPoint(x: 0.78, y: 0.835))]
        s.short = "Click Save."
        return s
    }

    @Test func theTargetOfAStep() throws {
        let t = try #require(GuideCheck.target(of: Self.step, shotText: Self.page))
        #expect(t.label == "Save")
        // No click: the thing the caption names.
        var s = Self.step
        s.marks = []
        #expect(GuideCheck.target(of: s, shotText: Self.page)?.label == "Save")
    }

    @Test func verdicts() throws {
        let t = try #require(GuideCheck.target(of: Self.step, shotText: Self.page))
        #expect(GuideCheck.check(label: t.label, at: t.at, in: Self.page) == .ok)
        let moved = Self.with(ReadLine("Save", box: CGRect(x: 0.10, y: 0.90, width: 0.08, height: 0.03)))
        #expect(GuideCheck.check(label: t.label, at: t.at, in: moved) == .moved(label: "Save"))
        let renamed = Self.with(ReadLine("Save All", box: CGRect(x: 0.74, y: 0.82, width: 0.12, height: 0.03)))
        #expect(GuideCheck.check(label: t.label, at: t.at, in: renamed) == .renamed(from: "Save", to: "Save All"))
        let gone = Self.with(ReadLine("Cancel", box: CGRect(x: 0.74, y: 0.82, width: 0.10, height: 0.03)))
        #expect(GuideCheck.check(label: t.label, at: t.at, in: gone) == .missing(label: "Save"))
        #expect(GuideCheck.check(label: "Notifcations", at: nil, in: Self.page) == .renamed(from: "Notifcations", to: "Notifications"))
    }

    @Test func reviewsAndWhatToVerify() {
        #expect(GuideCheck.review(for: .ok) == nil)
        #expect(GuideCheck.review(for: .missing(label: "Save"))?.status == .missing)
        #expect(GuideCheck.review(for: .renamed(from: "Save", to: "Save All"))?.note == "“Save” is now called “Save All”.")
        #expect(GuideCheck.whatToVerify(Self.step, label: "Save", app: "Ledgerly") == "“Save” in Ledgerly, bottom right")
        #expect(GuideCheck.placeName(CGPoint(x: 0.5, y: 0.5)) == "middle")
        #expect(GuideCheck.placeName(CGPoint(x: 0.1, y: 0.1)) == "top left")
    }

    /// Whole pictures: the Create PR capture against itself, and against a different page.
    @Test func wholePictures() async throws {
        func load(_ n: String) async throws -> ShotText {
            let url = try #require(Bundle.module.url(forResource: n, withExtension: "png", subdirectory: "Fixtures"))
            return await ShotTextReader.read(try #require(ImageProcessing.load(url: url)))
        }
        let pr = try await load("create-pr-made-up")
        var step = Self.step
        step.marks = [Mark(kind: .click, start: CGPoint(x: 0.59, y: 0.765))]
        step.short = "Click Create PR."
        let t = try #require(GuideCheck.target(of: step, shotText: pr))
        #expect(t.label == "Create PR")   // the divider read as a trailing "I" is trimmed by the caption's wording
        #expect(GuideCheck.check(label: t.label, at: t.at, in: pr) == .ok)
        let other = try await load("settings-made-up")
        #expect(GuideCheck.check(label: t.label, at: t.at, in: other) == .missing(label: t.label))
    }

    @Test func reviewsSurviveSavingAndOldStepsLoad() throws {
        var s = Self.step
        s.review = StepReview(status: .moved, note: "x", source: "check", date: Date(timeIntervalSince1970: 1))
        let again = try JSONDecoder().decode(Step.self, from: JSONEncoder().encode(s))
        #expect(again.review == s.review)
        let old = #"{"id":"6A0A6C4E-5E8A-4E57-9E26-4A7E1B0B2C11","imageFile":"a.png","pixelSize":[1,1],"scale":1,"spoken":""}"#
        #expect(try JSONDecoder().decode(Step.self, from: Data(old.utf8)).review == nil)
    }

    @Test func theSkillSaysWhatToCheckAndWhatNeedsReview() {
        var g = Guide(title: "Save a Draft", appName: "Ledgerly")
        g.tags = ["finance"]
        var step = Self.step
        step.full = "Click Save."
        step.review = StepReview(status: .renamed, note: "“Save” is now called “Save All”.", source: "check")
        g.steps = [step]
        let md = SkillExporter.markdown(g)
        #expect(md.contains("   - Check first: “Save” in Ledgerly, bottom right."))
        #expect(md.contains("   - Needs review: “Save” is now called “Save All”."))
        #expect(md.contains("- Tags: finance"))
    }

    @Test func agentReviewFiles() {
        let ok = AgentReview.parse(Data(#"{"guide":"save-a-draft","step":2,"note":"  The Save button is now in the File menu. ","date":"2026-11-28T23:00:00Z"}"#.utf8))
        #expect(ok?.guide == "save-a-draft" && ok?.step == 2 && ok?.note == "The Save button is now in the File menu.")
        #expect(ok?.stepReview.status == .reported && ok?.stepReview.source == "agent")
        #expect(AgentReview.parse(Data(#"{"guide":"x","step":0,"note":"n"}"#.utf8)) == nil)
        #expect(AgentReview.parse(Data(#"{"guide":"x","step":1,"note":"  "}"#.utf8)) == nil)
        #expect(AgentReview.parse(Data("not json".utf8)) == nil)
    }
}

