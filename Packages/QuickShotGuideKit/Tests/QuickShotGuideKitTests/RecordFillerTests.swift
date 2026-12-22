import Testing
@testable import QuickShotGuideKit

/// Filler and false starts come out of Record captions too (they go through `CaptionRules.clean`).
@Suite struct RecordFillerTests {
    @Test func fillerAndFalseStarts() {
        let cases: [(String, String)] = [
            ("Um, click Save", "Click Save."),
            ("Uh click the, the Save button", "Click the Save button."),
            ("Like, you know, click Save", "Click Save."),
            ("Okay so click Save", "Click Save."),
            ("Click Ex- click Export", "Click Export."),
            ("So um, I guess click Save", "Click Save."),
            ("Click the, uh, the Export button", "Click the Export button."),
        ]
        for (said, want) in cases { #expect(CaptionRules.clean(said) == want, "\(said)") }
    }

    @Test func realWordsStay() {
        #expect(CaptionRules.clean("Turn on Wi-Fi") == "Turn on Wi-Fi.")
        #expect(CaptionRules.clean("Choose Like on the post") == "Choose Like on the post.")
        #expect(CaptionRules.clean("Pick a date from 1–5 May") == "Pick a date from 1–5 May.")
    }
}
