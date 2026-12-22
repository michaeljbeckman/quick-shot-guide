import Testing
@testable import QuickShotGuideKit

@Suite struct TitleTests {
    @Test func fromClicksAndTheApp() {
        let captions = ["Click General", "Click Appearance", "Click Displays"]
        #expect(CaptionRules.fallbackTitle(captions, app: "System Settings") == "General, Appearance and Displays in System Settings")
        #expect(CaptionRules.fallbackTitle(["Click Save."], app: nil) == "Save")
        #expect(CaptionRules.fallbackTitle(["Tap Create PR", "Tap Create PR", "Tap Merge"], app: "GitHub") == "Create PR and Merge in GitHub")
        #expect(CaptionRules.fallbackTitle(["Click A", "Click B", "Click C", "Click D"], app: nil) == "A, B, C and more")
        #expect(CaptionRules.fallbackTitle(["Type your name in the box"], app: "Mail") == "Steps in Mail")
        #expect(CaptionRules.fallbackTitle([], app: nil) == CaptionRules.untitled)
        #expect(CaptionRules.fallbackTitle(["Click Save in the toolbar"], app: nil) == "Save")
    }

    @Test func aTitleThatIsOneStepIsNotATitle() {
        let captions = ["Click General", "Click Appearance"]
        #expect(CaptionRules.isOnlyAStep("Click General", captions: captions))
        #expect(CaptionRules.isOnlyAStep("Click General.", captions: captions))
        #expect(CaptionRules.isOnlyAStep("Tap the button", captions: captions))
        #expect(!CaptionRules.isOnlyAStep("Change the Appearance Settings", captions: captions))
    }

    /// A live run on build 19: a step in System Settings, then the Dock and Finder.
    @Test func stepsInSeveralApps() {
        let captions = ["Click Do Not Disturb", "Open Finder", "Click in Finder"]
        #expect(CaptionRules.fallbackTitle(captions, apps: ["System Settings", "Finder"]) == "Do Not Disturb, then Finder")
        #expect(CaptionRules.fallbackTitle(["Click Do Not Disturb", "Click in Finder"], apps: ["System Settings", "Finder"]) == "Do Not Disturb")
        #expect(CaptionRules.fallbackTitle(["Click here", "Click in the Dock"], apps: ["Finder"]) == "Steps in Finder")
        #expect(CaptionRules.fallbackTitle(["Click Save", "Click Export"], apps: ["Pages", "Pages"]) == "Save and Export in Pages")
    }
}

