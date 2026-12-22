import AppKit
import QuickShotGuideKit

/// `--self-test library`: opens the Guides window the way File › All Guides does, with another app in front
/// and Quick Shot Guide as a menu bar app, and watches it for a few seconds: does it stay open and on screen?
enum LibraryWindowTest {
    @MainActor
    static func run() async -> [String: Any] {
        let root = FileManager.default.temporaryDirectory.appending(path: "LibraryTest-\(UUID().uuidString)")
        let store = GuideStore(root: root)
        _ = try? FixtureFactory.install(into: store, stepCount: 3)
        let defaults = UserDefaults(suiteName: "QuickShotGuideLibraryTest") ?? .standard
        defaults.removePersistentDomain(forName: "QuickShotGuideLibraryTest")
        let settings = AppSettings(defaults: defaults)
        settings.hasSeenWelcome = true
        let app = AppModel(store: store, settings: settings)
        AppModel.shared = app
        NSApp.setActivationPolicy(.accessory)
        // Another app in front, as when the person is working elsewhere: Quick Shot Guide gives up the front.
        NSApp.deactivate()
        try? await Task.sleep(for: .seconds(1))
        let frontBefore = NSWorkspace.shared.frontmostApplication?.localizedName ?? ""
        let closedBox = ClosedBox()
        let token = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { note in
            let window = note.object as? NSWindow
            MainActor.assumeIsolated { if window?.title == String(localized: "Your Guides") { closedBox.closed = true } }
        }
        defer { NotificationCenter.default.removeObserver(token) }
        app.windows.showAllGuides()
        var samples: [[String: Any]] = []
        for t in [0.2, 0.6, 1.0, 2.0, 3.0, 4.0] {
            try? await Task.sleep(for: .seconds(t - (samples.last?["t"] as? Double ?? 0)))
            let w = NSApp.windows.first { $0.title == String(localized: "Your Guides") }
            let onScreen = (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? [])
                .contains { ($0[kCGWindowNumber as String] as? Int) == w?.windowNumber }
            samples.append(["t": t, "exists": w != nil, "visible": w?.isVisible ?? false, "onScreen": onScreen,
                            "key": w?.isKeyWindow ?? false, "frame": w.map { NSStringFromRect($0.frame) } ?? "",
                            "policy": NSApp.activationPolicy().rawValue, "active": NSApp.isActive])
        }
        let last = samples.last ?? [:]
        let closed = closedBox.closed
        let stayed = (last["visible"] as? Bool ?? false) && (last["onScreen"] as? Bool ?? false) && !closed
        // A snapshot of the window as it looks.
        var out: [String: Any] = ["frontBefore": frontBefore, "samples": samples, "closed": closed, "pass": stayed]
        // The window as it really looks on screen (an off-screen drawing can't show the sidebar's materials).
        if let w = NSApp.windows.first(where: { $0.title == String(localized: "Your Guides") }), let screen = w.screen ?? NSScreen.main,
           let shot = try? await ScreenCapturer.capture(rect: w.frame, on: screen, showsCursor: false, content: nil, window: CGWindowID(w.windowNumber)) {
            out["snapshot"] = ImageProcessing.pngData(shot.image)?.base64EncodedString() ?? ""
        }
        out["collectionBehavior"] = NSApp.windows.first(where: { $0.title == String(localized: "Your Guides") })?.collectionBehavior.rawValue ?? 0
        return out
    }
}

@MainActor private final class ClosedBox { var closed = false }
