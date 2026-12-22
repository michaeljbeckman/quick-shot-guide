import Testing
import Foundation
import CoreGraphics
@testable import QuickShotGuideKit

/// Build 3: every screenshot gets the same space, one font can be chosen for a whole guide,
/// and a guide that moves between apps says so.
struct PlacementFontAndAppTests {
    private func guide(_ sizes: [CGSize], apps: [String?] = []) -> Guide {
        var g = Guide(title: "Test", layout: GuideLayout.stack.rawValue)
        g.steps = sizes.enumerated().map { i, s in
            var step = Step(imageFile: "\(i).png", pixelSize: CGSize(width: s.width * 2, height: s.height * 2), scale: 2,
                            spoken: "Click here.")
            if apps.indices.contains(i) { step.app = apps[i] }
            return step
        }
        return g
    }

    private func pages(_ g: Guide, look: String = StyleID.clean) -> [LaidOutPage] {
        var g = g
        g.styleID = look
        return LayoutEngine.pages(for: g, paper: .usLetter, options: LayoutOptions(style: Styles.resolved(for: g), footer: ""))
    }

    @Test(arguments: [StyleID.clean, StyleID.midnight, StyleID.blueprint, StyleID.pop])
    func shotsOfEverySizeShareOneLeftEdge(look: String) {
        let sizes = [CGSize(width: 900, height: 500), CGSize(width: 180, height: 60), CGSize(width: 320, height: 240)]
        let images = pages(guide(sizes), look: look).flatMap(\.images)
        #expect(images.count == 3)
        #expect(images.allSatisfy { abs($0.frame.minX - images[0].frame.minX) <= 1 })
        for page in pages(guide(sizes), look: look) {
            for img in page.images {
                #expect(img.frame.minX >= LayoutEngine.margin - 0.5 && img.frame.maxX <= page.size.width - LayoutEngine.margin + 0.5)
            }
        }
    }

    @Test func aSmallRetinaShotGrowsButNeverPastHalfAsBigAgain() {
        let img = pages(guide([CGSize(width: 180, height: 60)])).flatMap(\.images)[0]
        #expect(img.frame.width > 180)
        #expect(img.frame.width <= 270.5)
        #expect(abs(img.frame.width / img.frame.height - 3) < 0.05)
    }

    @Test func aFontChosenForTheGuideReplacesTheLooksOwn() throws {
        var g = guide([CGSize(width: 400, height: 300)])
        #expect(Styles.resolved(for: g).bodyFont == .inter)
        g.font = "Georgia"
        let style = Styles.resolved(for: g)
        #expect(style.headingFont.rawValue == "Georgia")
        #expect(style.bodyFont.rawValue == "Georgia")
        #expect(Typography.resolvedName(style.bodyFont, .bold).hasPrefix("Georgia"))
        #expect(style.pptxBodyFace == "Georgia")
        let back = try JSONDecoder().decode(Guide.self, from: JSONEncoder().encode(g))
        #expect(back.font == "Georgia")
        #expect(!pages(g).isEmpty)
    }

    @Test func aColourChosenForTheGuideReplacesTheLooksAccent() throws {
        var g = guide([CGSize(width: 400, height: 300)])
        g.accent = "0F766E"
        let clean = Styles.resolved(for: g)
        #expect(clean.badgeFill.hex == "0F766E")
        #expect(clean.badgeNumber.hex == "FFFFFF")
        g.styleID = StyleID.blueprint                 // outline numbers, and a rule in the accent colour
        let blueprint = Styles.resolved(for: g)
        #expect(blueprint.badgeNumber.hex == "0F766E" && blueprint.rule.hex == "0F766E")
        let back = try JSONDecoder().decode(Guide.self, from: JSONEncoder().encode(g))
        #expect(back.accent == "0F766E")
        g.accent = nil
        #expect(Styles.resolved(for: g).badgeFill == Styles.blueprint.badgeFill)
    }

    @Test func theLineUnderTheTitleShowsOnlyWhatTheGuideAsksFor() {
        var g = guide([CGSize(width: 400, height: 300)])
        func meta() -> [String] { pages(g).flatMap(\.texts).filter { $0.role == .meta }.map(\.string) }
        #expect(meta().count == 1 && meta()[0].hasPrefix("1 step · "))
        g.showsDate = false
        #expect(meta() == ["1 step"])
        g.showsStepCount = false
        #expect(meta().isEmpty)
        g.showsDate = true
        #expect(meta().count == 1 && !meta()[0].contains("step"))
    }

    @Test func aGuideThatChangesAppsSaysSoAndOneThatDoesNotStaysQuiet() {
        let three = [CGSize(width: 400, height: 300), CGSize(width: 400, height: 300), CGSize(width: 400, height: 300)]
        func labels(_ apps: [String?]) -> [String] {
            pages(guide(three, apps: apps)).flatMap(\.texts).map(\.string).filter { $0.hasPrefix("In ") }
        }
        #expect(labels(["Ledgerly", "Ledgerly", "Harbor Mail"]) == ["In Ledgerly", "In Harbor Mail"])
        #expect(labels(["Ledgerly", "Ledgerly", "Ledgerly"]).isEmpty)
        #expect(labels([]).isEmpty)
    }

    @Test func stepsSavedBeforeBuildThreeStillLoad() throws {
        let old = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","imageFile":"a.png","pixelSize":[800,600],"scale":2,"spoken":"x","blurs":[],"marks":[]}"#
        let step = try JSONDecoder().decode(Step.self, from: Data(old.utf8))
        #expect(step.app == nil)
    }
}
