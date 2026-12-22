import CoreGraphics
import Testing
@testable import QuickShotGuideKit

/// A "Plugins" guide on build 32: what the screen reader and the recogniser got wrong.
@Suite struct ScreenWordsTests {
    @Test func aMisreadButtonIsPutRightFromWhatWasSaid() {
        let said = "All right, so good afternoon. Plug-ins. So we're going click on the plug-ins right here."
        #expect(ScreenWords.correctedLabel("Pludins", spoken: said, screen: []) == "Plugins")
        #expect(ScreenWords.correctedLabel("Connector Bv Mobbin", spoken: "", screen: ["Connector", "By", "Canva", "By", "Figma"]) == "Connector By Mobbin")
        // A real word stays, whatever was said.
        #expect(ScreenWords.correctedLabel("Connect", spoken: "click connected", screen: []) == "Connect")
        #expect(ScreenWords.correctedLabel("Settings", spoken: "open setting", screen: []) == "Settings")
    }

    @Test func captionWordsTakeTheScreensSpelling() {
        let screen = ["Mobbin", "Figma", "Canva", "Plugins", "Connect"]
        #expect(ScreenWords.correctedText("Canva, mobin, the lovable.", screen: screen) == "Canva, Mobbin, the lovable.")
        #expect(ScreenWords.correctedText("Want to look at figma here.", screen: screen) == "Want to look at Figma here.")
        // Ordinary words are left alone even when a name on screen is close.
        #expect(ScreenWords.correctedText("Connect the cable.", screen: ["Connecta"]) == "Connect the cable.")
        #expect(ScreenWords.correctedText("Click Save.", screen: screen) == "Click Save.")
    }
}

@Suite struct PluginsGuideTests {
    @Test func theTitleIsTheGoalNotAClick() {
        let spoken = ["Click Pludins. All right, so good afternoon. I'm going to show you how to go ahead and use Claude and create some cla",
                      "Click Plugins. Plug-ins."]
        #expect(CaptionRules.suggestedTitle(spoken: spoken, apps: ["Claude"]) == "Claude guide")   // "use Claude" names only the app
        #expect(CaptionRules.suggestedTitle(spoken: ["Click Plugins."], apps: ["Claude"]) == "Claude guide")
        #expect(CaptionRules.isOnlyAStep("How to click Pludins", captions: []))
        #expect(CaptionRules.statedGoal("This shows how to add a plugin in Claude.") == "add a plugin in Claude")
    }

    @Test func fragmentsAreNotSteps() {
        #expect(CaptionRules.isFiller("Use."))
        #expect(CaptionRules.isFiller("We"))
        #expect(!CaptionRules.isFiller("Click Connect."))
        #expect(SpokenStructure.structure("Click Connect. Use. This is another good one.").blocks.allSatisfy { if case .bullet(let t) = $0 { return t != "Use." } else { return true } })
    }

    @Test func aClickWithNothingReadableSaysWhere() {
        #expect(ClickCaption.positional(CGPoint(x: 0.8, y: 0.94)) == "Click at the bottom right")
        #expect(ClickCaption.positional(CGPoint(x: 0.5, y: 0.5)) == "Click in the middle of the window")
        #expect(ClickCaption.positional(CGPoint(x: 0.1, y: 0.1)) == "Click at the top left")
    }

    @Test func aHiddenClickCircleIsNotDrawn() {
        var step = Step(imageFile: "a.png", pixelSize: CGSize(width: 100, height: 100), scale: 1, marks: [Mark(kind: .click, start: CGPoint(x: 0.5, y: 0.5)), Mark(kind: .box, start: .zero, end: CGPoint(x: 0.2, y: 0.2))])
        step.clickHidden = true
        var g = Guide(title: "T"); g.steps = [step]
        #expect(Framing.applied(g, images: [:]).0.steps[0].marks.map(\.kind) == [.box])
    }
}

@Suite struct PluginsTalkTests {
    @Test func greetingsAndNarrationAreNotSteps() {
        for s in ["All right, so good afternoon.", "I'm going to show you how to go ahead and use Claude.", "So we're going click on the plug-.",
                  "You would go ahead and click.", "Plug-ins right here.", "Here's Mobbin right here."] {
            #expect(CaptionRules.isFiller(s), "\(s)")
        }
        for s in ["Click Plugins right here.", "This is another good one that we used to use.", "Want to look at Figma here.", "We would be done after signing in."] {
            #expect(!CaptionRules.isFiller(s), "\(s)")
        }
        #expect(ScreenWords.correctedLabel("Connector Bv Mobbin", spoken: "", screen: ["be", "By", "By", "Canva"]) == "Connector By Mobbin")
    }
}

@Suite struct PluginsTalkTests2 {
    @Test func smallLetterSentencesAreCheckedToo() {
        #expect(CaptionRules.withoutFiller("This is another good one that we used to use. you would go ahead and click. Connect.") == "This is another good one that we used to use.")
        #expect(CaptionRules.withoutFiller("Canva, Mobbin, the Vid IQ, all of these. So here's Mobbin right here.") == "Canva, Mobbin, the Vid IQ, all of these.")
    }
}
