import AppKit
import SwiftUI
import QuickShotGuideKit

/// Check This Guide: is each step still right? For each step the person brings the app to that screen and
/// presses Check. Quick Shot Guide captures the window in front (with the Screen Recording permission it already
/// has), reads it on this Mac and compares it with the step: still there, moved, renamed or gone. Steps that
/// fail are marked "Needs review". Nothing leaves the Mac.
@MainActor
@Observable
final class GuideChecker {
    let app: AppModel
    let doc: GuideDocument
    var index = 0
    var busy = false
    var lastResult: String?
    private(set) var counts = (ok: 0, flagged: 0, skipped: 0)
    @ObservationIgnored private var panel: NSPanel?
    private static var current: GuideChecker?

    init(app: AppModel, doc: GuideDocument) {
        self.app = app
        self.doc = doc
    }

    static func start(app: AppModel, doc: GuideDocument) {
        current?.close()
        guard !doc.guide.steps.isEmpty else { return }
        let checker = GuideChecker(app: app, doc: doc)
        current = checker
        checker.show()
    }

    var step: Step? { doc.guide.steps.indices.contains(index) ? doc.guide.steps[index] : nil }
    var finished: Bool { step == nil }

    private func show() {
        let size = CGSize(width: 460, height: 150)
        let visible = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        let p = NSPanel(contentRect: CGRect(x: visible.maxX - size.width - 24, y: visible.maxY - size.height - 24, width: size.width, height: size.height),
                        styleMask: [.titled, .closable, .nonactivatingPanel, .utilityWindow], backing: .buffered, defer: false)
        p.title = String(localized: "Check “\(doc.guide.displayTitle)”")
        p.level = .floating
        p.isFloatingPanel = true
        p.hidesOnDeactivate = false
        p.becomesKeyOnlyIfNeeded = true
        p.contentView = NSHostingView(rootView: GuideCheckerView(checker: self))
        p.orderFrontRegardless()
        panel = p
    }

    func close() {
        panel?.orderOut(nil)
        panel = nil
        if Self.current === self { Self.current = nil }
    }

    func skip() {
        counts.skipped += 1
        index += 1
        lastResult = nil
    }

    /// Captures the window in front, reads it and compares it with this step.
    func check() async {
        guard let step, !busy else { return }
        busy = true
        defer { busy = false }
        guard CGPreflightScreenCaptureAccess() else {
            lastResult = String(localized: "Quick Shot Guide needs Screen Recording to check. Turn it on in System Settings, Privacy & Security.")
            return
        }
        guard let original = doc.image(for: step) else { lastResult = String(localized: "This step has no screenshot."); return }
        let then = await ShotTextReader.read(original)
        guard let target = GuideCheck.target(of: step, shotText: then) else {
            lastResult = String(localized: "This step doesn’t name a button to look for. Skipped.")
            skip()
            return
        }
        // The window in front, other than Quick Shot Guide's own.
        let own = ProcessInfo.processInfo.processIdentifier
        let primaryHeight = NSScreen.screens.first?.frame.maxY ?? 0
        guard let w = AutoCaptureSession.onScreenWindows().first(where: { $0.layer == 0 && $0.pid != own && $0.alpha > 0.01 && $0.bounds.width >= 80 && $0.bounds.height >= 60 }) else {
            lastResult = String(localized: "Bring the app’s window to the front, then press Check.")
            return
        }
        let frame = CGRect(x: w.bounds.minX, y: primaryHeight - w.bounds.maxY, width: w.bounds.width, height: w.bounds.height)
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(CGPoint(x: frame.midX, y: frame.midY)) }) ?? NSScreen.main else { return }
        do {
            let shot = try await ScreenCapturer.capture(rect: frame, on: screen, showsCursor: false, content: nil, window: w.id)
            let now = await ShotTextReader.read(shot.image)
            let verdict = GuideCheck.check(label: target.label, at: target.at, in: now)
            doc.setReview(GuideCheck.review(for: verdict), for: step.id)
            switch verdict {
            case .ok: counts.ok += 1; lastResult = String(localized: "Step \(index + 1): “\(target.label)” is still there.")
            default: counts.flagged += 1; lastResult = String(localized: "Step \(index + 1): \(GuideCheck.review(for: verdict)?.note ?? "")")
            }
            index += 1
        } catch {
            lastResult = String(localized: "Couldn’t capture that window: \(error.localizedDescription)")
        }
    }
}

struct GuideCheckerView: View {
    let checker: GuideChecker

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let step = checker.step {
                Text("Step \(checker.index + 1) of \(checker.doc.guide.steps.count): \(StepText.action(step.caption(.short)))")
                    .font(.callout.weight(.semibold))
                    .lineLimit(2)
                Text("Bring the app to this step’s screen, then press Check.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("Done: \(checker.counts.ok) still right, \(checker.counts.flagged) need review, \(checker.counts.skipped) skipped.")
                    .font(.callout.weight(.semibold))
            }
            if let r = checker.lastResult {
                Text(r).font(.caption).lineLimit(2)
            }
            Spacer(minLength: 0)
            HStack {
                Spacer()
                if checker.finished {
                    Button(String(localized: "Close")) { checker.close() }.keyboardShortcut(.defaultAction)
                } else {
                    Button(String(localized: "Skip")) { checker.skip() }
                    Button(String(localized: "Done")) { checker.close() }
                    Button(String(localized: "Check")) { Task { await checker.check() } }
                        .keyboardShortcut(.defaultAction)
                        .disabled(checker.busy)
                }
            }
        }
        .padding(14)
        .frame(width: 460, height: 150)
    }
}
