import Testing
import Foundation
@testable import QuickShotGuideKit

@Suite struct CaptionRulesTests {
    @Test func leadInIsOnlyRemovedWhereAClauseStarts() {
        #expect(CaptionRules.clean("Tap the time off request you want to look at.") == "Tap the time off request you want to look at.")
        #expect(CaptionRules.clean("okay so um, first you're gonna click the new message button") == "Click the new message button.")
        #expect(CaptionRules.clean("Open Settings, then you want to choose General") == "Open Settings, then choose General.")
    }

    @Test(arguments: [
        ("um click the save button", "Click the save button."),
        ("Okay so, and then just click Send", "Click Send."),
        ("click the the paper clip", "Click the paper clip."),
        ("Click New Invoice and and fill in the name.", "Click New Invoice and fill in the name."),
        ("uh press command I", "Press command I."),
        ("so you want to go to Settings, then Rules, and then like click Add Rule", "Go to Settings, then Rules, and then click Add Rule."),
        ("", ""),
        ("Choose Every Week!", "Choose Every Week!"),
    ])
    func cleans(input: String, expected: String) {
        #expect(CaptionRules.clean(input) == expected)
    }

    struct Fixture: Decodable { let id: Int; let spoken: String }

    static func fixtures() throws -> [Fixture] {
        // Fixtures/spoken-captions.json at the repository root.
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Fixtures/spoken-captions.json")
        return try JSONDecoder().decode([Fixture].self, from: Data(contentsOf: url))
    }

    @Test func allTwentyFixturesCleanUp() throws {
        let fixtures = try Self.fixtures()
        #expect(fixtures.count == 20)
        for f in fixtures {
            let c = CaptionRules.clean(f.spoken)
            #expect(!c.isEmpty)
            #expect(c.first?.isUppercase == true, "\(f.id): \(c)")
            #expect(".!?".contains(c.last ?? " "), "\(f.id): \(c)")
            let lower = " " + c.lowercased() + " "
            for filler in [" um ", " uh ", " okay so ", " and then just ", " the the ", " and and "] {
                #expect(!lower.contains(filler), "\(f.id) still has '\(filler)': \(c)")
            }
            #expect(CaptionRules.addsNothing(c, spoken: f.spoken), "\(f.id): \(c)")
        }
    }

    @Test func rejectsAddedNumbersAndNames() {
        let spoken = "click the export button and choose csv"
        #expect(CaptionRules.isAcceptable(short: "Click Export, then choose CSV.", full: "Click Export and choose CSV.", spoken: spoken))
        #expect(!CaptionRules.isAcceptable(short: "Click Export 3 times.", full: "Click Export.", spoken: spoken))
        #expect(!CaptionRules.isAcceptable(short: "Click Export in Numbers.", full: "Click Export.", spoken: spoken))
        #expect(!CaptionRules.isAcceptable(short: "", full: "Click Export.", spoken: spoken))
        let long = Array(repeating: "click", count: 21).joined(separator: " ")
        #expect(!CaptionRules.isAcceptable(short: long, full: "Click.", spoken: spoken + " " + long))
        #expect(CaptionRules.isAcceptable(short: "Press Return.", full: "Press Return.", spoken: "then press enter"))
    }

    @Test func titleChecks() {
        #expect(CaptionRules.isAcceptableTitle("Send an Invoice", source: "Click send. Fill in the invoice."))
        #expect(!CaptionRules.isAcceptableTitle("Send an Invoice to Ledgerly Customers in Five Easy Steps Today", source: "send invoice ledgerly customers"))
        #expect(!CaptionRules.isAcceptableTitle("Send an Invoice in Ledgerly", source: "Click send."))
    }

    @Test func aTapStaysATap() {
        let spoken = "tap the time off request you want to look at"
        #expect(CaptionRules.keepingVerb("Click the time off request.", spoken: spoken) == "Tap the time off request.")
        #expect(CaptionRules.keepingVerb("Click Approve, then click Done after clicking it.", spoken: "tap approve")
                == "Tap Approve, then tap Done after tapping it.")
        #expect(CaptionRules.keepingVerb("Click Export.", spoken: "click export") == "Click Export.")
        #expect(CaptionRules.keepingVerb("Click Export.", spoken: "tap or click export") == "Click Export.")
        #expect(CaptionRules.keepingVerb("Click Export.", spoken: "choose export") == "Click Export.")
    }

    @Test func namesAreWrittenTheWayPeopleWriteThem() {
        #expect(CaptionRules.properlyNamed("Tap wifi, then pick Northside Staff.") == "Tap Wi-Fi, then pick Northside Staff.")
        #expect(CaptionRules.properlyNamed("Turn on Wi Fi and AIRDROP on your iphone.") == "Turn on Wi-Fi and AirDrop on your iPhone.")
        #expect(CaptionRules.properlyNamed("Open Studios and tap Bios.") == "Open Studios and tap Bios.")
    }

    @Test func aStepSaysEachThingOnce() {
        let text = StepText.compose(action: "Tap Approve.", bullets: ["Check the dates first."],
                                    tip: "Check the dates first.", warning: "Make sure the shift is covered before you approve.")
        #expect(text == "Tap Approve.\n- Check the dates first.\nWarning: Make sure the shift is covered before you approve.")
        let twice = StepText.compose(action: "Click Send.", tip: "Double-check the customer email before sending.",
                                     warning: "Check the customer email before sending.")
        #expect(twice == "Click Send.\nWarning: Check the customer email before sending.")
        let distinct = StepText.compose(action: "Tap Wi-Fi.", tip: "The password is on your welcome sheet.",
                                        warning: "Don't pick the guest network.")
        #expect(distinct.contains("Tip:") && distinct.contains("Warning:"))
    }
}
