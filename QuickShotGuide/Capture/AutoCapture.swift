import AppKit
import SwiftUI
import QuickShotGuideKit

/// Auto capture: every click in another app becomes a step. The window under the pointer is captured as it
/// looked at the click, a click marker goes where you clicked, and whatever you said since the previous
/// click becomes that step's caption. Mouse clicks in other apps need no extra permission; keys would.
@Observable
final class AutoCaptureSession {
    let dictation: DictationService
    private let locale: Locale
    var steps = 0
    /// A message in place of the live words: macOS's own screen recording check is waiting for an answer.
    var notice: String?
    private(set) var busy = false
    @ObservationIgnored private var inFlight = 0
    /// Clicks taken but not yet made into steps: the count shows them at once, so a slow step never makes
    /// the bar look stuck.
    var waiting = 0
    /// The step number to show: steps made plus clicks still being made.
    var shownSteps: Int { steps + waiting }
    /// The last few steps, newest last, for the strip in the panel.
    struct Thumb: Identifiable { let id: UUID; let image: CGImage }
    var recent: [Thumb] = []
    /// The step last deleted from the strip and where it was, so Undo can put it back.
    var lastDeleted: (step: Step, index: Int)?
    /// Undo and keep-as-words choices on what was understood, and Markup Only, for the words in progress.
    let edits = SpokenEdits()
    @ObservationIgnored var onDelete: (UUID) -> Void = { _ in }
    @ObservationIgnored var onUndoDelete: () -> Void = {}
    /// Called for each click with the point (AppKit global coordinates) and a way to get the words said since
    /// the last click, called once the screenshot is taken; returns whether a step was made. Words a click
    /// doesn't take (no step was made) go with the next one.
    @ObservationIgnored var capture: (CGPoint, @escaping () async -> String) async -> Bool = { _, _ in false }
    @ObservationIgnored var onStop: (String) -> Void = { _ in }
    /// A click that didn't count (a double-click's second click), for the recording's log.
    @ObservationIgnored var onIgnoredClick: () -> Void = {}
    /// What was heard in earlier listening stretches (before a pause) that no click has used yet.
    private var carry = ""
    /// Which heard phrases (and words of a phrase still being heard) earlier clicks have already used.
    @ObservationIgnored private var split = HeardSplit()
    @ObservationIgnored private var lastClick = Date.distantPast
    @ObservationIgnored private var monitor: Any?
    /// Clicks closer together than this (double-clicks, fast retries) make only one step.
    static let minimumGap: TimeInterval = 0.6

    init(dictation: DictationService, locale: Locale, startingSteps: Int) {
        self.dictation = dictation
        self.locale = locale
        self.steps = startingSteps
    }

    /// The words that will go with the next click.
    var pending: String { testPending ?? DictationService.join(carry, split.pending(phrases: dictation.phrases, volatile: dictation.volatile)) }
    /// Self-tests only: words to show as if they had been said.
    var testPending: String?

    /// A sign in place of a silent "Listening…" when listening is getting nowhere.
    var hearingNotice: String? {
        guard dictation.isListening else { return nil }
        if dictation.hearing == .noInput { return String(localized: "No sound from the microphone. Check its input in System Settings › Sound.") }
        guard pending.isEmpty else { return nil }
        if dictation.backgroundSoundDropped {
            return String(localized: "The microphone went silent with Reduce background sound, so it’s off for this recording.")
        }
        switch dictation.hearing {
        case .noWords: return String(localized: "Hearing sound but no words. Move closer to the microphone.")
        case .noWordsYet:
            return Microphone.reduceBackgroundSound
                ? String(localized: "No words heard yet. Reduce background sound may be cancelling them (Settings › Capture).")
                : String(localized: "No words heard yet.")
        default: return nil
        }
    }

    func start(listen: Bool) {
        monitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in
            // Global monitors are called on the main thread.
            MainActor.assumeIsolated { self?.clicked(at: NSEvent.mouseLocation) }
        }
        // Steps from the voice: each finished sentence is looked at (see `heard`).
        dictation.onTranscript = { [weak self] _ in MainActor.assumeIsolated { self?.heard() } }
        if listen { resume() }
    }

    func toggleListening() {
        if dictation.isListening {
            Task {
                _ = await dictation.pause()
                carry = pending
                split = HeardSplit()
                split.phrasesUsed = dictation.phrases.count
            }
        } else {
            resume()
        }
    }

    private func resume() {
        split = HeardSplit()   // start() clears the transcript
        Task { await dictation.start(locale: locale) }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        dictation.onTranscript = nil
        voiceTask?.cancel()
        Task {
            if dictation.isListening { _ = await dictation.stop() }
            let trailing = DictationService.join(carry, split.pending(phrases: dictation.phrases, volatile: ""))
            carry = ""
            onStop(trailing)
        }
    }

    private func clicked(at point: CGPoint) {
        let now = Date()
        // Clicks are never ignored because the last one is still being made into a step: each is taken at once
        // and made in order. Only a double-click (or a second click a moment later) counts once.
        guard now.timeIntervalSince(lastClick) >= Self.minimumGap else { onIgnoredClick(); return }
        // A click on Quick Shot Guide's own panel or windows is never a step. Only the window actually in front at the
        // click counts: a Quick Shot Guide window behind another app must not swallow that app's clicks.
        let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first?.processIdentifier
        guard !Self.isOnOwnWindow(point, windows: Self.onScreenWindows(), primaryHeight: NSScreen.screens.first?.frame.maxY ?? 0,
                                  ownPID: ProcessInfo.processInfo.processIdentifier, ignoring: dock.map { [$0] } ?? []) else { return }
        lastClick = now
        voiceSinceClick = false
        busy = true
        inFlight += 1
        waiting += 1
        Task {
            _ = await capture(point) { await self.takeWords() }   // the count comes from the guide itself (refreshStrip)
            waiting -= 1
            inFlight -= 1
            busy = inFlight > 0
        }
    }

    /// The words for a click, taken once its screenshot is in. A phrase still being heard is given a moment to
    /// finish, so its last words are not left for the next step.
    // MARK: Steps from the voice

    /// Called for a finished sentence about something on screen with no click: captures and makes it a step
    /// when the screen shows what it names; returns whether it did. The second argument takes the words.
    @ObservationIgnored var voiceStep: ((String, @escaping () async -> String) async -> Bool)?
    @ObservationIgnored private var phrasesSeen = 0
    @ObservationIgnored private var voiceTask: Task<Void, Never>?
    /// At most one step from the voice between two clicks: talk that goes on about the screen joins it or waits
    /// for the next click.
    @ObservationIgnored private var voiceSinceClick = false
    /// How long after a sentence ends a click still counts as its click (then it's not a voice step).
    static let voiceWait: Duration = .milliseconds(1500)

    /// A new phrase was heard. A finished sentence that could be a step on its own waits a moment for a click;
    /// none comes, and it is offered as a voice step.
    private func heard() {
        let phrases = dictation.phrases
        guard phrases.count > phrasesSeen else { return }
        phrasesSeen = phrases.count
        guard !voiceSinceClick, let sentence = phrases.last, !sentence.isEmpty, VoiceStep.isCandidate(sentence), voiceStep != nil else { return }
        voiceTask?.cancel()
        let clickBefore = lastClick
        voiceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.voiceWait)
            guard let self, !Task.isCancelled, !self.busy, self.lastClick == clickBefore, !self.voiceSinceClick,
                  Date().timeIntervalSince(self.lastClick) > 2,
                  // What would be taken is a real sentence too, not a scrap left after the last click.
                  VoiceStep.isCandidate(CaptionRules.withoutFiller(self.pending)) else { return }
            self.busy = true
            let made = await self.voiceStep?(sentence) { await self.takeWords() } ?? false
            self.busy = self.inFlight > 0
            if made {
                self.voiceSinceClick = true
                self.notice = String(localized: "Step \(self.steps) captured from what you said")
                try? await Task.sleep(for: .seconds(2.5))
                if self.notice?.hasPrefix(String(localized: "Step")) == true { self.notice = nil }
            }
        }
    }

    /// The words said since the last step, taken for a step made another way (a drawn stroke).
    func takeWordsNow() async -> String { await takeWords() }

    private func takeWords() async -> String {
        if testPending == nil, !dictation.volatile.isEmpty {
            let heard = dictation.phrases.count
            for _ in 0..<Self.finishPhraseTicks where dictation.phrases.count == heard && !dictation.volatile.isEmpty {
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
        let words = DictationService.join(carry, split.take(phrases: dictation.phrases, volatile: dictation.volatile))
        carry = ""
        return words.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Up to a second for a phrase in progress to finish (tenths).
    static let finishPhraseTicks = 10

    /// The transcript after the first `count` characters; empty if the transcript was revised shorter.
    static func tail(_ text: String, from count: Int) -> String {
        guard count < text.count else { return "" }
        return String(text.dropFirst(count)).trimmingCharacters(in: .whitespaces)
    }

    // MARK: Where to capture

    struct WindowInfo {
        let bounds: CGRect   // Core Graphics space: top-left origin of the primary display
        let layer: Int
        let pid: pid_t
        let alpha: Double
        var id: CGWindowID = 0
    }

    /// Whether the frontmost window at `point` (windows are listed front to back) is one of Quick Shot Guide's own.
    /// The Dock's window is transparent and covers the whole screen above normal windows, so it is skipped.
    static func isOnOwnWindow(_ point: CGPoint, windows: [WindowInfo], primaryHeight: CGFloat, ownPID: pid_t, ignoring: Set<pid_t> = []) -> Bool {
        for w in windows where w.alpha > 0.01 && !ignoring.contains(w.pid) {
            let r = CGRect(x: w.bounds.minX, y: primaryHeight - w.bounds.maxY, width: w.bounds.width, height: w.bounds.height)
            if r.contains(point) { return w.pid == ownPID }
        }
        return false
    }

    /// Whether a click is on the Dock: on the screen but outside its visible frame, and not in the menu bar.
    /// (The Dock's own window covers the whole screen, so its bounds say nothing.) A hidden Dock is not found.
    static func isOnDock(_ point: CGPoint, screen: CGRect, visible: CGRect) -> Bool {
        guard screen.contains(point), !visible.contains(point) else { return false }
        return point.y < visible.maxY   // above the visible frame is the menu bar
    }

    /// A short band round a click on the Dock (the icons and a little above them), kept on the screen.
    static func dockArea(around point: CGPoint, screen: CGRect) -> CGRect {
        let size = CGSize(width: min(640, screen.width), height: min(200, screen.height))
        var r = CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height)
        r.origin.x = min(max(r.minX, screen.minX), screen.maxX - r.width)
        r.origin.y = min(max(r.minY, screen.minY), screen.maxY - r.height)
        return r.integral
    }

    /// The normal window under a click, with its whole frame in AppKit global coordinates (not clipped to the
    /// screen), so that window alone can be captured. Nil over the menu bar, Dock or desktop.
    /// macOS's own prompts and alerts (a permission request, a password sheet): a click there answers the
    /// system, it is not a step of the task.
    static let systemPromptApps: Set<String> = ["com.apple.UserNotificationCenter", "com.apple.SecurityAgent", "com.apple.CoreServicesUIAgent",
                                                "com.apple.universalaccessAuthWarn", "com.apple.coreservices.uiagent", "com.apple.tccd",
                                                "com.apple.ScreenContinuity", "com.apple.controlcenter.screencapture"]

    static func isOnSystemPrompt(_ point: CGPoint, windows: [WindowInfo], primaryHeight: CGFloat) -> Bool {
        for w in windows where w.alpha > 0.01 {
            let r = CGRect(x: w.bounds.minX, y: primaryHeight - w.bounds.maxY, width: w.bounds.width, height: w.bounds.height)
            guard r.contains(point) else { continue }
            // The frontmost window under the click decides.
            guard let id = NSRunningApplication(processIdentifier: w.pid)?.bundleIdentifier else { return false }
            return systemPromptApps.contains(id)
        }
        return false
    }

    static func clickedWindow(at point: CGPoint, windows: [WindowInfo], primaryHeight: CGFloat, ownPID: pid_t) -> (id: CGWindowID, frame: CGRect)? {
        for w in windows where w.layer == 0 && w.pid != ownPID && w.alpha > 0.01 {
            let r = CGRect(x: w.bounds.minX, y: primaryHeight - w.bounds.maxY, width: w.bounds.width, height: w.bounds.height)
            guard r.contains(point), r.width >= 80, r.height >= 60 else { continue }
            return w.id == 0 ? nil : (w.id, r.integral)
        }
        return nil
    }

    /// The area to capture for a click at `point` (AppKit global coordinates): the frontmost normal window
    /// under the pointer, or, over the menu bar, Dock or desktop, a region around the click.
    static func area(around point: CGPoint, windows: [WindowInfo], screens: [CGRect], primaryHeight: CGFloat,
                     ownPID: pid_t) -> CGRect? {
        guard let screen = screens.first(where: { $0.contains(point) }) ?? screens.first else { return nil }
        for w in windows where w.layer == 0 && w.pid != ownPID && w.alpha > 0.01 {
            let r = CGRect(x: w.bounds.minX, y: primaryHeight - w.bounds.maxY, width: w.bounds.width, height: w.bounds.height)
            guard r.contains(point), r.width >= 80, r.height >= 60 else { continue }
            let clipped = r.intersection(screen)
            return clipped.isNull ? nil : clipped.integral
        }
        let size = CGSize(width: min(1000, screen.width), height: min(640, screen.height))
        var r = CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height)
        r.origin.x = min(max(r.minX, screen.minX), screen.maxX - r.width)
        r.origin.y = min(max(r.minY, screen.minY), screen.maxY - r.height)
        return r.integral
    }

    static func onScreenWindows() -> [WindowInfo] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return [] }
        return list.compactMap { w in
            guard let dict = w[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: dict as CFDictionary) else { return nil }
            return WindowInfo(bounds: bounds,
                              layer: w[kCGWindowLayer as String] as? Int ?? 0,
                              pid: (w[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value ?? 0,
                              alpha: (w[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1,
                              id: (w[kCGWindowNumber as String] as? NSNumber)?.uint32Value ?? 0)
        }
    }

    /// The click marker's position in the captured image's unit space (top-left origin).
    static func unitPoint(_ point: CGPoint, in rect: CGRect) -> CGPoint {
        CGPoint(x: min(max((point.x - rect.minX) / max(rect.width, 1), 0), 1),
                y: min(max((rect.maxY - point.y) / max(rect.height, 1), 0), 1))
    }
}

/// The small floating control shown while auto capture runs.
final class AutoCapturePanel: NSPanel {
    init(session: AutoCaptureSession, onStop: @escaping () -> Void) {
        let size = AutoCapturePanel.size
        let visible = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        let frame = CGRect(x: visible.midX - size.width / 2, y: visible.maxY - size.height - 12, width: size.width, height: size.height)
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .floating
        isFloatingPanel = true
        hidesOnDeactivate = false
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        isMovableByWindowBackground = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        contentView = NSHostingView(rootView: AutoCaptureView(session: session, onStop: onStop)
            .frame(width: size.width, height: size.height))
    }
    override var canBecomeKey: Bool { false }
    /// Only the control capsule: the panel covers nothing else, so clicks beside it reach the app below.
    static let size = CGSize(width: 560, height: 48)
}

/// The strip of the last steps, in its own panel just under the capsule and only as big as its thumbnails,
/// so it never covers anything it doesn't show.
final class StripPanel: NSPanel {
    private let host: NSHostingView<StripView>

    init(session: AutoCaptureSession) {
        host = NSHostingView(rootView: StripView(session: session))
        super.init(contentRect: CGRect(x: 0, y: 0, width: 10, height: 10), styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        level = .floating
        isFloatingPanel = true
        hidesOnDeactivate = false
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        contentView = host
    }
    override var canBecomeKey: Bool { false }

    /// Sizes the panel to its thumbnails and puts it under `capsule`; hides it when there is nothing to show.
    func fit(below capsule: CGRect, showing: Bool) {
        guard showing else { orderOut(nil); return }
        host.layoutSubtreeIfNeeded()
        let size = host.fittingSize
        setFrame(CGRect(x: capsule.midX - size.width / 2, y: capsule.minY - 8 - size.height, width: size.width, height: size.height), display: true)
        orderFrontRegardless()
    }
}

/// The last five steps. Hover one for × to delete it; Undo puts it back.
struct StripView: View {
    let session: AutoCaptureSession

    var body: some View {
        HStack(spacing: 8) {
            ForEach(session.recent) { thumb in
                StripThumb(thumb: thumb) { session.onDelete(thumb.id) }
            }
            if session.lastDeleted != nil {
                Button(String(localized: "Undo")) { session.onUndoDelete() }
                    .controlSize(.small)
                    .help(String(localized: "Put the deleted step back"))
            }
        }
        .padding(8)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .fixedSize()
    }
}

struct AutoCaptureView: View {
    let session: AutoCaptureSession
    let onStop: () -> Void

    static let thumbHeight: CGFloat = 64

    var body: some View { controls }

    private var controls: some View {
        HStack(spacing: 10) {
            Circle().fill(QuickTheme.record).frame(width: 9, height: 9)
                .opacity(session.busy ? 0.4 : 1)
                .accessibilityHidden(true)
            Text("Step \(session.shownSteps + 1)")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(QuickTheme.text)
                .monospacedDigit()
                .fixedSize()
                .accessibilityLabel(session.shownSteps == 1 ? String(localized: "1 step") : String(localized: "\(session.shownSteps) steps"))
            Button {
                session.toggleListening()
            } label: {
                Image(systemName: session.dictation.isListening ? "mic.fill" : "mic.slash",
                      variableValue: session.dictation.isListening ? max(0.15, session.dictation.level) : 1)
                    .foregroundStyle(session.dictation.isListening ? Color.primary : QuickTheme.muted)
                    .frame(width: 18)
            }
            .buttonStyle(.borderless)
            .help(session.dictation.isListening ? String(localized: "Stop listening") : String(localized: "Start listening"))
            .accessibilityLabel(session.dictation.isListening ? String(localized: "Stop listening") : String(localized: "Start listening"))
            // What was understood, not the raw words, on one line: the newest words show, the oldest cut off.
            // It gives way to everything else, so the count and Done are always there.
            Group {
                if let notice = session.notice ?? session.hearingNotice {
                    Text(notice).font(.callout).foregroundStyle(.orange).lineLimit(1).truncationMode(.tail)
                        .help(notice)
                } else {
                    UnderstoodLine(said: session.pending, edits: session.edits,
                                   placeholder: session.dictation.isListening ? String(localized: "Listening…") : "")
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            .clipped()
            .layoutPriority(-1)
            MarkupOnlyToggle(edits: session.edits)
                .fixedSize()
            // Undo takes the last step back; then it puts it back.
            if session.lastDeleted != nil {
                Button(String(localized: "Put Back")) { session.onUndoDelete() }
                    .buttonStyle(.glass)
                    .fixedSize()
            } else if let last = session.recent.last {
                Button(String(localized: "Undo")) { session.onDelete(last.id) }
                    .buttonStyle(.glass)
                    .help(String(localized: "Take the last step back"))
                    .fixedSize()
            }
            Button(action: onStop) { Text("Done").fontWeight(.semibold) }
                .buttonStyle(.glass)
                .fixedSize()
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .glassEffect(.regular, in: Capsule())
    }
}

/// One step in the Record strip: its screenshot, and × on hover.
private struct StripThumb: View {
    let thumb: AutoCaptureSession.Thumb
    let onDelete: () -> Void
    @State private var hovering = false

    var body: some View {
        let h = AutoCaptureView.thumbHeight
        let w = min(100, max(40, h * CGFloat(thumb.image.width) / CGFloat(max(thumb.image.height, 1))))
        Image(decorative: thumb.image, scale: 1)
            .resizable()
            .aspectRatio(contentMode: .fill)
            .frame(width: w, height: h)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.white.opacity(0.15)))
            .overlay(alignment: .topTrailing) {
                if hovering {
                    Button(action: onDelete) {
                        Image(systemName: "xmark.circle.fill")
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, .black.opacity(0.7))
                            .font(.system(size: 16))
                    }
                    .buttonStyle(.plain)
                    .padding(3)
                    .help(String(localized: "Delete this step"))
                    .accessibilityLabel(String(localized: "Delete this step"))
                }
            }
            .onHover { hovering = $0 }
    }
}
