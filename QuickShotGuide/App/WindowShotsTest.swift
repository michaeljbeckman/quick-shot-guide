import AppKit
import SwiftUI
import QuickShotGuideKit
import ScreenCaptureKit

/// `--self-test windows`: every window a person meets in 1.1, in light and in dark, drawn offscreen on sample
/// guides made from fixtures (made-up apps): each Welcome page, the menu bar panel, the Record capsule (short and
/// long words), Your Guides, Settings with Use with your assistant, the guide window and Pick a Look.
/// No screen capture, no microphone, nothing on screen. PNGs go to Application Support/SelfTest/window-shots.
enum WindowShotsTest {
    @MainActor
    static func run() async -> [String: Any] {
        guard let support = try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true) else {
            return ["pass": false, "reason": "no Application Support"]
        }
        let out = support.appending(path: "SelfTest/window-shots")
        try? FileManager.default.removeItem(at: out)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let root = FileManager.default.temporaryDirectory.appending(path: "WindowShots-\(UUID().uuidString)")
        let store = GuideStore(root: root)
        let defaults = UserDefaults(suiteName: "QuickShotGuideWindowShots") ?? .standard
        defaults.removePersistentDomain(forName: "QuickShotGuideWindowShots")
        let settings = AppSettings(defaults: defaults)
        settings.hasSeenWelcome = true
        let app = AppModel(store: store, settings: settings)
        AppModel.shared = app
        var ids: [UUID] = []
        for (i, s) in [("Send a weekly invoice", "Ledgerly", "Click Invoices."), ("Set up a new teammate", "Harbor Mail", "Open Settings."),
                       ("Book a meeting room", "Sundial Calendar", "Click New Event.")].enumerated() {
            guard var g = try? FixtureFactory.install(into: store, stepCount: 4 + i) else { continue }
            g.title = s.0
            g.appName = s.1
            g.layout = GuideLayout.auto.rawValue
            if !g.steps.isEmpty { g.steps[0].short = s.2; g.steps[0].full = s.2 }
            g.updatedAt = Date().addingTimeInterval(TimeInterval(-600 * (3 - i)))
            try? store.save(g)
            ids.append(g.id)
        }
        app.library.refresh()
        var saved: [String] = []
        func write(_ name: String, _ b64: String?) {
            guard let b64, let data = Data(base64Encoded: b64) else { return }
            try? data.write(to: out.appending(path: "\(name).png"))
            saved.append(name)
        }
        func view<V: View>(_ v: V, size: CGSize, dark: Bool) async -> String? {
            let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            window.contentView = NSHostingView(rootView: v.frame(width: size.width, height: size.height).background(.background))
            let s = await composited(window)
            window.orderOut(nil)
            return s
        }
        let short = AutoCaptureSession(dictation: DictationService(), locale: .current, startingSteps: 2)
        short.testPending = "Open the issues tab."
        let long = AutoCaptureSession(dictation: DictationService(), locale: .current, startingSteps: 47)
        long.testPending = "So um what we're going to do here is basically go into the billing settings and then you know find the part where it says invoices and click on that one"
        for dark in [false, true] {
            let tag = dark ? "dark" : "light"
            for page in 0..<6 {
                write("welcome-\(page)-\(tag)", await view(WelcomeView(app: app, page: page), size: CGSize(width: 680, height: 560), dark: dark))
            }
            write("panel-\(tag)", await view(MenuPanelView(app: app) {}, size: CGSize(width: 360, height: 470), dark: dark))
            write("capsule-\(tag)", await view(AutoCaptureView(session: short) {}.padding(10), size: CGSize(width: 640, height: 72), dark: dark))
            write("capsule-long-\(tag)", await view(AutoCaptureView(session: long) {}.padding(10), size: CGSize(width: 640, height: 72), dark: dark))
            write("your-guides-\(tag)", await view(AllGuidesView(app: app), size: CGSize(width: 1080, height: 720), dark: dark))
            write("settings-\(tag)", await view(SimpleSettingsView(app: app), size: CGSize(width: 600, height: 820), dark: dark))
            if let id = ids.first {
                app.windows.openGuide(id)
                if let w = NSApp.windows.first(where: { $0.title == app.library.document(for: id)?.guide.displayTitle }) {
                    w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                    write("guide-\(tag)", await composited(w, wait: 2))
                    w.close()
                }
                app.windows.showLook(id)
                if let w = NSApp.windows.first(where: { $0.title == String(localized: "Pick a Look") }) {
                    w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                    write("look-\(tag)", await composited(w, wait: 2.5))
                    w.close()
                }
            }
        }
        for w in NSApp.windows { w.orderOut(nil) }
        try? FileManager.default.removeItem(at: root)
        return ["pass": saved.count >= 26, "count": saved.count, "saved": saved, "folder": out.path]
    }

    /// The window as the window server draws it (Liquid Glass and all), not as `cacheDisplay` redraws it: the
    /// window is put far off every screen, fully opaque, and ScreenCaptureKit takes that one window. Nothing shows
    /// on screen. Without Screen Recording it falls back to the offscreen drawing.
    @MainActor
    static func composited(_ window: NSWindow, wait: Double = 1.2) async -> String? {
        guard CGPreflightScreenCaptureAccess() else {
            SnapshotRunner.hide(window)
            try? await Task.sleep(for: .seconds(wait))
            return SnapshotRunner.snapshot(window)
        }
        window.alphaValue = 1
        window.orderFrontRegardless()
        window.setFrameOrigin(CGPoint(x: -20_000, y: -20_000))
        try? await Task.sleep(for: .seconds(wait))
        let id = CGWindowID(window.windowNumber)
        guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false),
              let scw = content.windows.first(where: { $0.windowID == id }) else {
            return SnapshotRunner.snapshot(window)
        }
        let config = SCStreamConfiguration()
        config.width = Int(window.frame.width * 2)
        config.height = Int(window.frame.height * 2)
        config.ignoreShadowsSingleWindow = true
        config.showsCursor = false
        guard let image = try? await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: scw),
                                                                      configuration: config) else {
            return SnapshotRunner.snapshot(window)
        }
        return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.base64EncodedString()
    }
}
