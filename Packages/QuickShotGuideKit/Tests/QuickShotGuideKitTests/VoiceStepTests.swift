import Testing
import CoreGraphics
@testable import QuickShotGuideKit

/// Replay cases from a "Plugins" guide and scripted ones.
@Suite struct VoiceStepTests {
    let pluginsSpoken = [
        "All right, so good afternoon. I'm going to show you how to go ahead and use Claude and create some cla",
        "Plug-ins. so we're going click on the plug-. Plug-ins right here.",
        "Use. And this one right here is Adobe, so we're going to go ahead and look at Adobe's, but Adobe's not what we're interested in.",
        "We",
        "Want to look at figma here. Figma kind of shows us what we want. You can check these out right here. in terms of the related plug-ins, we can take a shot of these and add another step that this is the canva",
        "Canva. mobin, etetera, the Vid IQ, the lovable, all of these. So here's Mobbin right here.",
        "This is another good one that we used to use. you would go ahead and click. Connect.",
        "And then right here this pops up with the claw plug-in so we would go ahead and continue",
        "Sign in. Open desktop app, then we would be done.",
    ]
    let pluginsCaptions = ["Click Plugins.", "Click Plugins.", "Click Adobe.", "Click diagrams.", "Click Figma.", "Click Connector By Mobbin.",
                           "Click Connect.", "Click Continue.", "Sign in."]

    @Test func theTitleNamesWhatTheGuideIsAbout() {
        let t = CaptionRules.suggestedTitle(spoken: pluginsSpoken, apps: ["Claude"], captions: pluginsCaptions)
        #expect(t == "Connect plugins in Claude")
        #expect(CaptionRules.isOnlyAboutTheApp("How to use Claude", apps: ["Claude"]))
        #expect(!CaptionRules.isOnlyAboutTheApp("How to add plugins in Claude", apps: ["Claude"]))
    }

    @Test func aClickWithNoReadableNameIsDescribedFromWhatWasSaid() {
        #expect(ScreenWords.namedThing(in: "Want to look at figma here.", screen: ["Connectors", "Figma", "Canva", "Mobbin"]) == "Figma")
        #expect(ScreenWords.namedThing(in: "Want to look at this here.", screen: ["Figma"]) == nil)
    }

    let screen = ShotText(lines: [
        ReadLine("Connectors", box: CGRect(x: 0.3, y: 0.1, width: 0.12, height: 0.03)),
        ReadLine("Figma", box: CGRect(x: 0.32, y: 0.3, width: 0.08, height: 0.025)),
        ReadLine("Canva", box: CGRect(x: 0.32, y: 0.4, width: 0.08, height: 0.025)),
        ReadLine("Total due $1,240", box: CGRect(x: 0.6, y: 0.85, width: 0.2, height: 0.03)),
    ], aspect: 1.6)

    @Test func talkAboutSomethingOnScreenIsAStep() {
        #expect(VoiceStep.isCandidate("Want to look at Figma here."))
        #expect(VoiceStep.referent("Want to look at Figma here.", text: screen, pointer: nil) == CGRect(x: 0.32, y: 0.3, width: 0.08, height: 0.025))
        #expect(VoiceStep.referent("Notice the total due at the bottom.", text: screen, pointer: nil) == CGRect(x: 0.6, y: 0.85, width: 0.2, height: 0.03))
        // Pointing with the pointer resting on something readable.
        #expect(VoiceStep.referent("This one is the one we want.", text: screen, pointer: CGPoint(x: 0.35, y: 0.41)) != nil)
    }

    @Test func talkThatIsNotAStep() {
        // Too short, filler, a command, thinking aloud, someone else in the room.
        for s in ["Okay.", "All right, so good afternoon.", "Circle this in red.", "Hmm, let me think about that one.", "Can you hear me okay over there?", "Title this. Mac health check."] {
            #expect(!VoiceStep.isCandidate(s), "\(s)")
        }
        // A real sentence with nothing on screen to point at.
        #expect(VoiceStep.referent("We used this for our quarterly planning last year.", text: screen, pointer: nil) == nil)
        #expect(VoiceStep.referent("We used this for our quarterly planning last year.", text: screen, pointer: CGPoint(x: 0.9, y: 0.1)) == nil)
    }

    @Test func aVoiceStepIsFramedOnWhatWasNamed() throws {
        let f = try #require(VoiceStep.framing(around: CGRect(x: 0.32, y: 0.3, width: 0.08, height: 0.025), pixelSize: CGSize(width: 1600, height: 1000)))
        #expect(f.contains(CGPoint(x: 0.36, y: 0.31)))
        #expect(f.width < 0.7)
    }
}

/// What went wrong on two early recordings: voice steps boxed words inside a chat, and pictures cut
/// so tight the page couldn't be placed.
@Suite struct CalmerFramingTests {
    @Test func wordsInsideRunningTextAreNotWhatIsShown() {
        let chat = ShotText(lines: [
            ReadLine("We already did the quarterly supply report, so double check that the folder and the reminder", box: CGRect(x: 0.2, y: 0.4, width: 0.5, height: 0.02)),
            ReadLine("Plugins", box: CGRect(x: 0.02, y: 0.3, width: 0.06, height: 0.02)),
        ], aspect: 1.6)
        #expect(VoiceStep.referent("We already did the supply report for the quarter last week.", text: chat, pointer: nil) == nil)
        #expect(VoiceStep.referent("From there you have what are called Plugins here.", text: chat, pointer: nil) != nil)
        #expect(!VoiceStep.isCandidate("Here we go, let's go through it."))
        #expect(VoiceStep.isCandidate("Notice the total here."))
        #expect(!VoiceStep.isCandidate("Enterprise."))
    }

    @Test func picturesKeepALandmarkAndAtLeastHalfTheWindow() throws {
        let page = ShotText(lines: [
            ReadLine("Choose your seats", box: CGRect(x: 0.05, y: 0.05, width: 0.4, height: 0.06)),
            ReadLine("Starter", box: CGRect(x: 0.05, y: 0.3, width: 0.08, height: 0.03)),
            ReadLine("Professional", box: CGRect(x: 0.3, y: 0.3, width: 0.12, height: 0.03)),
            ReadLine("Select plan", box: CGRect(x: 0.06, y: 0.62, width: 0.1, height: 0.025)),
        ], controls: [CGRect(x: 0.05, y: 0.61, width: 0.13, height: 0.04)], aspect: 1.6)
        let f = try #require(Framing.suggest(text: page, click: CGPoint(x: 0.1, y: 0.63), marks: [], blurs: [], pixelSize: CGSize(width: 1600, height: 1000)))
        #expect(f.width >= 0.49)
        #expect(f.contains(CGPoint(x: 0.08, y: 0.31)))   // the "Starter" heading over the button
        // A click in running text: the whole window.
        let prose = ShotText(lines: [ReadLine("Your agents, everything goes for in terms of all of this and more", box: CGRect(x: 0.1, y: 0.5, width: 0.6, height: 0.02))], aspect: 1.6)
        #expect(Framing.suggest(text: prose, click: CGPoint(x: 0.3, y: 0.51), marks: [], blurs: [], pixelSize: CGSize(width: 1600, height: 1000)) == nil)
    }
}

@Suite struct CutOffTests {
    @Test func cutOffThoughtsAndLabelScraps() {
        #expect(!VoiceStep.isCandidate("So on Figma, you can go ahead and really get a good."))
        #expect(!VoiceStep.isCandidate("That you can use such as adobe, you can go"))
        #expect(VoiceStep.isCandidate("Governance, and all these different little features here that you have."))
        #expect(ClickCaption.tidyLabel("Build, manage, and") == "Build, manage")
        #expect(ClickCaption.tidyLabel("and better code") == "better code")
        #expect(ClickCaption.tidyLabel("Developer website A") == "Developer website")
        #expect(ClickCaption.tidyLabel("Save as PDF") == "Save as PDF")
    }
}
