import Testing
@testable import QuickShotGuideKit

/// A build 40 recording: "…we're going ahead and just circling up on some…" circled nothing.
@Suite struct SpokenCircleTests {
    @Test func circlingUpOnIsCircle() {
        #expect(SpeechPhrases.fixingMishearings("we're going ahead and just circling up on this") == "circle this")
        #expect(SpeechPhrases.fixingMishearings("circle up on the total") == "circle the total")
        #expect(SpeechPhrases.fixingMishearings("I'm circling around Save") == "circle Save")
        #expect(SpeechPhrases.fixingMishearings("circling that") == "circle that")
    }
    @Test func reachesTheMarkupGrammar() {
        let fixed = SpeechPhrases.fixingMishearings("just circling up on this")
        #expect(SpokenMarkup.asksForMarkup(fixed))
    }
    @Test func ordinaryWordsStay() {
        #expect(SpeechPhrases.fixingMishearings("The circling planes landed") == "The circling planes landed")
    }
}
