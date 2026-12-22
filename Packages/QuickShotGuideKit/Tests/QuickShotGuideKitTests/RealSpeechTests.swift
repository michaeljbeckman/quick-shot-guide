import Testing
@testable import QuickShotGuideKit

/// A spoken guide to opening an issue: six clicks in Chrome (Issues, New
/// issue, Title, Create, Title, Create), the words as the recogniser heard them between the clicks.
@Suite struct RealSpeechTests {
    let labels = ["Issues", "New issue", "Title", "Create % e", "Title", "Create"]
    /// Heard after click 1 (before click 2), after click 2, after click 3, and after the last click.
    let heard = ["I'm clicking the issues tab here. open the issues tab, Start start a new issue and add a bullet point",
                 "To describe what we expect here. Now. when you click the title box",
                 "Never pays the password or keys in here. This is how you open an issue. And then when you're ready to create, you can click done"]

    @Test func wordsGoWithTheClickTheyName() {
        // Words after click 1 name Issues first, then New issue: the Issues words go back to step 1.
        let s = SpokenAttribution.split(heard[0], previousLabel: labels[0], currentLabel: labels[1])
        #expect(s.previous == "I'm clicking the issues tab here. open the issues tab")
        #expect(s.current == "Start start a new issue and add a bullet point")
        // Words after click 2 name the title box, which is click 3's: they stay.
        #expect(SpokenAttribution.split(heard[1], previousLabel: labels[1], currentLabel: labels[2]).previous == "")
        // Words naming Create, the click they were said before: they stay.
        #expect(SpokenAttribution.split(heard[2], previousLabel: labels[2], currentLabel: labels[3]).previous == "")
        // Nothing named: nothing moves.
        #expect(SpokenAttribution.split("Wait for it to load.", previousLabel: "Save", currentLabel: "Done").previous == "")
    }

    @Test func theSpokenInstructionIsTheCaption() {
        let back = SpokenAttribution.split(heard[0], previousLabel: labels[0], currentLabel: labels[1]).previous
        let step1 = SpokenAttribution.leadingAction(back, label: labels[0])
        #expect(step1 == "Open the issues tab.")
        #expect(SpokenStructure.structure(step1!).action == "Open the issues tab.")
        let step3 = SpokenAttribution.leadingAction(heard[1], label: labels[2])!
        #expect(step3.hasPrefix("Click the title box."))
        let s3 = SpokenStructure.structure(step3)
        #expect(s3.action == "Click the title box.")
        #expect(!s3.blocks.contains(.bullet("Now.")))
        // The control's name alone is clicking it; a sign-off after it goes.
        #expect(SpokenAttribution.leadingAction("Create. And then we're done.", label: "Create") == "Click Create. And then we're done.")
        #expect(SpokenStructure.structure("Click Create. And then we're done.").blocks.isEmpty)
        // Words that don't name the click leave its caption alone.
        #expect(SpokenAttribution.leadingAction("Wait for the page to load.", label: "Save") == nil)
    }

    @Test func narrationBecomesAnInstruction() {
        #expect(SpokenAttribution.instruction(fromNarration: "I'm clicking the issues tab here.") == "Click the issues tab.")
        #expect(SpokenAttribution.instruction(fromNarration: "Now when you click the title box") == "Click the title box.")
        #expect(SpokenAttribution.instruction(fromNarration: "We're going to open Settings") == "Open Settings.")
        #expect(SpokenAttribution.instruction(fromNarration: "You can see the list") == nil)
    }

    @Test func bulletCommandsInsideASentence() {
        let n = SpokenCommand.notes("Start a new issue and add a bullet point, describe what you expect.")
        #expect(n.blocks == [.bullet("Describe what you expect.")])
        #expect(n.rest == "Start a new issue")
        #expect(SpokenCommand.splitDangling("Start a new issue and add a bullet point") == ("Start a new issue", "add a bullet point."))
        #expect(SpokenCommand.notes("Next bullet, check the date.").blocks == [.bullet("Check the date.")])
        // "and add" with no bullet word is ordinary.
        #expect(SpokenCommand.notes("Open Mail and add a signature.").isEmpty)
    }

    @Test func fillerAndSignOffsGo() {
        for f in ["And.", "Now.", "So.", "Okay.", "Um.", "We're done.", "That's it.", "And then we're done.", "All done."] {
            #expect(CaptionRules.isFiller(f), "\(f)")
        }
        for s in ["Click Done.", "Now click Save.", "So you can see it.", "When you're done, click Save.", "Okay the dialog."] {
            #expect(!CaptionRules.isFiller(s), "\(s)")
        }
        let s = SpokenStructure.structure("Create. And then we're done.")
        #expect(s.action == "Create.")
        #expect(s.blocks.isEmpty)
    }

    @Test func aLineSaidTwiceIsKeptOnce() {
        let text = StepText.compose([.action("Click the title box."), .bullet("To describe what we expect here."), .bullet("To describe what you expected.")])
        #expect(text == "Click the title box.\n- To describe what you expected.")
        // Different lines that share a word both stay.
        let two = StepText.compose([.action("Click Displays."), .bullet("Check the resolution."), .bullet("Check the refresh rate.")])
        #expect(two == "Click Displays.\n- Check the resolution.\n- Check the refresh rate.")
    }

    @Test func aHowToSentenceIsTheTitleWhenNoneWasGiven() {
        let t = SpokenAttribution.howToTitle(in: ["", "Open the issues tab.", heard[2]])
        #expect(t?.title == "How to open an issue")
        #expect(t?.step == 2)
        // Not when it is long, or said twice, or about something else.
        #expect(SpokenAttribution.howToTitle(in: ["This is how you open an issue when the repository has templates turned on for it."]) == nil)
        #expect(SpokenAttribution.howToTitle(in: ["This is how you sign in.", "This is how you sign out."]) == nil)
        #expect(SpokenAttribution.howToTitle(in: ["This is how the page looks when it loads."]) == nil)
    }

    @Test func mishearingsFixedOnlyInContext() {
        #expect(SpeechPhrases.fixingMishearings("Never pays the password or keys in here.") == "Never paste the password or keys in here.")
        #expect(SpeechPhrases.fixingMishearings("Pays the link into the box.") == "paste the link into the box." || SpeechPhrases.fixingMishearings("Pays the link into the box.") == "Paste the link into the box.")
        #expect(SpeechPhrases.fixingMishearings("The company pays the invoice.") == "The company pays the invoice.")
        #expect(SpeechPhrases.fixingMishearings("It's based on the template.") == "It's based on the template.")
    }

    @Test func ocrJunkNeverMakesACaption() {
        #expect(ClickCaption.tidyLabel("Create % e") == "Create")
        #expect(ClickCaption.tidyLabel("New issue") == "New issue")
        #expect(ClickCaption.tidyLabel("Save | x") == "Save")
        #expect(ClickCaption.tidyLabel("Wi-Fi") == "Wi-Fi")
        #expect(ClickCaption.tidyLabel("A") == "A")
    }
}

@Suite struct UnlabelledClickTests {
    @Test func narrationLeadsWhenNothingWasReadAtTheClick() {
        let words = "To describe what we expect here. Now. when you click the title box"
        #expect(SpokenAttribution.leadingAction(words, label: nil)?.hasPrefix("Click the title box.") == true)
        #expect(SpokenAttribution.leadingAction("Wait for it to load.", label: nil) == nil)
    }

    @Test func madeUpNotesAreDropped() {
        #expect(CaptionRules.groundedOnly("Start a new issue.\nTip: Save the new issue.", spoken: "Start start a new issue") == "Start a new issue.")
        #expect(CaptionRules.groundedOnly("Click Save.\n- Check the file name.", spoken: "click save and check the file name") == "Click Save.\n- Check the file name.")
    }
}

@Suite struct SuggestedTitleTests {
    @Test func aTitleFromWhatWasSaid() {
        #expect(CaptionRules.suggestedTitle(spoken: ["", "Open the issues tab.", "Start a new issue."], apps: ["Google Chrome"]) == "How to open the issues tab")
        // Never "Go back", never a list of clicks; else the app.
        #expect(CaptionRules.suggestedTitle(spoken: ["Go back to storage."], apps: ["System Settings"]) == "System Settings guide")
        #expect(CaptionRules.suggestedTitle(spoken: [], apps: ["Finder", "Safari"]) == CaptionRules.untitled)
        #expect(CaptionRules.isClickList("Issues, New issue, Title and more in Google Chrome"))
        #expect(CaptionRules.isClickList("General, Appearance and Displays in System Settings"))
        #expect(!CaptionRules.isClickList("How to open an issue"))
        #expect(!CaptionRules.isClickList("Storage and updates"))
    }
}
