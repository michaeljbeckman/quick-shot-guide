import Testing
import Foundation
import CoreGraphics
@testable import QuickShotGuideKit

@Suite struct SkillExportTests {
    @Test func names() {
        #expect(SkillExporter.name(for: "Send an Invoice") == "send-an-invoice")
        #expect(SkillExporter.name(for: "  Résumé: don’t forget!  ") == "resume-dont-forget")
        #expect(SkillExporter.name(for: "") == "untitled-guide")
        #expect(SkillExporter.name(for: "日本語") == "untitled-guide")
        let long = SkillExporter.name(for: String(repeating: "step by step ", count: 20))
        #expect(long.count <= 64)
        #expect(!long.hasSuffix("-") && !long.hasPrefix("-") && !long.contains("--"))
    }

    @Test func marksNameTheirWords() {
        let words = [MarkWords.Word(text: "Repeat", box: CGRect(x: 0.1, y: 0.2, width: 0.2, height: 0.08)),
                     MarkWords.Word(text: "Save", box: CGRect(x: 0.7, y: 0.8, width: 0.1, height: 0.05))]
        let box = Mark(kind: .box, start: CGPoint(x: 0.05, y: 0.15), end: CGPoint(x: 0.35, y: 0.32))
        #expect(SkillExporter.describe(box, words: words) == "a box around \"Repeat\"")
        let click = Mark(kind: .click, start: CGPoint(x: 0.75, y: 0.82))
        #expect(SkillExporter.describe(click, words: words) == "a click marker on \"Save\"")
        let arrow = Mark(kind: .arrow, start: CGPoint(x: 0.5, y: 0.5), end: CGPoint(x: 0.95, y: 0.05))
        #expect(SkillExporter.describe(arrow, words: words) == "an arrow pointing at the top right")
    }

    @Test func hiddenWordsStayHidden() {
        let words = [MarkWords.Word(text: "dana@example.com", box: CGRect(x: 0.1, y: 0.1, width: 0.3, height: 0.05)),
                     MarkWords.Word(text: "Invoice 1042", box: CGRect(x: 0.1, y: 0.5, width: 0.3, height: 0.05)),
                     MarkWords.Word(text: "Send", box: CGRect(x: 0.6, y: 0.5, width: 0.1, height: 0.05))]
        let kept = MarkWords.clean(words, hiding: [CGRect(x: 0.05, y: 0.45, width: 0.4, height: 0.15)])
        #expect(kept.map(\.text) == ["Send"])
        let icon = MarkWords.clean([MarkWords.Word(text: "• Coming soon", box: .init(x: 0.8, y: 0, width: 0.1, height: 0.04))], hiding: [])
        #expect(icon.map(\.text) == ["Coming soon"])
    }

    @Test func readsRealText() throws {
        let made = FixtureFactory.guide(stepCount: 5)
        let images = made.images
        guard let shot = images[4] else { return }
        let words = MarkWords.read(shot, hiding: [])
        #expect(words.contains { $0.text.contains("Repeat") })
    }

    @Test func regions() {
        #expect(SkillExporter.region(CGPoint(x: 0.1, y: 0.1)) == "the top left")
        #expect(SkillExporter.region(CGPoint(x: 0.5, y: 0.5)) == "the middle")
        #expect(SkillExporter.region(CGPoint(x: 0.9, y: 0.5)) == "the right side")
        #expect(SkillExporter.region(CGPoint(x: 0.5, y: 0.9)) == "the bottom")
    }

    @Test func skillFile() throws {
        let made = FixtureFactory.guide(stepCount: 4, captionMode: .full)
        var guide = made.guide
        guide.title = "Send a \"Welcome\" Message: New Hires"
        guide.steps[1].edited = "Click Send.\n- Check the address first.\nWarning: Never send before 9 AM."
        let input = ExportInput(guide: guide, images: made.images, style: Styles.clean, footer: "")
        let files = SkillExporter.files(input)
        let name = SkillExporter.name(for: guide.displayTitle)
        #expect(name == "send-a-welcome-message-new-hires")
        #expect(files.first?.path == "\(name)/SKILL.md")
        let md = String(decoding: files[0].data, as: UTF8.self)
        #expect(md.hasPrefix("---\nname: \(name)\ndescription: \"Send a \\\"Welcome\\\" Message: New Hires: 4 steps"))
        #expect(SkillExporter.description(for: guide).count <= SkillExporter.maxDescriptionLength)
        #expect(!SkillExporter.description(for: guide).contains("\n"))
        for i in 1...4 {
            #expect(md.contains("\n\(i). "))
            #expect(md.contains("   - Screenshot: assets/step-0\(i).png"))
            #expect(files.contains { $0.path == "\(name)/assets/step-0\(i).png" && $0.data.count > 100 })
        }
        #expect(md.contains("## Rules\n\n- Step 2: Never send before 9 AM."))
        #expect(md.contains("2. Click Send.\n   - Check the address first.\n   - Rule: Never send before 9 AM."))
        #expect(!md.contains("Said while capturing"))
        let spoken = SkillExporter.markdown(guide, options: .init(includeSpoken: true))
        #expect(spoken.contains("Said while capturing"))
        #expect(!spoken.contains("Screenshot:"))
    }

    @Test func zipHoldsTheFolder() throws {
        let made = FixtureFactory.guide(stepCount: 2)
        let input = ExportInput(guide: made.guide, images: made.images, style: Styles.clean, footer: "")
        let entries = try ZipReader.entries(SkillExporter.zip(input))
        let name = SkillExporter.name(for: made.guide.displayTitle)
        #expect(entries["\(name)/SKILL.md"] != nil)
        #expect(entries["\(name)/assets/step-01.png"] != nil)
        #expect(entries.count == 3)
    }

    /// Writes the fixture guide as a skill to $QUICKSHOTGUIDE_SAMPLE_DIR/skill so a person can read it.
    @Test func writeSample() throws {
        guard let dir = ProcessInfo.processInfo.environment["QUICKSHOTGUIDE_SAMPLE_DIR"] else { return }
        let made = FixtureFactory.guide(stepCount: 5, captionMode: .full)
        let input = ExportInput(guide: made.guide, images: made.images, style: Styles.clean, footer: "")
        try SkillExporter.write(input, into: URL(fileURLWithPath: dir).appending(path: "skill"))
    }
}
