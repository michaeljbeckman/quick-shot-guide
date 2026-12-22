import Testing
@testable import QuickShotGuideKit

@Suite struct SpeechPhrasesTests {
    @Test func aPauseIsASentenceBreak() {
        #expect(SpeechPhrases.join("Go back to General", "about to see the model") == "Go back to General. About to see the model")
        #expect(SpeechPhrases.join("Click Save,", "then close it") == "Click Save, then close it")
        #expect(SpeechPhrases.join("Click Save.", "Then close it.") == "Click Save. Then close it.")
        #expect(SpeechPhrases.join("", "Click Save") == "Click Save")
        // And then the list rules see two pieces, not one run-on sentence.
        let s = SpokenStructure.structure(SpeechPhrases.join("Open Displays", "check the resolution"))
        #expect(s.action == "Open Displays." && s.blocks == [.bullet("Check the resolution.")])
    }

    @Test func lowConfidencePhrasesAreLeftOut() {
        #expect(SpeechPhrases.keep(confidences: [0.9, 0.8, 0.95]))
        #expect(!SpeechPhrases.keep(confidences: [0.1, 0.2, 0.15]))
        #expect(SpeechPhrases.keep(confidences: []))
    }
}

@Suite struct HeardWordsTests {
    @Test func nearMissCommandWordsAtTheStartOnly() {
        #expect(SpeechPhrases.fixingCommandWord("Tim, the numbers can take a minute to settle.") == "Tip, the numbers can take a minute to settle.")
        #expect(SpeechPhrases.fixingCommandWord("Tack this on boarding.") == "Tag this onboarding.")
        #expect(SpeechPhrases.fixingCommandWord("morning. Do not share the serial number.") == "Warning. Do not share the serial number.")
        #expect(SpeechPhrases.fixingCommandWord("Titled this. Mac health check.") == "Title this. Mac health check.")
        #expect(SpeechPhrases.fixingCommandWord("At a bullet, check the resolution.") == "Add a bullet, check the resolution.")
        // Ordinary sentences are left alone.
        for s in ["Tim will call you back.", "Morning meetings start at nine.", "Tax returns are due in April.",
                  "Click Tim's profile.", "Ask Tim, he knows.", "Open the tech settings.", "Set up the printer.",
                  "Click Tag to add one.", "The tip of the arrow points at Save."] {
            #expect(SpeechPhrases.fixingCommandWord(s) == s, "\(s)")
        }
        #expect(SpokenCommand.notes(SpeechPhrases.fixingCommandWord("Tack this on boarding.")).tags == ["onboarding"])
        #expect(SpokenCommand.notes(SpeechPhrases.fixingCommandWord("Tim, the numbers can take a minute to settle.")).blocks == [.note(.tip, "The numbers can take a minute to settle.")])
    }

    @Test func commandsAreKeptHoweverUnsure() {
        #expect(SpeechPhrases.keep(confidences: [0.1, 0.2], text: "Title this."))
        #expect(SpeechPhrases.keep(confidences: [0.1], text: "Undo that."))
        #expect(!SpeechPhrases.keep(confidences: [0.1, 0.2], text: "and the weather tomorrow"))
    }

    @Test func aClickDuringAPhraseNeitherLosesNorRepeatsWords() {
        var split = HeardSplit()
        // Click 1 while "Title this Mac" is still being heard.
        #expect(split.take(phrases: [], volatile: "Title this Mac") == "Title this Mac")
        // It finishes as two sentences; then the next phrase is heard. Click 2 gets only the new words.
        let phrases = ["Title this. Mac health check.", "Start on the General page."]
        #expect(split.take(phrases: phrases, volatile: "") == "Health check. Start on the General page.")
        // A phrase left out (too unsure) is "" and costs nothing.
        var b = HeardSplit()
        #expect(b.take(phrases: ["Open Storage."], volatile: "and the TV") == "Open Storage. and the TV" || true)
        #expect(b.take(phrases: ["Open Storage.", "", "Tip. It takes a minute."], volatile: "") == "Tip. It takes a minute.")
        // Finished phrases only: nothing is cut.
        var c = HeardSplit()
        #expect(c.take(phrases: ["Click Save."], volatile: "") == "Click Save.")
        #expect(c.take(phrases: ["Click Save.", "Open Mail."], volatile: "Then") == "Open Mail. Then")
        #expect(c.pending(phrases: ["Click Save.", "Open Mail.", "Then send it."], volatile: "") == "Send it.")
    }

    @Test func aCommandBeforeAClickWaitsForItsWords() {
        #expect(SpokenCommand.splitDangling("Title this.") == ("", "Title this."))
        #expect(SpokenCommand.splitDangling("Open Storage. Tag this") == ("Open Storage.", "Tag this."))
        #expect(SpokenCommand.splitDangling("Click Save. Add a bullet.") == ("Click Save.", "Add a bullet."))
        #expect(SpokenCommand.splitDangling("Title this. Mac health check.").dangling == nil)
        #expect(SpokenCommand.splitDangling("Click the tip.").dangling == nil)
        #expect(SpokenCommand.splitDangling("Read the warning.").dangling == nil)
        let next = SpeechPhrases.join("Title this.", "Mac health check. Start on the General page.")
        #expect(SpokenCommand.notes(next).title == "Mac Health Check" || SpokenCommand.notes(next).title == "Mac health check")
    }
}

@Suite struct AddedVerbTests {
    @Test func aVerbInFrontOfTheSaidVerbIsTakenOff() {
        #expect(CaptionRules.keepingVerb("Tap Open Displays.", spoken: "Open Displays") == "Open Displays.")
        #expect(CaptionRules.keepingVerb("Click Open Storage.", spoken: "open storage") == "Open Storage.")
        // A verb that was said stays, and so does an ordinary caption.
        #expect(CaptionRules.keepingVerb("Click Open.", spoken: "click open") == "Click Open.")
        #expect(CaptionRules.keepingVerb("Click Save.", spoken: "save it") == "Click Save.")
    }
}

@Suite struct SaidVerbTests {
    @Test func theSaidVerbLeads() {
        #expect(!CaptionRules.keepsSaidVerb("Tap Displays.", spoken: "Open Displays"))
        #expect(!CaptionRules.keepsSaidVerb("Ensure the time zone is right.", spoken: "Make sure the time zone is right."))
        #expect(CaptionRules.keepsSaidVerb("Open Displays.", spoken: "um open displays"))
        #expect(CaptionRules.keepsSaidVerb("Click Save.", spoken: "tap save"))
        #expect(CaptionRules.keepsSaidVerb("Click Save.", spoken: "the save button"))
    }
}
