import Testing
import Foundation
import CoreGraphics
@testable import QuickShotGuideKit

/// Item 14: seamless dictation. What is saved and shown, from what was said.
@Suite struct SpokenPipelineTests {
    static let page = ClickCaptionTests.page
    static let prefs = MarkPreferences(auto: .box, colorHex: "", spoken: true)

    // MARK: 14a. Lists, tips and warnings with no command words

    @Test func sequenceWordsMakeBullets() {
        let s = SpokenStructure.structure("First click Export, then choose CSV, and finally pick a folder.")
        #expect(s.action == "Click Export.")
        #expect(s.blocks == [.bullet("Choose CSV."), .bullet("Pick a folder.")])
        let t = SpokenStructure.structure("Open Settings. Next turn on Wi-Fi. After that pick your network.")
        #expect(t.action == "Open Settings.")
        #expect(t.blocks == [.bullet("Turn on Wi-Fi."), .bullet("Pick your network.")])
    }

    @Test func anAnnouncedListIsAList() {
        let s = SpokenStructure.structure("Click Export. There are three things to check. One, the date. Two, the total. Three, the name.")
        #expect(s.action == "Click Export.")
        #expect(s.blocks == [.bullet("The date."), .bullet("The total."), .bullet("The name.")])
    }

    @Test func asidesBecomeTipsAndWarnings() {
        let s = SpokenStructure.structure("Click Send. By the way, you can schedule it. Make sure you don't send it twice.")
        #expect(s.action == "Click Send.")
        #expect(s.blocks == [.note(.tip, "You can schedule it."), .note(.warning, "Make sure you don't send it twice.")])
        #expect(SpokenStructure.structure("Click Save. Heads up, it takes a minute.").blocks == [.note(.tip, "It takes a minute.")])
        #expect(SpokenStructure.structure("Click Delete. Be careful, it can't be undone.").blocks == [.note(.warning, "It can't be undone.")])
        #expect(SpokenStructure.structure("Click Pay. Never share this code.").blocks == [.note(.warning, "Never share this code.")])
    }

    @Test func ordinaryProseStaysACaption() {
        for said in ["Click the first tab.", "If it fails, then try again.", "Choose the second option in the list.",
                     "Open the next page of results.", "Click Also Send To in the menu."] {
            let s = SpokenStructure.structure(said)
            #expect(s.blocks.isEmpty, "\(said) → \(s.blocks)")
            #expect(!s.action.isEmpty, "\(said)")
        }
    }

    // MARK: 14b. Command words never survive

    @Test func commandWordsNeverReachTheSavedText() {
        let said = "Um, click Save. Circle it in red. Add a bullet wait for the green tick. Tip you can press return. Warning, it signs you out. Title this account setup. Tag this security."
        let r = SpokenPipeline.process(said, text: Self.page, preferences: Self.prefs, focus: CGPoint(x: 0.71, y: 0.85), hasClick: true)
        let saved = [r.caption, r.full, r.title ?? ""].joined(separator: "\n").lowercased()
        for word in ["circle", "in red", "add a bullet", "tip you", "title this", "tag this", "um,", "warning,"] {
            #expect(!saved.contains(word), "“\(word)” survived: \(saved)")
        }
        #expect(r.caption == "Click Save.")
        #expect(r.full == "Click Save.\n- Wait for the green tick.\nTip: You can press return.\nWarning: It signs you out.")
        #expect(r.title == "Account setup" && r.tags == ["security"])
        #expect(r.marks.contains { $0.kind == .circle && $0.color == "FF3B30" })
        // The skill export and the vault use the same text.
        var g = Guide(title: r.title ?? "")
        var step = Step(imageFile: "a.png", pixelSize: CGSize(width: 10, height: 10), scale: 1, spoken: said, short: r.caption, full: r.full)
        step.marks = r.marks
        g.steps = [step]
        let skill = SkillExporter.markdown(g).lowercased()
        let vault = MarkdownVault.markdown(g, related: [], imagePaths: [:], name: "x").lowercased()
        for out in [skill, vault] {
            #expect(!out.contains("circle it") && !out.contains("add a bullet") && !out.contains("title this") && !out.contains("um,"))
        }
    }

    @Test func undoAndFillerNeverBecomeWords() {
        let r = SpokenPipeline.process("Click Export, circle it, undo that. Scratch that.")
        #expect(!r.full.lowercased().contains("undo") && !r.full.lowercased().contains("scratch"))
        #expect(r.understood.contains { $0.kind == .undo })
    }

    // MARK: 14c. What is shown live

    @Test func liveLabelsAndFeedback() {
        let r = SpokenPipeline.process("Click Export. Add a bullet choose CSV. Circle Save in red.")
        #expect(r.caption == "Click Export.")
        #expect(r.understood.map(\.kind) == [.bullet, .mark])
        #expect(r.understood[0].text == "Choose CSV.")
        #expect(r.understood[1].text == "red circle · Save")
        #expect(r.feedback == "Red circle · Save")
        #expect(SpokenPipeline.process("Click Export, then choose CSV.").feedback == "Bullet added")
        #expect(SpokenPipeline.process("Blur the email.").feedback == "Blurred")
    }

    @Test func aLabelCanBeKeptAsWordsOrUndone() {
        let said = "Click Export. Circle Save in red."
        let r = SpokenPipeline.process(said)
        let label = r.understood[0]
        // Kept as words: back in the caption, no mark.
        let words = SpokenPipeline.process(said, asWords: [label.source])
        #expect(!words.understood.contains { $0.kind == .mark })
        #expect(words.marks.isEmpty && words.caption == "Click Export.")
        #expect(words.blocks == [.bullet("Circle Save in red.")])
        // Undone: gone altogether.
        let gone = SpokenPipeline.process(said, dropped: [label.source])
        #expect(gone.understood.isEmpty && gone.full == "Click Export.")
    }

    // MARK: 14d. Markup Only

    @Test func markupOnlyWritesNoCaption() {
        let r = SpokenPipeline.process("Circle this in red. And this is the save button.", text: Self.page, preferences: Self.prefs,
                                       focus: CGPoint(x: 0.71, y: 0.85), hasClick: true, markupOnly: true)
        #expect(r.caption.isEmpty && r.full.isEmpty)
        #expect(r.marks.contains { $0.kind == .circle })
        let nothing = SpokenPipeline.process("This is the save button.", markupOnly: true)
        #expect(nothing.caption.isEmpty && nothing.feedback == "Didn’t catch a command")
        #expect(SpokenPipeline.process("Undo that.", markupOnly: true).commands == [.undoLast])
    }

    /// Undoing or keeping a note, and a bullet that came from "then", by the label shown.
    @Test func notesAndListBulletsCanBeUndoneOrKept() {
        let said = "Click Export. Add a bullet choose CSV. Then pick a folder."
        let r = SpokenPipeline.process(said)
        #expect(r.full == "Click Export.\n- Pick a folder.\n- Choose CSV.")
        let note = r.understood.first { $0.text == "Choose CSV." }!
        let gone = SpokenPipeline.process(said, dropped: [note.source])
        #expect(gone.full == "Click Export.\n- Pick a folder.")      // "add a bullet" went with it
        let listBullet = r.understood.first { $0.text == "Pick a folder." }!
        #expect(SpokenPipeline.process(said, dropped: [listBullet.source]).full == "Click Export.\n- Choose CSV.")
        // Kept as words: the note's words are plain words again, nothing taken as a command.
        let kept = SpokenPipeline.process("Click Export. Tip hold option.", asWords: [SpokenPipeline.process("Click Export. Tip hold option.").understood[0].source])
        #expect(kept.blocks.allSatisfy { if case .note = $0 { return false } else { return true } })
        #expect(kept.full.contains("Tip hold option"))
        #expect(!kept.full.contains("\u{2060}"))
    }

    /// The real-audio test on build 24: the recogniser ended the sentence after the command.
    @Test func aCommandOnItsOwnAppliesToTheNextSentence() {
        let r = SpokenPipeline.process("Click Displays. Add a bullet. Check the resolution. Add a bullet, check the refresh rate.")
        #expect(r.caption == "Click Displays.")
        #expect(r.blocks == [.bullet("Check the resolution."), .bullet("Check the refresh rate.")])
        let t = SpokenPipeline.process("Click Save. Add a tip. It autosaves. Add a warning. It overwrites.")
        #expect(t.blocks == [.note(.tip, "It autosaves."), .note(.warning, "It overwrites.")])
        #expect(SpokenPipeline.process("Click Save. Title this. Account setup.").title == "Account setup")
    }

    @Test func markCommandsInsideASentenceAreTakenOut() {
        // No shot (words after the last click): still never words in the guide.
        for said in ["Open Displays and highlight this in yellow.", "Open Displays. Highlight this in yellow.",
                     "Click Save. Circle this in red. Box this in green."] {
            let r = SpokenPipeline.process(said)
            let text = r.full.lowercased()
            #expect(!text.contains("highlight this") && !text.contains("circle this") && !text.contains("box this"), "\(said) → \(r.full)")
        }
        #expect(SpokenStructure.structure("Open Displays. Highlight this in yellow. Add a bullet.") == ("Open Displays.", []))
    }

    /// Words after a click that did not register: a new instruction is its own line, not a sub-step.
    @Test func aLaterInstructionWithoutASequenceWordIsItsOwnLine() {
        let s = SpokenStructure.structure("Go back to General. Open About to see the model and the memory.")
        #expect(s.action == "Go back to General.")
        #expect(s.blocks == [.paragraph("Open About to see the model and the memory.")])
        // With a sequence word it is still a bullet.
        #expect(SpokenStructure.structure("Go back to General. Then open About.").blocks == [.bullet("Open About.")])
        #expect(SpokenStructure.startsWithAction("Go to Settings") && SpokenStructure.startsWithAction("now click Save"))
        #expect(!SpokenStructure.startsWithAction("to see the model and the memory"))
    }
}


@Suite struct MakeSureTests {
    @Test func makeSureIsAnInstructionNotAWarning() {
        let s = SpokenStructure.structure("Open Date and Time. Make sure the time zone is right.")
        #expect(s.action == "Open Date and Time.")
        #expect(!s.blocks.contains { if case .note(.warning, _) = $0 { return true } else { return false } })
        #expect(StepText.structure("Click Save. Make sure the file name has no spaces.").contains("Warning") == false)
        // Warnings said as warnings stay warnings.
        #expect(SpokenStructure.structure("Click Send. Be careful, it goes to everyone.").blocks.contains { if case .note(.warning, _) = $0 { return true } else { return false } })
        #expect(SpokenStructure.structure("Click About. Do not share the serial number.").blocks.contains { if case .note(.warning, _) = $0 { return true } else { return false } })
        #expect(SpokenStructure.startsWithAction("Make sure the time zone is right."))
    }
}
