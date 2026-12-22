import Testing
import Foundation
@testable import QuickShotGuideKit

@Suite struct SpokenNotesTests {
    @Test func bulletsTipsWarnings() {
        let n = SpokenCommand.notes("Click Export. Add a bullet choose CSV. Tip hold option to export everything. Warning this replaces the old file.")
        #expect(n.rest == "Click Export.")
        #expect(n.blocks == [.bullet("Choose CSV."), .note(.tip, "Hold option to export everything."), .note(.warning, "This replaces the old file.")])
        #expect(StepText.adding(n.blocks, to: "Click Export.") == "Click Export.\n- Choose CSV.\nTip: Hold option to export everything.\nWarning: This replaces the old file.")
    }

    @Test func otherWordings() {
        #expect(SpokenCommand.notes("Next point pick a folder").blocks == [.bullet("Pick a folder.")])
        #expect(SpokenCommand.notes("Bullet: name the file").blocks == [.bullet("Name the file.")])
        #expect(SpokenCommand.notes("Note: this takes a minute").blocks == [.note(.tip, "This takes a minute.")])
        #expect(SpokenCommand.notes("Note that it saves itself").blocks == [.note(.tip, "That it saves itself.")])
        #expect(SpokenCommand.notes("Careful, it can't be undone").blocks == [.note(.warning, "It can't be undone.")])
        #expect(SpokenCommand.notes("Important you need admin rights").blocks == [.note(.warning, "You need admin rights.")])
    }

    @Test func titleAndTags() {
        let n = SpokenCommand.notes("Click Save. Title this monthly invoice. Tag this finance and invoices.")
        #expect(n.rest == "Click Save.")
        #expect(n.title == "Monthly invoice")
        #expect(n.tags == ["finance", "invoices"])
        #expect(SpokenCommand.notes("tag it work").tags == ["work"])
    }

    @Test func withMarkupInTheSameBreath() {
        let n = SpokenCommand.notes("Circle Save in red. Tip you can press command S.")
        #expect(n.rest == "Circle Save in red.")
        #expect(n.blocks == [.note(.tip, "You can press command S.")])
        // And the markup still reads.
        #expect(SpokenMarkup.asksForMarkup(n.rest))
    }

    @Test func undoThatDropsTheNote() {
        let n = SpokenCommand.notes("Click Save. Tip press return. Undo that. Warning it overwrites.")
        #expect(n.blocks == [.note(.warning, "It overwrites.")])
        #expect(n.rest == "Click Save.")
    }

    @Test func markupAndCaptionsAreNotNotes() {
        for said in ["warning here", "Important, this.", "tip on Save", "careful around Delete", "Note the order number",
                     "Click the Important tab", "Open Tips and choose one", "Read the warning label"] {
            let n = SpokenCommand.notes(said)
            #expect(n.blocks.isEmpty, "\(said) → \(n.blocks)")
            #expect(n.title == nil && n.tags.isEmpty, "\(said)")
        }
        #expect(SpokenCommand.notes("Click the Important tab").rest == "Click the Important tab")
    }

    @Test func notesNeverBecomeTheCaption() {
        let n = SpokenCommand.notes("Tip use the keyboard shortcut.")
        #expect(n.rest.isEmpty)
        #expect(n.blocks == [.note(.tip, "Use the keyboard shortcut.")])
    }

    /// Found in the end-to-end run: the model added a tip nobody said.
    @Test func madeUpNotesFromTheModelAreDropped() {
        #expect(CaptionRules.groundedOnly("Click Star\nTip: This helps identify the correct item.", spoken: "Click Star") == "Click Star")
        let said = "Click Export, then choose CSV. Careful, this replaces the old file."
        let full = "Click Export.\n- Choose CSV.\nWarning: This replaces the old file."
        #expect(CaptionRules.groundedOnly(full, spoken: said) == full)
    }

    @Test func bulletsStayAboveTheBoxes() {
        let full = StepText.adding([.note(.tip, "Press return."), .bullet("Wait for the tick.")], to: "Click Done.")
        #expect(full == "Click Done.\n- Wait for the tick.\nTip: Press return.")
        #expect(StepText.adding([.bullet("A.")], to: "Click Done.\n- A.") == "Click Done.\n- A.")   // said twice, kept once
    }
}

