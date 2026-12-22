import Testing
import Foundation
@testable import QuickShotGuideKit

@Suite struct SpokenCommandTests {
    @Test func aloneTheyReachBack() {
        for said in ["Undo that.", "scratch that", "Delete that", "Never mind.", "Oops, undo that", "nevermind"] {
            let p = SpokenCommand.parse(said)
            #expect(p.rest.isEmpty, "\(said)")
            #expect(p.commands == [.undoLast], "\(said)")
            #expect(SpokenCommand.isOnlyCommand(said), "\(said)")
        }
        #expect(SpokenCommand.parse("Delete that step.").commands == [.deleteLastStep])
        #expect(SpokenCommand.parse("delete the last step").commands == [.deleteLastStep])
    }

    @Test func rightAfterMarkupTheMarkupGoes() {
        let p = SpokenCommand.parse("Circle Save in red, undo that, box it in green")
        #expect(p.commands.isEmpty)
        #expect(p.rest == "Box it in green")
        let q = SpokenCommand.parse("Click Save, circle it. Scratch that.")
        #expect(q.commands.isEmpty)
        #expect(q.rest == "Click Save")
    }

    @Test func wordsBeforeDeleteThatStepGoWithIt() {
        let p = SpokenCommand.parse("Click Save, delete that step")
        #expect(p.commands == [.deleteLastStep])
        #expect(p.rest.isEmpty)
    }

    @Test func neverACaption() {
        #expect(SpokenCommand.parse("Never mind").rest.isEmpty)
        #expect(SpokenCommand.parse("Scratch that, click Export").rest == "Click Export")
        #expect(SpokenCommand.parse("Scratch that, click Export").commands == [.undoLast])
    }

    @Test func ordinaryWordsStay() {
        for said in ["Click Undo", "Click Delete to remove that file", "Choose Never Mind in the dialog", "Click Undo That in the Edit menu"] {
            let p = SpokenCommand.parse(said)
            #expect(p.commands.isEmpty, "\(said)")
            #expect(p.rest == said, "\(said) → \(p.rest)")
        }
    }
}
