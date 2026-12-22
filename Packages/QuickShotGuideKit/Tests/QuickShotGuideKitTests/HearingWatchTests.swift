import Testing
@testable import QuickShotGuideKit

@Suite struct HearingWatchTests {
    @Test func allZeroInputIsNoInput() {
        var w = HearingWatch()
        for i in 0..<20 { w.heard(level: 0, peak: 0, at: Double(i) * 0.1) }
        #expect(w.state == .fine)   // two seconds
        for i in 20..<30 { w.heard(level: 0, peak: 0, at: Double(i) * 0.1) }
        #expect(w.state == .noInput)
        w.heard(level: 0.1, peak: 0.01, at: 3.1)
        #expect(w.state == .fine)
    }

    @Test func aQuietRoomIsFineOnceWordsCame() {
        var w = HearingWatch()
        w.wordsArrived()
        for i in 0..<300 { w.heard(level: 0.05, peak: 0.002, at: Double(i) * 0.1) }
        #expect(w.state == .fine)
    }

    @Test func noWordAtAllForAWhileIsNoWordsYet() {
        var w = HearingWatch()
        for i in 0..<140 { w.heard(level: 0.05, peak: 0.002, at: Double(i) * 0.1) }
        #expect(w.state == .fine)
        for i in 140..<160 { w.heard(level: 0.05, peak: 0.002, at: Double(i) * 0.1) }
        #expect(w.state == .noWordsYet)
        w.wordsArrived()
        #expect(w.state == .fine)
    }

    @Test func talkingWithNoWordsIsNoWords() {
        var w = HearingWatch()
        for i in 0..<50 { w.heard(level: 0.6, peak: 0.3, at: Double(i) * 0.1) }
        #expect(w.state == .fine)
        // Words now and then keep it fine.
        w.wordsArrived()
        for i in 50..<100 { w.heard(level: 0.6, peak: 0.3, at: Double(i) * 0.1) }
        #expect(w.state == .fine)
        for i in 100..<120 { w.heard(level: 0.6, peak: 0.3, at: Double(i) * 0.1) }
        #expect(w.state == .noWords)
        w.wordsArrived()
        #expect(w.state == .fine)
    }
}

@Suite struct RunTogetherTitleTests {
    @Test func aRunTogetherTitleIsSplit() {
        #expect(SpokenCommand.notes("Title this MacHealthCheck.").title == "Mac Health Check")
        #expect(SpokenCommand.notes("Title this YouTube uploads.").title == "YouTube uploads")
        #expect(SpokenCommand.notes("Title this iPhone setup.").title == "iPhone setup")
    }
}

@Suite struct TitleIsTests {
    @Test func titleIsSaidAloneIsTheTitleCommand() {
        let heard = SpeechPhrases.fixingCommandWord("Title is MacHealthCheck.")
        #expect(SpokenCommand.notes(heard).title == "Mac Health Check")
        #expect(SpokenCommand.notes(SpeechPhrases.fixingCommandWord("The title is Mac health check.")).title == "Mac health check")
        #expect(SpokenCommand.notes(heard).rest.isEmpty)
    }

    @Test func aSentenceAboutATitleIsLeftAlone() {
        for s in ["The title is shown at the top.", "The title is too long, so shorten it.", "Title is missing here.",
                  "The title is the first thing people read when they open the page.", "The title is bold. Click it to edit."] {
            #expect(SpeechPhrases.fixingCommandWord(s) == s, "\(s)")
        }
    }

    @Test func backAndForwardNeverMakeTheTitle() {
        let captions = ["Go back.", "Click Storage.", "Go back to storage.", "Open Software Update.", "Go back.", "Open Date and Time."]
        #expect(CaptionRules.forTitle(captions) == ["Click Storage.", "Open Software Update.", "Open Date and Time."])
        #expect(CaptionRules.isOnlyAStep("Go back to storage", captions: captions))
        #expect(!CaptionRules.fallbackTitle(captions, apps: ["System Settings"]).lowercased().hasPrefix("go back"))
        #expect(CaptionRules.fallbackTitle(CaptionRules.forTitle(captions), apps: ["System Settings"]).contains("Storage"))
    }
}
