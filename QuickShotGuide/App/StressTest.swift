import AppKit
import QuickShotGuideKit

/// Watches the main thread from another thread: every few milliseconds it asks the main thread to answer
/// and times how long that takes. A slow answer is a hitch a person would feel as the app freezing.
nonisolated final class MainThreadWatchdog: @unchecked Sendable {
    private let lock = NSLock()
    private var running = true
    private var stage = "start"
    private var worst: [String: Double] = [:]
    private var over50: [String: Int] = [:]
    private var over100: [String: Int] = [:]
    private var lost: [String: Double] = [:]

    init() {
        let thread = Thread { [self] in loop() }
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    private func loop() {
        while true {
            lock.lock(); let go = running; lock.unlock()
            guard go else { return }
            let sent = DispatchTime.now().uptimeNanoseconds
            let answered = DispatchSemaphore(value: 0)
            DispatchQueue.main.async { answered.signal() }
            answered.wait()
            let ms = Double(DispatchTime.now().uptimeNanoseconds - sent) / 1e6
            lock.lock()
            worst[stage] = max(worst[stage] ?? 0, ms)
            if ms > 50 { over50[stage, default: 0] += 1 }
            if ms > 100 { over100[stage, default: 0] += 1 }
            if ms > 17 { lost[stage, default: 0] += ms }
            lock.unlock()
            usleep(3000)
        }
    }

    /// Names what the app is doing from now on, so hitches are counted against it.
    func enter(_ name: String) { lock.lock(); stage = name; lock.unlock() }

    /// Stops watching. Per stage: the worst hitch, how many were over 50 and 100 ms, and the time lost to hitches.
    func stop() -> [String: [String: Double]] {
        lock.lock(); defer { lock.unlock() }
        running = false
        var out: [String: [String: Double]] = [:]
        for (name, ms) in worst {
            out[name] = ["worstMs": ms.rounded(), "over50ms": Double(over50[name] ?? 0),
                         "over100ms": Double(over100[name] ?? 0), "lostMs": (lost[name] ?? 0).rounded()]
        }
        return out
    }
}

/// `Quick Shot Guide --self-test stress [--cycles 8] [--scale 2] [--no-mic] [--no-model] [--autosave]`
/// Walks the real capture loop with nobody at the keyboard: screenshot, caption card, a mark and a blur,
/// next step, and Done at the end, while the watchdog times every hitch. `--scale 2` takes each screenshot
/// at twice the display's size, which is what a Retina MacBook produces.
enum StressTest {
    static let captions = [
        "Okay so first you want to click on the New Invoice button up at the top right",
        "Type the customer's name in the box and um pick them from the list",
        "Then go ahead and choose the due date, but only if the customer asked for one",
        "Click Send and wait for the green tick before you close the window",
    ]

    static func number(_ flag: String) -> Double? {
        let a = CommandLine.arguments
        guard let i = a.firstIndex(of: flag), a.indices.contains(i + 1) else { return nil }
        return Double(a[i + 1])
    }

    static func wait(_ seconds: Double, until done: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if done() { return true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return done()
    }

    static func run() async -> [String: Any] {
        var out: [String: Any] = [:]
        let args = CommandLine.arguments
        guard CGPreflightScreenCaptureAccess() else {
            return ["pass": false, "reason": "Screen Recording isn't allowed for this copy of Quick Shot Guide."]
        }
        guard let screen = NSScreen.main else { return ["pass": false, "reason": "no screen"] }
        let cycles = Int(number("--cycles") ?? 8)
        let root = FileManager.default.temporaryDirectory.appending(path: "QuickShotGuideStress-\(UUID().uuidString)")
        let suite = "QuickShotGuideStress"
        UserDefaults().removePersistentDomain(forName: suite)
        let settings = AppSettings(defaults: UserDefaults(suiteName: suite) ?? .standard)
        settings.hasSeenWelcome = true
        settings.startListening = !args.contains("--no-mic")
        settings.cleanupEnabled = !args.contains("--no-model")
        let app = AppModel(store: GuideStore(root: root), settings: settings)
        AppModel.shared = app
        app.statusItem = StatusItemController(app: app)
        if args.contains("--autosave") {
            let folder = root.appending(path: "PDFs")
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            settings.autoSaveBookmark = try? folder.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
            settings.autoSave = true
        }
        ScreenCapturer.testScale = number("--scale").map { CGFloat($0) }
        out["scale"] = Double(ScreenCapturer.testScale ?? screen.backingScaleFactor)
        out["microphone"] = settings.startListening
        out["model"] = settings.cleanupEnabled ? (CaptionCleaner.unavailableReason ?? "available") : "off"

        let v = screen.visibleFrame
        let rects = [
            CGRect(x: v.midX - 320, y: v.midY - 200, width: 640, height: 400),
            CGRect(x: v.minX + 40, y: v.minY + 40, width: min(1400, v.width - 80), height: min(860, v.height - 80)),
            CGRect(x: v.maxX - 620, y: v.maxY - 70, width: 600, height: 60),
            v,
        ]
        let dog = MainThreadWatchdog()
        var rows: [[String: Any]] = []
        var failure: String?
        for i in 0..<cycles {
            let rect = rects[i % rects.count].integral
            dog.enter("1 screenshot to card")
            let t0 = Date()
            app.capture.testCapture(rect: rect, screen: screen)
            guard await wait(15, until: { app.capture.phase == .captioning }) else { failure = "step \(i + 1): the card never appeared"; break }
            let cardMs = Int(Date().timeIntervalSince(t0) * 1000)
            dog.enter("2 captioning")
            try? await Task.sleep(for: .milliseconds(1400))
            let listening = "\(app.dictation.status)"
            if let id = app.capture.guideID, let doc = app.library.document(for: id), let step = doc.guide.steps.last {
                doc.addMark(Mark(kind: .box, start: CGPoint(x: 0.2, y: 0.2), end: CGPoint(x: 0.5, y: 0.45)), to: step.id)
                try? await Task.sleep(for: .milliseconds(200))
                doc.addBlur(CGRect(x: 0.6, y: 0.6, width: 0.2, height: 0.1), to: step.id)
                try? await Task.sleep(for: .milliseconds(400))
            }
            // Wherever the screenshot was taken, the card shows it in the middle of the screen.
            if let shown = app.capture.testCardImageFrame {
                if abs(shown.midX - v.midX) > 1 || !v.insetBy(dx: -1, dy: -1).contains(shown) { failure = "step \(i + 1): the card wasn't in the middle of the screen" }
            } else {
                failure = "step \(i + 1): no card"
            }
            dog.enter("3 next step")
            let t1 = Date()
            app.capture.testNext(saying: Self.captions[i % Self.captions.count])
            guard await wait(15, until: { app.capture.phase == .selecting || app.capture.phase == .recording }) else {
                failure = "step \(i + 1): Next Step never finished"; break
            }
            let nextMs = Int(Date().timeIntervalSince(t1) * 1000)
            dog.enter("4 crosshair up")
            try? await Task.sleep(for: .milliseconds(700))
            rows.append(["step": i + 1, "points": "\(Int(rect.width))x\(Int(rect.height))",
                         "releaseToCardMs": cardMs, "returnToCrosshairMs": nextMs,
                         "dictation": listening])
        }
        if failure == nil {
            dog.enter("5 done")
            let t2 = Date()
            app.capture.finishGuide()
            let opened = await wait(40, until: { NSApp.windows.contains { $0.isVisible && !($0 is NSPanel) && $0.contentViewController != nil } })
            out["doneToWindowMs"] = Int(Date().timeIntervalSince(t2) * 1000)
            if !opened { failure = "Done never opened a window" }
            dog.enter("6 window open")
            // Captions are tidied behind the window; give them time to land.
            _ = await wait(40, until: {
                (app.library.store.loadAll().first?.steps.filter { !($0.short ?? "").isEmpty }.count ?? 0) == cycles
            })
            try? await Task.sleep(for: .seconds(2))
            let guides = app.library.store.loadAll()
            out["title"] = guides.first?.title ?? ""
            out["stepsSaved"] = guides.first?.steps.count ?? 0
            out["captionsCleaned"] = guides.first?.steps.filter { !($0.short ?? "").isEmpty }.count ?? 0
            out["imagesOnDisk"] = guides.first.map { g in g.steps.filter { FileManager.default.fileExists(atPath: app.library.store.imageURL(g, $0).path) }.count } ?? 0
            out["blursSaved"] = guides.first?.steps.map(\.blurs.count).reduce(0, +) ?? 0
        }
        let stalls = dog.stop()
        out["hitches"] = stalls
        out["steps"] = rows
        // The loop itself (screenshot, card, caption, next step) must never hitch for a tenth of a second.
        // Opening the Pick a Look window is a one-off and is allowed a little longer.
        let worstLoop = stalls.filter { !$0.key.hasPrefix("5") && !$0.key.hasPrefix("6") }.values.map { $0["worstMs"] ?? 0 }.max() ?? 0
        out["worstDoneHitchMs"] = stalls["5 done"]?["worstMs"] ?? 0
        out["worstHitchMs"] = worstLoop
        out["slowestCardMs"] = rows.compactMap { $0["releaseToCardMs"] as? Int }.max() ?? 0
        out["slowestCrosshairMs"] = rows.compactMap { $0["returnToCrosshairMs"] as? Int }.max() ?? 0
        if let failure { out["reason"] = failure }
        out["pass"] = failure == nil && worstLoop < 100 && (stalls["5 done"]?["worstMs"] ?? 0) < 300 && (out["stepsSaved"] as? Int) == cycles
            && (out["imagesOnDisk"] as? Int) == cycles && (out["captionsCleaned"] as? Int) == cycles
        try? FileManager.default.removeItem(at: root)
        return out
    }
}
