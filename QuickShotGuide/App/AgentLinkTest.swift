import AppKit
import SwiftUI
import QuickShotGuideKit

/// `Quick Shot Guide --self-test agent`: the agent link end to end inside the sandboxed app, on the fixture guide
/// and a folder in the app's own temporary space: connect, switch a guide on, change it, switch it off,
/// disconnect. Also draws the Agent settings pane. No permissions needed.
enum AgentLinkTest {
    @MainActor
    static func run() async -> [String: Any] {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appending(path: "AgentTest-\(UUID().uuidString)")
        let folder = root.appending(path: "skills")
        let store = GuideStore(root: root.appending(path: "library"))
        let defaults = UserDefaults(suiteName: "QuickShotGuideAgentTest") ?? .standard
        defaults.removePersistentDomain(forName: "QuickShotGuideAgentTest")
        let settings = AppSettings(defaults: defaults)
        settings.hasSeenWelcome = true
        let app = AppModel(store: store, settings: settings)
        AppModel.shared = app
        var done: [String] = []
        func fail(_ why: String) -> [String: Any] { ["pass": false, "reason": why, "done": done] }
        func exists(_ path: String) -> Bool { fm.fileExists(atPath: folder.appending(path: path).path) }
        func skillFolders() -> [String] {
            ((try? fm.contentsOfDirectory(atPath: folder.path)) ?? []).filter { !$0.hasPrefix(".") }.sorted()
        }
        /// Lets the link's own delayed sync run, then syncs once more and returns that outcome.
        func settle() async -> SkillSync.Outcome? {
            // Up to a minute: the first sync in a fresh app reads each screenshot's words with Vision,
            // which took about 28 s while Vision loaded (Nov 25, 2026); after that it is under a second.
            for _ in 0..<120 {
                try? await Task.sleep(for: .seconds(0.5))
                if let outcome = await app.agentLink.sync() { return outcome }
            }
            return nil
        }

        guard var guide = try? FixtureFactory.install(into: store, stepCount: 4) else { return fail("couldn't install the fixture guide") }
        app.library.refresh()

        // Connect: a folder of the app's own stands in for the one a person picks in the panel.
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            settings.agentBookmark = try folder.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        } catch {
            return fail("couldn't bookmark the folder: \(error.localizedDescription)")
        }
        guard app.agentLink.folder != nil else { return fail("the bookmark didn't resolve") }
        done.append("connected")

        // Switch the guide on.
        guard app.agentLink.setShared(true, guide), await settle() != nil else {
            return fail("switching on failed: \(app.agentLink.lastError ?? "no outcome")")
        }
        let first = SkillExporter.name(for: guide.displayTitle)
        guard exists("\(first)/SKILL.md"), exists("\(first)/assets/step-04.png"), exists(SkillSync.manifestName) else {
            return fail("the skill folder wasn't written: \(skillFolders())")
        }
        done.append("shared: \(first)")

        // Change the guide: a new title and one step fewer.
        guide.title = "Bill the Client"
        guide.steps.removeLast()
        guard (try? store.save(guide)) != nil, await settle() != nil else { return fail("saving the change failed") }
        guard skillFolders() == ["bill-the-client"], !exists("bill-the-client/assets/step-04.png") else {
            return fail("the change didn't carry over: \(skillFolders())")
        }
        done.append("updated: bill-the-client")

        // The pane, connected, with the guide switched on.
        var shots: [String: String] = [:]
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 480, height: 420), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: AgentPane(app: app).frame(width: 480).background(.background))
        SnapshotRunner.hide(window)
        try? await Task.sleep(for: .seconds(1))
        shots["settings-agent"] = SnapshotRunner.snapshot(window)
        window.orderOut(nil)

        // Switch it off.
        guard !app.agentLink.setShared(false, guide), await settle() != nil else { return fail("switching off failed") }
        guard skillFolders().isEmpty, SkillSync.manifest(in: folder).folders.isEmpty else {
            return fail("the skill wasn't removed: \(skillFolders())")
        }
        done.append("removed")

        // On again, then disconnect: Quick Shot Guide's skills go and the folder is forgotten.
        guard app.agentLink.setShared(true, guide), await settle() != nil, skillFolders() == ["bill-the-client"] else {
            return fail("switching on again failed")
        }
        await app.agentLink.disconnect()
        guard skillFolders().isEmpty, settings.agentBookmark == nil else { return fail("disconnect left something behind: \(skillFolders())") }
        done.append("disconnected")

        try? fm.removeItem(at: root)
        return ["pass": true, "done": done, "snapshots": shots]
    }
}
