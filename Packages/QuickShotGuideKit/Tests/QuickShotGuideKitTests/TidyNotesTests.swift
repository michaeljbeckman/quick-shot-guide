import Testing
@testable import QuickShotGuideKit

@Suite struct TidyNotesTests {
    /// A step from a build 40 recording.
    @Test func chatterLeavesTheStep() {
        let full = """
        Click Allow.
        - Asked me to allow, and I'm gonna allow...
        - So, good.
        - So, all right, so it looks like I'm recording now.
        - I'm on step one and I've got my Finder artifact. on my computer, and I'm now going ahead and We're kind of just going through the motions now, right?
        """
        #expect(StepText.tidyNotes(full) == "Click Allow.")
    }

    @Test func fragmentsAndNarrationGo() {
        #expect(StepText.tidyNotes("Click Bills.\nTip: sometimes going ahead and checking") == "Click Bills.")
        #expect(StepText.tidyNotes("Click Home.\n- Out some other things here.") == "Click Home.")
        #expect(StepText.tidyNotes("Click at the top.\n- It seems like I'm on step one still, so I haven't.") == "Click at the top.")
    }

    @Test func oneUsefulNoteStays() {
        let full = "Click Export.\n- Choose CSV.\n- Pick a folder.\nWarning: This replaces the old file."
        #expect(StepText.tidyNotes(full) == "Click Export.\n- Choose CSV.\nWarning: This replaces the old file.")
        #expect(StepText.tidyNotes("Click Save.\nTip: Hold Option if you want every page.") == "Click Save.\nTip: Hold Option if you want every page.")
    }
}

@Suite struct BlankShotTests {
    @Test func flatIsBlank() {
        #expect(BlankShot.isBlank(pixels: [UInt8](repeating: 20, count: 640)))
        var p = [UInt8](repeating: 20, count: 640)
        for i in 0..<10 { p[i] = 255 }   // a few menu bar icons: still blank
        #expect(BlankShot.isBlank(pixels: p))
    }
    @Test func contentIsNot() {
        let p = (0..<640).map { UInt8(($0 * 7) % 256) }
        #expect(!BlankShot.isBlank(pixels: p))
    }
}
