import Testing
import Foundation
@testable import QuickShotGuideKit

@Suite struct SkillSyncTests {
    func input(_ title: String, steps: Int = 2) -> ExportInput {
        let made = FixtureFactory.guide(stepCount: steps)
        var guide = made.guide
        guide.title = title
        return ExportInput(guide: guide, images: made.images, style: Styles.clean, footer: "")
    }

    func folders(_ dir: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).filter { !$0.hasPrefix(".") }.sorted()
    }

    @Test func keepsTheFolderInStep() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appending(path: "quick-shot-guide-skill-sync-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: dir) }

        // Someone's own skill with the name a guide would take: never touched.
        let theirs = dir.appending(path: "close-the-register")
        try fm.createDirectory(at: theirs, withIntermediateDirectories: true)
        try Data("mine".utf8).write(to: theirs.appending(path: "SKILL.md"))

        let refund = input("Issue a Refund", steps: 3)
        let twin = input("Issue a Refund")
        let register = input("Close the Register")
        let first = try SkillSync.sync([refund, twin, register], into: dir)
        #expect(first.written == ["issue-a-refund", "issue-a-refund-2"])
        #expect(first.skipped == ["close-the-register"])
        #expect(first.removed.isEmpty)
        #expect(folders(dir) == ["close-the-register", "issue-a-refund", "issue-a-refund-2"])
        #expect(try String(contentsOf: theirs.appending(path: "SKILL.md"), encoding: .utf8) == "mine")
        let twinText = try String(contentsOf: dir.appending(path: "issue-a-refund-2/SKILL.md"), encoding: .utf8)
        #expect(twinText.hasPrefix("---\nname: issue-a-refund-2\n"))
        #expect(fm.fileExists(atPath: dir.appending(path: "issue-a-refund/assets/step-03.png").path))
        #expect(SkillSync.manifest(in: dir).folders == ["issue-a-refund": refund.guide.id, "issue-a-refund-2": twin.guide.id])

        // The first guide loses a step and the twin is switched off.
        var shorter = refund
        shorter.guide.steps.removeLast()
        let second = try SkillSync.sync([shorter], into: dir)
        #expect(second.written == ["issue-a-refund"])
        #expect(second.removed == ["issue-a-refund-2"])
        #expect(folders(dir) == ["close-the-register", "issue-a-refund"])
        #expect(!fm.fileExists(atPath: dir.appending(path: "issue-a-refund/assets/step-03.png").path))

        // Everything switched off: only the other person's skill is left.
        let third = try SkillSync.sync([], into: dir)
        #expect(third.removed == ["issue-a-refund"])
        #expect(folders(dir) == ["close-the-register"])
    }

    /// Syncs the fixture guide, with one rule, into $QUICKSHOTGUIDE_SYNC_DIR (an agent's real skills folder) for a
    /// hands-on trial; with QUICKSHOTGUIDE_SYNC_EMPTY set, syncs nothing, which takes Quick Shot Guide's skills out again.
    @Test func syncIntoARealFolder() throws {
        guard let dir = ProcessInfo.processInfo.environment["QUICKSHOTGUIDE_SYNC_DIR"] else { return }
        var trial = input("Send an Invoice from Ledgerly", steps: 5)
        trial.guide.steps[4].edited = "Click Send.\nWarning: If the invoice is over $500, stop and ask the owner before sending."
        let empty = ProcessInfo.processInfo.environment["QUICKSHOTGUIDE_SYNC_EMPTY"] != nil
        let outcome = try SkillSync.sync(empty ? [] : [trial], into: URL(fileURLWithPath: dir))
        print("SYNC written=\(outcome.written) removed=\(outcome.removed) skipped=\(outcome.skipped)")
    }

    @Test func numberedNamesFit() {
        let long = String(repeating: "a", count: 64)
        #expect(SkillSync.numbered(long, 12).count == 64)
        #expect(SkillSync.numbered("guide", 2) == "guide-2")
    }
}
