import AppKit
import SwiftUI
import QuickShotGuideKit

/// `--self-test glass`: the menu bar panel and the Record capsule over a real macOS desktop picture, in light
/// and dark, so the Liquid Glass translucency shows. Drawn offscreen on sample guides; nothing on screen,
/// no screen capture, no microphone. PNGs go to Application Support/SelfTest/glass-shots.
enum GlassShotsTest {
    @MainActor
    static func run() async -> [String: Any] {
        guard let support = try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true) else {
            return ["pass": false, "reason": "no Application Support"]
        }
        let out = support.appending(path: "SelfTest/glass-shots")
        try? FileManager.default.removeItem(at: out)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let root = FileManager.default.temporaryDirectory.appending(path: "GlassShots-\(UUID().uuidString)")
        let store = GuideStore(root: root)
        let defaults = UserDefaults(suiteName: "QuickShotGuideGlassShots") ?? .standard
        defaults.removePersistentDomain(forName: "QuickShotGuideGlassShots")
        let settings = AppSettings(defaults: defaults)
        settings.hasSeenWelcome = true
        let app = AppModel(store: store, settings: settings)
        AppModel.shared = app
        for (i, s) in [("Send a weekly invoice", "Ledgerly"), ("Set up a new teammate", "Harbor Mail"), ("How to open an issue", "Google Chrome")].enumerated() {
            guard var g = try? FixtureFactory.install(into: store, stepCount: 4 + i) else { continue }
            g.title = s.0
            g.appName = s.1
            g.layout = GuideLayout.auto.rawValue
            g.updatedAt = Date().addingTimeInterval(TimeInterval(-600 * (3 - i)))
            try? store.save(g)
        }
        app.library.refresh()
        let wallpaper = NSImage(contentsOfFile: "/System/Library/Desktop Pictures/Sonoma.heic")
            ?? NSImage(contentsOfFile: "/System/Library/Desktop Pictures/Mac Blue.heic")
        let session = AutoCaptureSession(dictation: DictationService(), locale: .current, startingSteps: 2)
        session.testPending = "Open the issues tab. Circle this in red."
        var saved: [String] = []
        for dark in [false, true] {
            let scene = ZStack(alignment: .topTrailing) {
                Group {
                    if let wallpaper { Image(nsImage: wallpaper).resizable().scaledToFill() } else { Color.blue }
                }
                .frame(width: 1100, height: 720)
                .clipped()
                VStack(spacing: 0) {
                    HStack {
                        Spacer()
                        Image(systemName: "shoeprints.fill").font(.system(size: 13))
                        Text("Sun 12:05").font(.system(size: 13))
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 30)
                    .background(.ultraThinMaterial)
                    Spacer()
                }
                MenuPanelView(app: app) {}
                    .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .padding(.top, 40)
                    .padding(.trailing, 60)
                AutoCaptureView(session: session) {}
                    .frame(width: 600, height: 52)
                    .position(x: 400, y: 640)
            }
            .frame(width: 1100, height: 720)
            .environment(\.colorScheme, dark ? .dark : .light)
            let name = dark ? "panel-and-capsule-dark" : "panel-and-capsule-light"
            let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1100, height: 720), styleMask: [.borderless], backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            window.contentView = NSHostingView(rootView: scene)
            if let b64 = await WindowShotsTest.composited(window, wait: 2), let data = Data(base64Encoded: b64) {
                try? data.write(to: out.appending(path: "\(name).png"))
                saved.append(name)
            }
            window.orderOut(nil)
        }
        return ["pass": saved.count == 2, "saved": saved, "folder": out.path, "wallpaper": wallpaper != nil]
    }
}
