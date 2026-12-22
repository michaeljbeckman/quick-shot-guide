import Testing
import Foundation
import CoreGraphics
@testable import QuickShotGuideKit

@Suite struct KnowledgeTests {
    static func guide(_ title: String, app: String? = nil, tags: [String]? = nil, steps: [String] = [], spoken: [String] = [], updated: TimeInterval = 0) -> Guide {
        var g = Guide(title: title, updatedAt: Date(timeIntervalSince1970: 1_700_000_000 + updated), appName: app)
        g.tags = tags
        g.steps = steps.enumerated().map { i, s in
            var step = Step(imageFile: "s\(i).png", pixelSize: CGSize(width: 10, height: 10), scale: 1)
            step.spoken = i < spoken.count ? spoken[i] : ""
            step.full = s
            step.short = StepText.action(s)
            return step
        }
        return g
    }

    @Test func oldGuidesStillDecode() throws {
        // A guide.json written before tags and links existed.
        let json = #"{"id":"6A0A6C4E-5E8A-4E57-9E26-4A7E1B0B2C11","title":"Old","createdAt":700000000,"updatedAt":700000000,"steps":[],"styleID":"clean","captionMode":"short"}"#
        let g = try JSONDecoder().decode(Guide.self, from: Data(json.utf8))
        #expect(g.tags == nil && g.links == nil && g.title == "Old")
        var withTags = g
        withTags.tags = ["finance"]
        withTags.links = [UUID()]
        let again = try JSONDecoder().decode(Guide.self, from: JSONEncoder().encode(withTags))
        #expect(again.tags == ["finance"] && again.links == withTags.links)
    }

    @Test func tags() {
        #expect(Tags.normalize("  #Finance, ") == "finance")
        #expect(Tags.adding(["Finance", "taxes", "finance", " "], to: ["work"]) == ["work", "finance", "taxes"])
        let g = Self.guide("Pay", app: "System Settings", tags: ["system settings"])
        #expect(Tags.suggested(for: g, stepApps: ["Finder", "System Settings"]) == ["finder"])
        // Record started from Finder, every step in Chrome: only Chrome.
        var chrome = Self.guide("Find a repo", app: "Finder", steps: ["Click Code.", "Click Issues."])
        for i in chrome.steps.indices { chrome.steps[i].app = "Google Chrome" }
        #expect(Tags.suggested(for: chrome) == ["google chrome"])
        // No step knows its app: the guide's own.
        #expect(Tags.suggested(for: Self.guide("Old", app: "Mail", steps: ["Click Send."])) == ["mail"])
        // The step's app is saved now.
        let again = try! JSONDecoder().decode(Guide.self, from: JSONEncoder().encode(chrome))
        #expect(again.steps.first?.app == "Google Chrome")
        let counts = Tags.counts([Self.guide("a", tags: ["x", "y"]), Self.guide("b", tags: ["x"])])
        #expect(counts.map(\.tag) == ["x", "y"] && counts.first?.count == 2)
    }

    @Test func wikiLinksAndBacklinks() {
        let invoice = Self.guide("Send a Weekly Invoice", steps: ["Click Invoices."])
        let setup = Self.guide("Set Up Billing", steps: ["Open Settings.\n- Then follow [[send a weekly invoice]] and [[Nowhere]]."])
        var manual = Self.guide("Year End")
        manual.links = [setup.id]
        let all = [invoice, setup, manual]
        #expect(WikiLinks.titles(in: "See [[A]] and [[B|the B guide]] and [[A]]") == ["A", "B"])
        #expect(Knowledge.links(of: setup, in: all) == [invoice.id])
        #expect(Knowledge.links(of: manual, in: all) == [setup.id])
        #expect(Knowledge.backlinks(to: invoice.id, in: all) == [setup.id])
        #expect(Knowledge.backlinks(to: setup.id, in: all) == [manual.id])
        #expect(Knowledge.backlinks(to: manual.id, in: all).isEmpty)
    }

    @Test func searchRanksAndShowsTheStep() throws {
        let a = Self.guide("Send a Weekly Invoice", app: "Ledgerly", tags: ["finance"], steps: ["Click Invoices.", "Click New Invoice."])
        let b = Self.guide("Reset a Password", app: "Safari", steps: ["Open Settings.", "Choose Forgot Password."], spoken: ["", "then pick forgot password, the invoice one"])
        let c = Self.guide("Book Leave", app: "Calendar", tags: ["hr"], steps: ["Click New Event."])
        let all = [a, b, c]
        let invoice = GuideSearch.search("invoice", in: all)
        #expect(invoice.map(\.guideID) == [a.id, b.id])           // title beats what was said
        #expect(invoice.first?.stepIndex == 0)
        #expect(GuideSearch.search("finance", in: all).map(\.guideID) == [a.id])
        #expect(GuideSearch.search("safari forgot", in: all).first?.snippet == "Choose Forgot Password.")
        #expect(GuideSearch.search("invo new", in: all).map(\.guideID) == [a.id])   // every word must match
        #expect(GuideSearch.search("  ", in: all).isEmpty)
        #expect(GuideSearch.search("café", in: [Self.guide("Cafe hours")]).count == 1)
    }

    @Test func markdownVault() throws {
        var (guide, images) = FixtureFactory.guide(stepCount: 2)
        guide.title = "Send a Weekly Invoice: v2"
        guide.appName = "Ledgerly"
        guide.tags = ["finance", "weekly"]
        guide.steps[0].full = "Click Invoices.\n- Pick this week.\nTip: Hold Option for all.\nWarning: Sends at once."
        guide.steps[0].blurs = [CGRect(x: 0.1, y: 0.1, width: 0.3, height: 0.1)]
        let files = MarkdownVault.files(ExportInput(guide: guide, images: images, style: Styles.clean, footer: ""), related: ["Set Up Billing"])
        let md = try #require(String(data: files[0].data, encoding: .utf8))
        #expect(files[0].path == "Send a Weekly Invoice v2.md")
        #expect(md.hasPrefix("---\ntitle: \"Send a Weekly Invoice: v2\"\napp: \"Ledgerly\"\ntags:\n  - \"finance\"\n  - \"weekly\"\ndate: "))
        #expect(md.contains("## 1. Click Invoices.\n- Pick this week.\n\n> [!tip]\n> Hold Option for all.\n\n> [!warning]\n> Sends at once."))
        #expect(md.contains("![Step 1](<Send a Weekly Invoice v2 images/step-01.png>)"))
        #expect(md.contains("## Related\n- [[Set Up Billing]]"))
        #expect(files.count == 3 && files[1].path == "Send a Weekly Invoice v2 images/step-01.png")
        // The picture is the drawn one, with the blur burned in, not the original screenshot.
        let original = try #require(images[0].flatMap { ImageProcessing.pngData($0) })
        #expect(files[1].data != original)
        #expect(MarkdownVault.fileName(for: "a/b: c?") == "a b c")
        #expect(MarkdownVault.fileName(for: "   ") == CaptionRules.untitled)
    }
}
