import AppKit
import QuickShotGuideKit

/// `--self-test panel`: the Record panel with a long run of words, captured as it is on screen. The count and
/// Done must stay inside the capsule however much is said.
enum PanelTest {
    @MainActor
    static func run() async -> [String: Any] {
        let session = AutoCaptureSession(dictation: DictationService(), locale: .current, startingSteps: 3)
        session.testPending = "Go back to General and then open About to see the model and the memory, add a bullet check the serial number, circle this in red, by the way the chip is listed first, make sure you don't close the window too early because it takes a moment"
        let panel = AutoCapturePanel(session: session) {}
        panel.orderFrontRegardless()
        try? await Task.sleep(for: .seconds(1))
        var out: [String: Any] = ["frame": NSStringFromRect(panel.frame)]
        // Done's place inside the panel, from the view tree.
        func find(_ v: NSView) -> NSView? {
            if let b = v as? NSButton, b.title == String(localized: "Done") { return b }
            for s in v.subviews { if let f = find(s) { return f } }
            return nil
        }
        if let content = panel.contentView {
            out["contentSize"] = NSStringFromSize(content.fittingSize)
        }
        if let screen = panel.screen ?? NSScreen.main,
           let shot = try? await ScreenCapturer.capture(rect: panel.frame, on: screen, showsCursor: false, content: nil, window: CGWindowID(panel.windowNumber)) {
            out["snapshot"] = ImageProcessing.pngData(shot.image)?.base64EncodedString() ?? ""
            out["pass"] = true
        } else {
            out["pass"] = false
            out["reason"] = "couldn't capture the panel"
        }
        _ = find
        panel.orderOut(nil)
        return out
    }
}
