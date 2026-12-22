import AppKit
import SwiftUI
import QuickShotGuideKit

/// `--self-test ui`: draws each redesigned window (the menu bar panel, the Record capsule, Your guides,
/// Settings) offscreen on a temporary library of sample guides, and saves them as PNGs in
/// Application Support/SelfTest/ui-shots. No screen capture, no real guides, no microphone.
enum UIShotsTest {
    @MainActor
    static func run() async -> [String: Any] {
        guard let support = try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true) else {
            return ["pass": false, "reason": "no Application Support"]
        }
        let out = support.appending(path: "SelfTest/ui-shots")
        try? FileManager.default.removeItem(at: out)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let root = FileManager.default.temporaryDirectory.appending(path: "UIShots-\(UUID().uuidString)")
        let store = GuideStore(root: root)
        let defaults = UserDefaults(suiteName: "QuickShotGuideUIShots") ?? .standard
        defaults.removePersistentDomain(forName: "QuickShotGuideUIShots")
        let settings = AppSettings(defaults: defaults)
        settings.hasSeenWelcome = true
        let app = AppModel(store: store, settings: settings)
        AppModel.shared = app
        // Four sample guides (made-up apps), newest first in the library.
        let samples: [(String, String, String)] = [
            ("Send a weekly invoice", "Ledgerly", "Click Invoices."),
            ("Set up a new teammate", "Harbor Mail", "Open Settings."),
            ("Book a meeting room", "Sundial Calendar", "Click New Event."),
            ("How to open an issue", "Google Chrome", "Open the issues tab."),
        ]
        for (i, s) in samples.enumerated() {
            guard var g = try? FixtureFactory.install(into: store, stepCount: 4 + i) else { continue }
            g.title = s.0
            g.appName = s.1
            g.layout = GuideLayout.auto.rawValue
            if !g.steps.isEmpty { g.steps[0].short = s.2; g.steps[0].full = s.2 }
            g.updatedAt = Date().addingTimeInterval(TimeInterval(-3600 * (samples.count - i)))
            try? store.save(g)
        }
        app.library.refresh()
        var saved: [String] = []
        func save(_ name: String, _ base64: String?) {
            guard let base64, let data = Data(base64Encoded: base64) else { return }
            try? data.write(to: out.appending(path: "\(name).png"))
            saved.append(name)
        }
        save("1-menu-bar-panel", await SnapshotRunner.snapshotView(MenuPanelView(app: app) {}, size: CGSize(width: 360, height: 470)))
        let session = AutoCaptureSession(dictation: DictationService(), locale: .current, startingSteps: 2)
        session.testPending = "Open the issues tab."
        save("2-record-capsule", await SnapshotRunner.snapshotView(AutoCaptureView(session: session) {}.padding(10).background(Color(white: 0.85)),
                                                                   size: CGSize(width: 620, height: 64)))
        save("3-your-guides", await SnapshotRunner.snapshotView(AllGuidesView(app: app), size: CGSize(width: 1080, height: 720)))
        save("4-settings", await SnapshotRunner.snapshotView(SimpleSettingsView(app: app), size: CGSize(width: 560, height: 640)))
        let emptyApp = AppModel(store: GuideStore(root: root.appending(path: "empty")), settings: settings)
        save("5-your-guides-empty", await SnapshotRunner.snapshotView(AllGuidesView(app: emptyApp), size: CGSize(width: 900, height: 560)))
        AppModel.shared = app
        return ["pass": saved.count == 5, "saved": saved, "folder": out.path]
    }
}
