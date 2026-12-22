import Testing
import Foundation
import CoreGraphics
@testable import QuickShotGuideKit

@Suite struct StepTextTests {
    @Test func parsesTheFormat() {
        let text = """
        Click Export.
        - Choose CSV.
        • Pick a folder.
        It saves straight away.
        Tip: Hold Option to export everything.
        warning: This replaces the old file.
        """
        #expect(StepText.parse(text) == [
            .action("Click Export."), .bullet("Choose CSV."), .bullet("Pick a folder."), .paragraph("It saves straight away."),
            .note(.tip, "Hold Option to export everything."), .note(.warning, "This replaces the old file."),
        ])
        #expect(StepText.action(text) == "Click Export.")
        #expect(StepText.parse(StepText.compose(StepText.parse(text))) == StepText.parse(text))
    }

    @Test func plainCaptionsAreJustAnAction() {
        #expect(StepText.parse("Click the new message button.") == [.action("Click the new message button.")])
        #expect(StepText.parse("  \n ") == [])
        #expect(StepText.parse("- only a bullet") == [.bullet("only a bullet")])
    }

    @Test(arguments: [
        ("Okay so click Export, then choose CSV, and then pick a folder.",
         "Click Export.\n- Choose CSV.\n- Pick a folder."),
        ("Click Save. Make sure the file name has no spaces.",
         "Click Save.\n- Make sure the file name has no spaces."),
        ("Click Save. Never put spaces in the file name.",
         "Click Save.\nWarning: Never put spaces in the file name."),
        ("Um click Share. You can also press Command S.",
         "Click Share.\nTip: You can also press Command S."),
        ("Click Send.", "Click Send."),
    ])
    func rulesStructureSpokenCaptions(spoken: String, expected: String) {
        #expect(StepText.structure(spoken) == expected)
    }

    @Test func structuredRulesAddNoWords() {
        for shot in FixtureFactory.shots {
            let structured = StepText.structure(shot.spoken)
            #expect(CaptionRules.addsNothing(StepText.plain(structured).replacingOccurrences(of: "Tip:", with: "")
                .replacingOccurrences(of: "Warning:", with: ""), spoken: shot.spoken), "\(structured)")
        }
    }
}

@Suite struct SmartTextLayoutTests {
    func options(_ style: StyleDefinition) -> LayoutOptions {
        LayoutOptions(style: style, footer: "Quick Shot Guide", date: Date(timeIntervalSince1970: 1_794_960_000))
    }

    static let rich = """
    Open Settings and choose Accounts.
    - Click Add Account.
    - Pick the email provider.
    - Sign in when the browser opens.
    Tip: You can add several accounts the same way.
    Warning: Two-factor codes expire after thirty seconds.
    """

    @Test(arguments: StyleID.all, [PaperSize.usLetter, .a4])
    func bulletsAndNotesStayInsideTheMargins(styleID: String, paper: PaperSize) {
        var (guide, _) = FixtureFactory.guide(stepCount: 8, captionMode: .full)
        guide.steps[2].edited = Self.rich
        guide.steps[5].edited = Self.rich + "\n" + String(repeating: "- Wait for the green light, then press the button. ", count: 1)
            + "\n" + String(repeating: "Then check every field on the form carefully before moving on. ", count: 60)
        let style = Styles.definition(styleID)
        let pages = LayoutEngine.pages(for: guide, paper: paper, options: options(style))
        let bottom = paper.size.height - LayoutEngine.margin
        #expect(pages.flatMap(\.images).map(\.stepIndex) == Array(0..<8))
        for page in pages {
            for e in page.elements {
                if case .grid = e { continue }
                if case .rect(let r, _, _, _, _) = e, r.minX == 0, r.minY == 0 { continue }   // Poster's title band runs edge to edge
                if case .text(let t) = e, t.role == .footer || t.role == .pageNumber { continue }
                #expect(e.frame.maxY <= bottom + 0.5, "\(styleID): below the bottom margin")
                #expect(e.frame.maxX <= paper.size.width - LayoutEngine.margin + 0.5, "\(styleID): right of the margin")
            }
        }
        let texts = pages.flatMap(\.texts)
        #expect(texts.contains { $0.role == .bulletGlyph })
        #expect(texts.contains { $0.role == .noteLabel && $0.string == "TIP" })
        if style.layout != .cheatSheet {
            // Cheat Sheet cuts each step's text at about eight lines, so the warning at the end may not fit.
            #expect(texts.contains { $0.role == .noteLabel && $0.string == "WARNING" })
            // Nothing is lost: the end of the very long paragraph is on some page.
            #expect(texts.contains { $0.string.contains("before moving on.") })
        }
    }

    @Test func richStepsGoSideBySideOnSlides() throws {
        var (guide, images) = FixtureFactory.guide(stepCount: 3)
        guide.steps[1].edited = Self.rich
        let slides = LayoutEngine.slides(for: guide, options: options(Styles.clean))
        let s = slides[2]
        let img = try #require(s.images.first)
        let bullets = s.texts.filter { $0.role == .bulletGlyph }
        #expect(bullets.count == 3)
        #expect(bullets.allSatisfy { $0.frame.maxX <= img.frame.minX })
        let bounds = CGRect(origin: .zero, size: LayoutEngine.slideSize)
        for e in s.elements { #expect(bounds.insetBy(dx: -0.5, dy: -0.5).contains(e.frame)) }
        let data = try PPTXExporter.data(ExportInput(guide: guide, images: images, style: Styles.clean, footer: ""))
        #expect(PPTXValidator.validate(data).isValid)
    }
}
