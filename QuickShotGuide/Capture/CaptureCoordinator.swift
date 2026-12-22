import AppKit
import Observation
import ScreenCaptureKit
import QuickShotGuideKit

/// The capture loop: shortcut → drag → caption bar → Return for the next step, ⌘Return to finish.
/// Every step is saved as soon as it exists, so quitting or crashing mid-guide loses nothing.
@Observable
final class CaptureCoordinator {
    enum Phase: Equatable { case idle, selecting, captioning, recording }

    private(set) var phase: Phase = .idle
    /// The guide being recorded, if any.
    private(set) var guideID: UUID?

    @ObservationIgnored private unowned let app: AppModel
    @ObservationIgnored private let overlay = CaptureOverlay()
    /// The dim and the travelling screenshot between letting go of the mouse and the step card.
    @ObservationIgnored private var stage: CaptureStage?
    private var auto: AutoCaptureSession?
    @ObservationIgnored private var autoPanel: AutoCapturePanel?
    @ObservationIgnored private var stripPanel: StripPanel?
    @ObservationIgnored private var stripFollow: NSObjectProtocol?
    @ObservationIgnored private var autoContent: ContentPrefetch?
    @ObservationIgnored private var barModel: CaptionBarModel?
    @ObservationIgnored private var currentStepID: UUID?
    @ObservationIgnored private var cleanupChain: Task<Void, Never>?
    @ObservationIgnored private var pendingCleanups = 0
    /// The marks and blurs the last spoken markup added, so "undo that" right after takes them back.
    /// The last Record step's fingerprint and click (AppKit global points), to drop a click that repeats it.
    @ObservationIgnored private var lastAutoShot: (stepID: UUID, print: [UInt8], click: CGPoint)?
    /// The window of the last Record click (nil over the menu bar or Dock), where it was, and its app: Done
    /// takes one closing screenshot of it when words were said after that click.
    @ObservationIgnored private var lastClickWindow: (id: CGWindowID?, point: CGPoint, app: String?)?
    /// A note command said just before a click with its words still to come ("Title this." … click … "Mac
    /// health check."): it goes in front of the next words.
    @ObservationIgnored private var danglingNote: String?
    @ObservationIgnored private var lastSpokenMarkup: (stepID: UUID, marks: [UUID], blurs: [CGRect])?

    init(app: AppModel) {
        self.app = app
    }

    var stepCount: Int {
        guard let guideID else { return 0 }
        return app.library.document(for: guideID)?.guide.steps.count ?? 0
    }

    var isRecording: Bool { phase != .idle }
    var isAutoCapturing: Bool { auto != nil }

    // MARK: Entry points

    /// The shortcut, New Guide and Add Step: starts a guide, or adds a step to the one being recorded.
    func newGuideOrAddStep() {
        if auto != nil { stopAutoCapture(); return }
        switch phase {
        case .idle:
            beginSelection(target: nil)
        case .recording:
            beginSelection(target: guideID)
        case .selecting, .captioning: break
        }
    }

    /// Markup Only on or off (⌥⇧⌘M by default) for the words being spoken now, in Record or the caption bar.
    func toggleMarkupOnly() {
        if let auto { auto.edits.markupOnly.toggle() } else if let barModel { barModel.edits.markupOnly.toggle() }
    }

    /// Record (⌥⇧⌘R, first in the menu): every click becomes a step until Done. Pressed again, it stops.
    /// During a guide made by dragging, the rest of the guide is recorded by clicks.
    func toggleRecord() {
        if auto != nil { stopAutoCapture(); return }
        guard phase == .idle || phase == .recording else { return }
        startAutoCapture()
    }

    /// Add Step from a guide window: records into that guide.
    func addStep(to id: UUID) {
        guard phase == .idle || (phase == .recording && guideID == id) else {
            if phase == .recording { beginSelection(target: guideID) }
            return
        }
        beginSelection(target: id)
    }

    /// Retake Screenshot: replaces one step's image; no caption bar.
    func retake(stepID: UUID, in id: UUID) {
        guard phase == .idle || phase == .recording else { return }
        guard ensureScreenPermission() else { return }
        let previous = phase
        phase = .selecting
        let content = ScreenCapturer.prefetchContent()
        hideAppWindowsForCapture()
        overlay.show(onSelect: { [weak self] rect, screen in
            guard let self else { return }
            Task {
                defer { self.phase = previous; self.restoreAppWindows() }
                do {
                    let shot = try await ScreenCapturer.capture(rect: rect, on: screen, showsCursor: self.app.settings.showPointer,
                                                                content: await content.value())
                    guard let doc = self.app.library.document(for: id) else { return }
                    let file = try await ImageWrites.write(shot.image, in: doc.store, guideID: id)
                    doc.replaceImage(stepID, file: file, pixelSize: CGSize(width: shot.image.width, height: shot.image.height),
                                     scale: shot.scale)
                } catch {
                    self.report(error)
                }
            }
        }, onCancel: { [weak self] in
            self?.phase = previous
            self?.restoreAppWindows()
        })
    }

    func finishGuide() {
        if auto != nil { stopAutoCapture(); return }
        if phase == .captioning, let model = barModel {
            Task { await commitCurrentStep(model: model); await finishRecording() }
        } else if phase == .recording {
            Task { await finishRecording() }
        } else if phase == .selecting, guideID != nil {
            overlay.hide()
            phase = .recording
            Task { await finishRecording() }
        }
    }

    /// The Shoot on Every Click switch changed. During a guide the change applies at once.
    func everyClickChanged() {
        if app.settings.shootOnEveryClick {
            if phase == .recording && auto == nil { startAutoCapture() }
        } else if auto != nil {
            keepRecordingAfterAuto = true
            stopAutoCapture()
        }
    }

    /// Set when auto capture is switched off mid-guide: the guide carries on by hand instead of finishing.
    @ObservationIgnored private var keepRecordingAfterAuto = false

    func discardGuide() {
        guard let id = guideID else { return }
        let alert = NSAlert()
        alert.messageText = String(localized: "Discard this guide?")
        alert.informativeText = String(localized: "Its screenshots and captions will be deleted. This can’t be undone.")
        alert.addButton(withTitle: String(localized: "Discard Guide"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.buttons.first?.hasDestructiveAction = true
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        stopWaitingForClick()
        let model = barModel
        closePanel()
        overlay.hide()
        lastShot = nil
        currentStepID = nil
        guideID = nil
        targetGuideID = nil
        phase = .idle
        app.statusItem?.update()
        app.windows.closeGuideWindow(id)
        // From here nothing still on its way for this guide (a caption, a blur) is written.
        app.library.document(for: id)?.isDeleted = true
        let writes = Array(imageWrites.values)
        Task {
            await model?.cancel()
            // A screenshot still being written would bring the folder back; let it land first.
            for write in writes { _ = await write.value }
            app.library.delete(id)
        }
    }

    // MARK: Auto capture

    /// Starts auto capture: each click in another app becomes a step until Stop.
    func startAutoCapture() {
        guard auto == nil, phase == .idle || phase == .recording else { return }
        guard ensureScreenPermission() else { return }
        stopWaitingForClick()
        noteSourceApp()
        let doc = documentForRecording()
        phase = .recording
        let session = AutoCaptureSession(dictation: app.dictation, locale: app.settings.dictationLocale,
                                         startingSteps: doc.guide.steps.count)
        session.capture = { [weak self] point, words in await self?.autoCapture(at: point, words: words) ?? false }
        if Features.voiceSteps {
            session.voiceStep = { [weak self] sentence, words in
                let made = await self?.voiceCapture(sentence, words: words) ?? false
                self?.logRecord("voice", ["sentence": sentence, "made": made])
                return made
            }
        }
        session.onIgnoredClick = { [weak self] in self?.logRecord("click-ignored", ["why": "double-click"]) }
        recordStarted = Date()
        recordLog = []
        // Hold Control-Shift to draw on the screen.
        if Features.liveDrawing {
            let pen = DrawPen { [weak self] points in Task { @MainActor in await self?.penStroke(points) } }
            pen.start()
            drawPen = pen
        }
        session.onStop = { [weak self] trailing in
            guard let self else { return }
            Task { await self.endAutoCapture(trailing: trailing) }
        }
        auto = session
        let prefetch = ScreenCapturer.prefetchContent()
        autoContent = prefetch
        // macOS may show its own screen recording check now (it does so from time to time, and for a newly
        // installed version). While it waits for an answer the panel says so and clicks are not steps.
        Task { [weak self, weak session] in
            try? await Task.sleep(for: .seconds(0.8))
            guard !prefetch.isReady, let session else { return }
            session.notice = String(localized: "macOS is asking about screen recording. Answer it, then carry on.")
            _ = await prefetch.value()
            session.notice = nil
            _ = self
        }
        session.onDelete = { [weak self] id in self?.deleteFromStrip(id) }
        session.onUndoDelete = { [weak self] in self?.undoStripDelete() }
        let panel = AutoCapturePanel(session: session) { [weak self] in self?.stopAutoCapture() }
        panel.orderFrontRegardless()
        autoPanel = panel
        stripPanel = StripPanel(session: session)
        // The capsule can be dragged; the strip follows it.
        stripFollow = NotificationCenter.default.addObserver(forName: NSWindow.didMoveNotification, object: panel, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.fitStrip() }
        }
        refreshStrip(doc)
        // Listening is on from the start. The first Record is where macOS asks for the microphone (its own prompt,
        // nothing of Quick Shot Guide's before it; App Review 5.1.1); a click on that prompt is never a step.
        session.start(listen: app.settings.startListening && Permissions.microphone != .denied && Permissions.hasMicrophone)
        app.statusItem?.update()
    }

    func stopAutoCapture() {
        auto?.stop()
    }

    private func autoCapture(at point: CGPoint, words: @escaping () async -> String) async -> Bool {
        guard let id = guideID, let doc = app.library.document(for: id) else { return false }
        // macOS's screen recording check is still up: this click was meant for it, not a step.
        if let autoContent, !autoContent.isReady { return false }
        let screens = NSScreen.screens
        let windows = AutoCaptureSession.onScreenWindows()
        let primaryHeight = screens.first?.frame.maxY ?? 0
        let ownPID = ProcessInfo.processInfo.processIdentifier
        // The window clicked, alone (nothing in front of it gets into the step); over the menu bar, Dock or
        // desktop, the area round the click.
        if AutoCaptureSession.isOnSystemPrompt(point, windows: windows, primaryHeight: primaryHeight) {
            logRecord("click-ignored", ["why": "system prompt"])
            return false
        }
        let frontBefore = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let clickScreen = screens.first(where: { $0.frame.contains(point) }) ?? screens.first
        let screenFrame = clickScreen?.frame ?? .zero
        let onDock = AutoCaptureSession.isOnDock(point, screen: screenFrame, visible: clickScreen?.visibleFrame ?? screenFrame)
        let clicked = onDock ? nil : AutoCaptureSession.clickedWindow(at: point, windows: windows, primaryHeight: primaryHeight, ownPID: ownPID)
        guard let rect = onDock ? AutoCaptureSession.dockArea(around: point, screen: screenFrame)
                : clicked?.frame ?? AutoCaptureSession.area(around: point, windows: windows, screens: screens.map(\.frame),
                                                            primaryHeight: primaryHeight, ownPID: ownPID),
              let screen = screens.first(where: { $0.frame.contains(point) }) ?? screens.first(where: { $0.frame.intersects(rect) }) else { return false }
        // A click on the Dock opens or switches to an app: the step says which ("Open Finder."). The app that
        // comes to the front within about a second is the answer; listening needs no permission.
        let opened: Task<String?, Never>? = onDock ? Task { @MainActor in
            let box = ActivatedApp()
            let token = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
                                                                          object: nil, queue: .main) { note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                MainActor.assumeIsolated {
                    if box.name == nil, let app, app.processIdentifier != ownPID { box.name = app.localizedName }
                }
            }
            defer { NSWorkspace.shared.notificationCenter.removeObserver(token) }
            for _ in 0..<12 {
                if let name = box.name { return name }
                // Already switched before the listener started.
                if let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != frontBefore,
                   front.processIdentifier != ownPID, let name = front.localizedName { return name }
                try? await Task.sleep(for: .milliseconds(100))
            }
            return box.name
        } : nil
        do {
            let shot = try await ScreenCapturer.capture(rect: rect, on: screen, showsCursor: false,
                                                        content: await autoContent?.value(), window: clicked?.id)
            let app = onDock ? nil : appName(at: point)
            // The picture is taken at the click, at once; the steps are then made one at a time, in click order, so
            // a quick run of clicks is never lost while the one before is still being read.
            // A picture of nothing (macOS gives black until Screen Recording is really on, or a bare desktop)
            // is never a step.
            if BlankShot.isBlank(shot.image) {
                blankShots += 1
                logRecord("click-ignored", ["why": "blank picture"])
                if blankShots >= 2 {
                    auto?.notice = String(localized: "The screen isn’t being captured yet. Quit Quick Shot Guide and open it again.")
                }
                return false
            }
            blankShots = 0
            let previous = stepTurn
            let turn = Task { @MainActor [weak self] () -> Bool in
                _ = await previous?.value
                guard let self else { return false }
                // The words are taken once the picture is in: a phrase still being heard can finish meanwhile.
                let said = await words()
                self.lastClickWindow = (clicked?.id, point, app)
                let before = doc.guide.steps.count
                let made = await self.addRecordedStep(shot.image, scale: shot.scale, click: AutoCaptureSession.unitPoint(point, in: rect),
                                                      at: point, app: app, spoken: said, doc: doc, dock: opened)
                self.logRecord("click", ["made": made, "steps": doc.guide.steps.count, "stepsBefore": before, "words": said,
                                         "skipped": doc.guide.skipped?.count ?? 0])
                if let last = doc.guide.steps.last { self.lastStepAt = (last.id, Date(), clicked?.id) }
                return made
            }
            stepTurn = turn
            return await turn.value
        } catch {
            if case ScreenCapturer.Failure.noPermission = error { stopAutoCapture(); report(error) }
            return false
        }
    }

    /// The last step made from a click with nothing said, and when; whether anything has been said this walk.
    @ObservationIgnored private var silentStep: (id: UUID, at: Date)?
    @ObservationIgnored private var heardSpeech = false

    /// Steps follow the talk. A click with nothing said, followed by a step that was talked about, is folded
    /// into it (its picture already shows where that click led); so is the first of two silent clicks in quick
    /// succession (a burst ending on one result). Folded steps are kept: "Show Skipped Clicks" puts them back.
    /// A walk with no talk at all keeps every click, as before.
    private func foldSilentClicks(before stepID: UUID, spoke: Bool, doc: GuideDocument) {
        guard Features.foldClicks else { return }
        defer {
            silentStep = spoke ? nil : (stepID, Date())
            if spoke { heardSpeech = true }
        }
        guard let prev = silentStep, prev.id != stepID,
              let earlier = doc.guide.steps.first(where: { $0.id == prev.id }), earlier.spoken.isEmpty,
              // A click on a named control (a tab, a button, a menu item) is a real step even with nothing said:
              // only clicks on nothing readable (empty space, a focus click) are folded.
              clickLabels[prev.id] == nil else { return }
        let burst = !spoke && Date().timeIntervalSince(prev.at) < 1.5
        guard (spoke && heardSpeech) || burst else { return }
        doc.skipStep(prev.id, before: stepID)
        refreshStrip(doc)
        auto?.notice = String(localized: "Skipped a click")
        let session = auto
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            if session?.notice == String(localized: "Skipped a click") { session?.notice = nil }
        }
    }

    @ObservationIgnored private var drawPen: DrawPen?
    /// Blank pictures in a row: two mean capture isn't working yet (permission just given).
    @ObservationIgnored private var blankShots = 0
    /// What happened during this recording, click by click and sentence by sentence, written beside the guide when
    /// Record ends (Application Support/Logs, on this Mac only), so a recording that came out wrong can be
    /// looked at afterwards. Times are seconds since Record started.
    @ObservationIgnored private var recordLog: [[String: Any]] = []
    @ObservationIgnored private var recordStarted = Date()

    func logRecord(_ kind: String, _ fields: [String: Any] = [:]) {
        var e = fields
        e["kind"] = kind
        e["t"] = (Date().timeIntervalSince(recordStarted) * 10).rounded() / 10
        recordLog.append(e)
    }

    private func writeRecordLog(guideID: UUID) {
        guard !recordLog.isEmpty, let support = try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true),
              let data = try? JSONSerialization.data(withJSONObject: recordLog, options: [.prettyPrinted]) else { return }
        let dir = support.appending(path: "Logs")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? data.write(to: dir.appending(path: "record-\(guideID.uuidString)-\(Int(recordStarted.timeIntervalSince1970)).json"))
        recordLog = []
    }

    /// The step being made from the last click; the next one waits for it (see `autoCapture`).
    @ObservationIgnored private var stepTurn: Task<Bool, Never>?
    /// The last step and when it was made, for a stroke drawn straight after it.
    @ObservationIgnored private var lastStepAt: (id: UUID, at: Date, window: CGWindowID?)?

    /// A stroke drawn over the screen while recording: a mark on the step just made (within a few seconds, same
    /// window), else a new step of the window under the stroke, with what was said as its words. Read as a clean
    /// circle, box or arrow (`PenShape`).
    private func penStroke(_ points: [CGPoint]) async {
        guard let id = guideID, let doc = app.library.document(for: id), let auto, !auto.busy else { return }
        let xs = points.map(\.x), ys = points.map(\.y)
        let center = CGPoint(x: (xs.min()! + xs.max()!) / 2, y: (ys.min()! + ys.max()!) / 2)
        let screens = NSScreen.screens
        let windows = AutoCaptureSession.onScreenWindows()
        let primaryHeight = screens.first?.frame.maxY ?? 0
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let target = AutoCaptureSession.clickedWindow(at: center, windows: windows, primaryHeight: primaryHeight, ownPID: ownPID)
        guard let rect = target?.frame ?? AutoCaptureSession.area(around: center, windows: windows, screens: screens.map(\.frame),
                                                                 primaryHeight: primaryHeight, ownPID: ownPID),
              let screen = screens.first(where: { $0.frame.contains(center) }) else { return }
        let unit = points.map { AutoCaptureSession.unitPoint($0, in: rect) }
        guard let shape = PenShape.recognize(unit, aspect: rect.width / max(rect.height, 1)) else { return }
        let mark = Mark(kind: shape.kind, start: shape.start, end: shape.end)
        // Straight after a step on the same window: the mark goes on that step.
        if let last = lastStepAt, Date().timeIntervalSince(last.at) < 6, last.window == target?.id,
           doc.guide.steps.last?.id == last.id {
            doc.addMark(mark, to: last.id)
            return
        }
        guard let shot = try? await ScreenCapturer.capture(rect: rect, on: screen, showsCursor: false,
                                                           content: await autoContent?.value(), window: target?.id) else { return }
        let said = await auto.takeWordsNow()
        let before = doc.guide.steps.count
        _ = await addRecordedStep(shot.image, scale: shot.scale, click: nil, at: center, app: appName(at: center),
                                  spoken: said, doc: doc, voice: true)
        guard doc.guide.steps.count > before, let step = doc.guide.steps.last else { return }
        doc.addMark(mark, to: step.id)
        let b = CGRect(x: min(shape.start.x, shape.end.x), y: min(shape.start.y, shape.end.y),
                       width: abs(shape.end.x - shape.start.x), height: abs(shape.end.y - shape.start.y))
        doc.setFraming(VoiceStep.framing(around: b, pixelSize: step.pixelSize), for: step.id)
        lastStepAt = (step.id, Date(), target?.id)
        lastClickWindow = (target?.id, center, appName(at: center))
        let note = String(localized: "Drawing added as step \(doc.guide.steps.count)")
        auto.notice = note
        try? await Task.sleep(for: .seconds(2))
        if auto.notice == note { auto.notice = nil }
    }

    /// The last step made from the voice: more said about the same thing joins it.
    @ObservationIgnored private var lastVoiceStep: (stepID: UUID, print: [UInt8], box: CGRect)?

    /// A step from the voice: the window under the pointer, captured now; a step only when it shows what the
    /// sentence names (or the pointer rests on something it points at). Framed on that, boxed, with the
    /// sentence as its words. Nothing captured is kept when it isn't a step.
    private func voiceCapture(_ sentence: String, words: () async -> String) async -> Bool {
        guard let id = guideID, let doc = app.library.document(for: id) else { return false }
        if let autoContent, !autoContent.isReady { return false }
        let point = NSEvent.mouseLocation
        let screens = NSScreen.screens
        let windows = AutoCaptureSession.onScreenWindows()
        let primaryHeight = screens.first?.frame.maxY ?? 0
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let clicked = AutoCaptureSession.clickedWindow(at: point, windows: windows, primaryHeight: primaryHeight, ownPID: ownPID)
        guard let rect = clicked?.frame ?? AutoCaptureSession.area(around: point, windows: windows, screens: screens.map(\.frame),
                                                                  primaryHeight: primaryHeight, ownPID: ownPID),
              let screen = screens.first(where: { $0.frame.contains(point) }) ?? screens.first(where: { $0.frame.intersects(rect) }),
              let shot = try? await ScreenCapturer.capture(rect: rect, on: screen, showsCursor: false,
                                                           content: await autoContent?.value(), window: clicked?.id) else { return false }
        let text = await ShotTextReader.read(shot.image)
        let pointer = AutoCaptureSession.unitPoint(point, in: rect)
        guard let box = VoiceStep.referent(sentence, text: text, pointer: pointer) else { return false }
        let said = await words()
        guard !said.isEmpty else { return false }
        // More said about the same thing on the same screen: it joins that voice step, not a new one.
        let print = ShotSimilarity.fingerprint(shot.image)
        if let last = lastVoiceStep, doc.guide.steps.last?.id == last.stepID,
           ShotSimilarity.isRepeat(previous: last.print, current: print, previousClick: point, click: point),
           last.box.insetBy(dx: -0.1, dy: -0.1).intersects(box) {
            await addWords(said, to: last.stepID, doc: doc)
            return true
        }
        let before = doc.guide.steps.count
        _ = await addRecordedStep(shot.image, scale: shot.scale, click: nil, at: point, app: appName(at: point), spoken: said, doc: doc, voice: true)
        guard doc.guide.steps.count > before, let step = doc.guide.steps.last else { return false }
        let pad = box.insetBy(dx: -0.008, dy: -0.01)
        doc.addMark(Mark(kind: .box, start: pad.origin, end: CGPoint(x: pad.maxX, y: pad.maxY)), to: step.id)
        doc.setFraming(VoiceStep.framing(around: box, pixelSize: step.pixelSize), for: step.id)
        lastClickWindow = (clicked?.id, point, appName(at: point))
        lastVoiceStep = (step.id, print, box)
        return true
    }

    /// Work started for a step that finishes on its own (the made-up caption, auto blur), so a test can wait for it.
    @ObservationIgnored private var stepWork: [Task<Void, Never>] = []
    /// Markup Only carries from one dragged step to the next until the guide is finished.
    @ObservationIgnored private var dragMarkupOnly = false

    /// Everything Record does with one click's screenshot: spoken commands, dropping a repeat, saving the step,
    /// spoken markup or a caption from the click, and blurring secrets. `click` is in the shot's unit space;
    /// `point` is the click in AppKit global points (for the repeat check).
    @discardableResult
    /// `dock` is set for a click on the Dock: the app that came to the front after it, if any. The step is then
    /// captioned by `DockCaption` ("Open Finder.").
    func addRecordedStep(_ image: CGImage, scale: CGFloat, click: CGPoint?, at point: CGPoint, app appName: String?,
                         spoken said: String, doc: GuideDocument, dock: Task<String?, Never>? = nil, edits given: SpokenEdits? = nil,
                         voice: Bool = false) async -> Bool {
        let id = doc.id
        // Labels undone or kept as words in the panel; Markup Only.
        let edits = given ?? auto?.edits
        let markupOnly = edits?.markupOnly ?? false
        var said = edits?.apply(to: said) ?? said
        // A note command left waiting by the last click takes these words; one said last waits for the next.
        if let waiting = danglingNote, !said.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            said = SpeechPhrases.join(waiting, said)
            danglingNote = nil
        }
        let held = SpokenCommand.splitDangling(said)
        if let command = held.dangling { danglingNote = command; said = held.rest }
        // "The whole page", "zoom in on this": how this step's picture is framed; never caption words.
        let framingWords = Framing.spoken(said)
        said = framingWords.rest
        // "Scratch that" and the like reach back to the previous step; they are never caption words.
        let parsed = SpokenCommand.parse(said)
        apply(parsed.commands, to: doc)
        let spoken = parsed.rest
        do {
            // A click that changed nothing near the last one (a misclick, a second try) is not a new step;
            // anything said with it becomes the last step's words.
            let print = ShotSimilarity.fingerprint(image)
            // What this click is on, read once (also used below): a click on a different named control than the
            // last step's (the next item in a sidebar, a menu choice) is a step of its own, however alike the
            // two screens look.
            let shotText: ShotText? = click == nil ? nil : await ShotTextReader.read(image)
            let hitLabel = click.flatMap { c in shotText.flatMap { ClickCaption.hit(at: c, in: $0)?.label } }
            let sameTarget = lastAutoShot.map { last in
                guard let hitLabel else { return true }
                return clickLabels[last.stepID].map { ScreenWords.distance($0.lowercased(), hitLabel.lowercased()) <= 2 } ?? true
            } ?? true
            if Features.foldClicks, !voice, sameTarget, let last = lastAutoShot, doc.guide.steps.last?.id == last.stepID,
               ShotSimilarity.isRepeat(previous: last.print, current: print, previousClick: last.click, click: point) {
                var words = takeNotes(spoken, for: last.stepID, doc: doc)
                if markupOnly {
                    if app.settings.spokenMarkup && SpokenMarkup.asksForMarkup(words) {
                        _ = await followSpokenMarkup(words, stepID: last.stepID, doc: doc, shotOnClick: true)
                    }
                    words = ""
                }
                if !words.isEmpty {
                    var caption = app.settings.spokenMarkup && SpokenMarkup.asksForMarkup(words)
                        ? await followSpokenMarkup(words, stepID: last.stepID, doc: doc, shotOnClick: true) : words
                    // "Create." for the control clicked: "Click Create."
                    if let lead = SpokenAttribution.leadingAction(caption, label: clickLabels[last.stepID]) { caption = lead }
                    if !caption.isEmpty {
                        doc.setSpoken(caption, for: last.stepID, undoable: false)
                        scheduleCleanup(stepID: last.stepID, spoken: caption, doc: doc)
                    }
                }
                flushNotesIfIdle(last.stepID, doc: doc)
                return false
            }
            let file = try await ImageWrites.write(image, in: doc.store, guideID: id)
            guard guideID == id, !doc.isDeleted else {
                doc.store.removeImage(named: file, guideID: id)
                return false
            }
            var step = Step(imageFile: file, pixelSize: CGSize(width: image.width, height: image.height), scale: scale)
            step.marks = click.map { [Mark(kind: .click, start: $0)] } ?? []
            step.app = appName
            let previousID = lastAutoShot?.stepID
            // What this click hit, read once: it frames the picture, decides which click the words go with, and
            // leads the caption.
            if let click, let shotText {
                // The whole view for the first step in an app, going back or forward, and the Dock; else the
                // picture is shaped around what was clicked.
                let previousApp = previousID.flatMap { id in doc.guide.steps.first { $0.id == id }?.app }
                let newApp = previousID == nil || previousApp != appName
                let navigation = dock != nil || BackChevron.direction(in: image, at: click) != nil
                step.framing = Framing.suggest(text: shotText, click: click, marks: step.marks, blurs: [],
                                               pixelSize: step.pixelSize, wholeView: newApp || navigation, spoken: framingWords.choice)
            }
            doc.appendStep(step)
            lastAutoShot = (step.id, print, point)
            refreshStrip(doc)
            var label: String?
            if let click, let shotText, let hit = ClickCaption.hit(at: click, in: shotText) {
                label = ScreenWords.correctedLabel(hit.label, spoken: spoken, screen: ScreenWords.words(on: shotText))
            }
            // The framing already shows what was clicked: no circle on it (Show Click Circle brings it back).
            if label != nil, doc.guide.steps.last?.id == step.id, doc.guide.steps.last?.framing != nil {
                doc.setClickHidden(true, for: step.id, undoable: false)
            }
            if let label { clickLabels[step.id] = label }
            // People talk while or just before they click ("I'm clicking the Issues tab here", then the click),
            // so those words arrive after it: words that name the last click's target go back to that step.
            var spoken = spoken
            // The words after a click often name it ("Plug-ins right here"): they put a misread name right.
            if !spoken.isEmpty, let previousID, let old = clickLabels[previousID] {
                let fixed = ScreenWords.correctedLabel(old, spoken: spoken, screen: [])
                if fixed != old {
                    clickLabels[previousID] = fixed
                    doc.replaceText("Click \(old)", with: "Click \(fixed)", in: previousID)
                }
            }
            if !markupOnly, !spoken.isEmpty, let previousID, let previousLabel = clickLabels[previousID],
               doc.guide.steps.contains(where: { $0.id == previousID }) {
                let split = SpokenAttribution.split(spoken, previousLabel: previousLabel, currentLabel: label)
                if !split.previous.isEmpty {
                    await addWords(split.previous, to: previousID, doc: doc)
                    spoken = split.current
                }
            }
            // "Tip …", "warning …", "add a bullet …", "title this …": notes, never the caption.
            spoken = takeNotes(spoken, for: step.id, doc: doc)
            // Markup Only: what was said marks the shot and nothing more; the caption comes from the click.
            if markupOnly {
                if app.settings.spokenMarkup && SpokenMarkup.asksForMarkup(spoken) {
                    _ = await followSpokenMarkup(spoken, stepID: step.id, doc: doc, shotOnClick: true)
                }
                spoken = ""
            }
            if !spoken.isEmpty {
                // The click already marks the spot; only markup asked for out loud is added, and only then is the shot read.
                var caption = app.settings.spokenMarkup && SpokenMarkup.asksForMarkup(spoken)
                    ? await followSpokenMarkup(spoken, stepID: step.id, doc: doc, shotOnClick: true) : spoken
                // Words that don't say what to do ("to see the model and the memory"): the click's own caption leads.
                if !caption.isEmpty, let click {
                    // Words that say what to do with the clicked control ("open the issues tab") are the caption;
                    // else words that don't say what to do follow the click's own caption.
                    if let lead = SpokenAttribution.leadingAction(caption, label: label) {
                        caption = lead
                    } else if !Self.leadsWithAction(caption) {
                        let made = Self.clickCaption(at: click, in: shotText ?? .empty, image: image, app: appName, said: caption)
                        caption = SpeechPhrases.join(made, caption)
                        _ = made  // A positional caption ("Click at the top.") is kept as is: no homework flag (Nov 29).
                    }
                }
                // Names said or misheard take the screen's spelling ("mobin" → "Mobbin").
                if let shotText { caption = ScreenWords.correctedText(caption, screen: ScreenWords.words(on: shotText)) }
                doc.setSpoken(caption, for: step.id, undoable: false)
                scheduleCleanup(stepID: step.id, spoken: caption, doc: doc)
            } else {
                // Nothing was said: the caption comes from what was clicked ("Click Save"). Words said later
                // for this step (after the last click) replace it, because spoken words always win.
                let stepID = step.id
                stepWork.append(Task {
                    let text = await ShotTextReader.read(image)
                    var made: String
                    if let dock, let click {
                        made = DockCaption.caption(activated: await dock.value, text: text, click: click)
                    } else if let click {
                        made = Self.clickCaption(at: click, in: text, image: image, app: appName)
                    } else {
                        made = ""
                    }
                    guard !made.isEmpty else { self.flushNotesIfIdle(stepID, doc: doc); return }
                    _ = made
                    // Ends like a tidied spoken caption, so a guide reads evenly.
                    if let last = made.last, !".!?".contains(last) { made += "." }
                    guard !doc.isDeleted, let now = doc.guide.steps.first(where: { $0.id == stepID }),
                          now.spoken.isEmpty, now.short == nil, now.edited == nil else { return }
                    doc.applyCleanup(stepID, short: made, full: made)
                    self.flushNotesIfIdle(stepID, doc: doc)
                })
            }
            foldSilentClicks(before: step.id, spoke: !said.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, doc: doc)
            app.statusItem?.stamp()
            if app.settings.autoBlur {
                let stepID = step.id
                stepWork.append(Task {
                    let found = await AutoBlur.find(in: image)
                    guard !doc.isDeleted else { return }
                    for r in found { doc.addBlur(r, to: stepID) }
                })
            }
            app.autoSaver.guideChanged(doc)
            return true
        } catch {
            return false
        }
    }

    /// No title said, but "This is how you open an issue." once: that is the title, not a step's line.
    private func takeHowToTitle(_ doc: GuideDocument) {
        guard doc.guide.title.isEmpty, let said = SpokenAttribution.howToTitle(in: doc.guide.steps.map(\.spoken)) else { return }
        doc.change(nil) { $0.title = said.title }
        let step = doc.guide.steps[said.step]
        let rest = step.spoken.replacingOccurrences(of: said.sentence, with: "").trimmingCharacters(in: .whitespaces)
        doc.setSpoken(rest, for: step.id, undoable: false)
        if !rest.isEmpty { scheduleCleanup(stepID: step.id, spoken: rest, doc: doc) }
    }

    /// What each Record click hit (its label as read on the screenshot), for deciding which click words go with.
    @ObservationIgnored private var clickLabels: [UUID: String] = [:]

    /// Words that belong to an earlier step (they name what its click hit): added to its words, which are
    /// tidied again. Notes and markup in them apply to that step.
    private func addWords(_ words: String, to stepID: UUID, doc: GuideDocument) async {
        guard let step = doc.guide.steps.first(where: { $0.id == stepID }) else { return }
        var words = takeNotes(words, for: stepID, doc: doc)
        if app.settings.spokenMarkup && SpokenMarkup.asksForMarkup(words) {
            words = await followSpokenMarkup(words, stepID: stepID, doc: doc, shotOnClick: true)
        }
        guard !words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { flushNotesIfIdle(stepID, doc: doc); return }
        var spoken = SpeechPhrases.join(step.spoken, words)
        if let click = step.marks.first(where: { $0.kind == .click })?.start {
            if let lead = SpokenAttribution.leadingAction(spoken, label: clickLabels[stepID]) {
                spoken = lead
            } else if !Self.leadsWithAction(spoken), let image = doc.image(for: step) {
                let made = Self.clickCaption(at: click, in: await ShotTextReader.read(image), image: image, app: step.app, said: spoken)
                spoken = SpeechPhrases.join(made, spoken)
            }
        }
        doc.setSpoken(spoken, for: stepID, undoable: false)
        scheduleCleanup(stepID: stepID, spoken: spoken, doc: doc)
    }

    /// The caption for a click with nothing said: the words clicked ("Click Save"), "Go back" or "Go forward" for
    /// a toolbar arrow (an icon with no text), else the app ("Click in Safari").
    /// The control's name is put right from what was said and the rest of the screen ("Pludins" → "Plugins"),
    /// and a click with nothing readable says where it was ("Click at the bottom right"), never "Click in Claude".
    nonisolated static func clickCaption(at click: CGPoint, in text: ShotText, image: CGImage, app appName: String?, said: String = "") -> String {
        guard let hit = ClickCaption.hit(at: click, in: text) else {
            if let arrow = BackChevron.direction(in: image, at: click) { return BackChevron.caption(arrow) }
            // Nothing readable at the click: what was said names it ("look at Figma here" → "Click Figma").
            if let name = ScreenWords.namedThing(in: said, screen: ScreenWords.words(on: text)) { return "Click \(name)" }
            return ClickCaption.positional(click)
        }
        return "Click " + ScreenWords.correctedLabel(hit.label, spoken: said, screen: ScreenWords.words(on: text))
    }

    /// "Click at the bottom right": only where, not what. Such a step is marked for review.
    nonisolated static func isOnlyWhere(_ caption: String) -> Bool {
        caption.hasPrefix("Click at the ") || caption.hasPrefix("Click in the middle")
    }

    nonisolated static var unreadClick: StepReview {
        StepReview(status: .missing, note: String(localized: "Quick Shot Guide couldn’t read what was clicked here. Check this step’s words."), source: "check")
    }

    /// Whether words start with an instruction of their own: a verb and something to act on ("Use." doesn't).
    nonisolated static func leadsWithAction(_ words: String) -> Bool {
        let first = StepText.sentences(words).first ?? words
        return SpokenStructure.startsWithAction(first) && first.split(separator: " ").count >= 2
    }

    /// Words said after the last click: when they say something for a step (not only a title, tags or "undo
    /// that"), they belong to the screen as it is now, which no click has captured. Done takes one closing
    /// screenshot for them; nil keeps them on the last step.
    nonisolated static func wantsClosingShot(_ trailing: String) -> Bool {
        let parsed = SpokenCommand.parse(trailing)
        let notes = SpokenCommand.notes(parsed.rest)
        return !notes.rest.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !notes.blocks.isEmpty
    }

    /// Words after the last click (and a closing screenshot, when there is one) finish the walk: on the closing
    /// shot as a step of their own, else on the last step. A title or tags apply even with no steps.
    private func finishTrailing(_ trailing: String, closing: (image: CGImage, scale: CGFloat, app: String?)?, doc: GuideDocument) async {
        var trailing = trailing
        if let waiting = danglingNote, !trailing.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            trailing = SpeechPhrases.join(waiting, trailing)
        }
        danglingNote = nil
        if let closing, Self.wantsClosingShot(trailing) {
            let point = lastClickWindow?.point ?? .zero
            // A closing shot that shows the same screen as the last step is a repeat: the words join that step.
            if await addRecordedStep(closing.image, scale: closing.scale, click: nil, at: point, app: closing.app,
                                     spoken: trailing, doc: doc, edits: SpokenEdits()) {
                await settle()
                return
            }
            if doc.guide.steps.last?.id == lastAutoShot?.stepID { return }
        }
        let parsed = SpokenCommand.parse(trailing)
        apply(parsed.commands, to: doc)
        guard let last = doc.guide.steps.last else {
            let n = SpokenCommand.notes(parsed.rest)
            if let title = n.title, !title.isEmpty { doc.setTitle(title) }
            if !n.tags.isEmpty { doc.addTags(n.tags) }
            return
        }
        var words = takeNotes(parsed.rest, for: last.id, doc: doc)
        // Markup said after the last click ("highlight this in yellow") marks the last step; never words.
        if app.settings.spokenMarkup && SpokenMarkup.asksForMarkup(words) {
            words = await followSpokenMarkup(words, stepID: last.id, doc: doc, shotOnClick: true)
        }
        if !words.isEmpty {
            let spoken = SpeechPhrases.join(last.spoken, words)
            doc.setSpoken(spoken, for: last.id, undoable: false)
            scheduleCleanup(stepID: last.id, spoken: spoken, doc: doc)
        }
        flushNotesIfIdle(last.id, doc: doc)
    }

    /// The closing screenshot: the window of the last click as it looks now.
    private func closingShot() async -> (image: CGImage, scale: CGFloat, app: String?)? {
        guard let last = lastClickWindow else { return nil }
        let windows = AutoCaptureSession.onScreenWindows()
        let screens = NSScreen.screens
        let primaryHeight = screens.first?.frame.maxY ?? 0
        let ownPID = ProcessInfo.processInfo.processIdentifier
        var target: (id: CGWindowID?, frame: CGRect)?
        if let id = last.id, let w = windows.first(where: { $0.id == id }) {
            target = (id, CGRect(x: w.bounds.minX, y: primaryHeight - w.bounds.maxY, width: w.bounds.width, height: w.bounds.height).integral)
        } else if let w = AutoCaptureSession.clickedWindow(at: last.point, windows: windows, primaryHeight: primaryHeight, ownPID: ownPID) {
            target = (w.id, w.frame)
        }
        guard let target, let screen = screens.first(where: { $0.frame.intersects(target.frame) }) else { return nil }
        guard let shot = try? await ScreenCapturer.capture(rect: target.frame, on: screen, showsCursor: false,
                                                           content: await autoContent?.value(), window: target.id) else { return nil }
        return (shot.image, shot.scale, last.app)
    }

    /// Waits for every step's own work and caption tidying to finish (tests).
    func settle() async {
        while !stepWork.isEmpty {
            let work = stepWork
            stepWork = []
            for t in work { await t.value }
        }
        await cleanupChain?.value
    }

    /// Self-test: Record without the screen or the mouse. Each frame is a screenshot, the click in its unit space
    /// and what was said before that click; `trailing` is what was said after the last click.
    func recordForTest(_ frames: [(image: CGImage, click: CGPoint, spoken: String, edits: SpokenEdits?)], trailing: String,
                       closing: CGImage? = nil, app appName: String?) async -> GuideDocument {
        let doc = documentForRecording()
        phase = .recording
        for f in frames {
            // The click as global points: the unit click on a 1000-point-wide window, enough for the repeat check.
            let point = CGPoint(x: f.click.x * 1000, y: (1 - f.click.y) * 1000 * CGFloat(f.image.height) / CGFloat(max(f.image.width, 1)))
            await addRecordedStep(f.image, scale: 1, click: f.click, at: point, app: appName, spoken: f.spoken, doc: doc, edits: f.edits)
            lastClickWindow = (nil, point, appName)
            await settle()
        }
        await finishTrailing(trailing, closing: closing.map { ($0, 1, appName) }, doc: doc)
        await settle()
        takeHowToTitle(doc)
        await settle()
        lastClickWindow = nil
        clickLabels = [:]
        lastVoiceStep = nil
        silentStep = nil
        heardSpeech = false
        lastSpokenMarkup = nil
        lastAutoShot = nil
        guideID = nil
        phase = .idle
        return doc
    }

    private func endAutoCapture(trailing said: String) async {
        // Words after the last click, with the panel's undo and keep-as-words choices; with Markup Only on they
        // only mark, note or undo, and never become caption words.
        let markupOnly = auto?.edits.markupOnly ?? false
        var trailing = auto?.edits.apply(to: said) ?? said
        if markupOnly { trailing = SpokenPipeline.process(trailing, markupOnly: true).understood.isEmpty ? "" : trailing }
        // Words for the screen as it is now: one closing screenshot, before the panel goes and the content is let go.
        // (Markup Only words only mark; they stay with the last step.)
        let closing = !markupOnly && Self.wantsClosingShot(trailing) && guideID != nil ? await closingShot() : nil
        drawPen?.stop()
        drawPen = nil
        if let id = guideID { logRecord("end", ["trailing": said]); writeRecordLog(guideID: id) }
        auto = nil
        autoContent = nil
        autoPanel?.orderOut(nil)
        autoPanel = nil
        stripPanel?.orderOut(nil)
        stripPanel = nil
        if let stripFollow { NotificationCenter.default.removeObserver(stripFollow) }
        stripFollow = nil
        guard let id = guideID, let doc = app.library.document(for: id) else {
            phase = .idle
            app.statusItem?.update()
            return
        }
        // Words said after the last click: a step of their own on the closing screenshot, else they finish the
        // last step; "scratch that" takes it back instead.
        await finishTrailing(trailing, closing: closing, doc: doc)
        lastSpokenMarkup = nil
        lastClickWindow = nil
        clickLabels = [:]
        lastVoiceStep = nil
        silentStep = nil
        heardSpeech = false
        if keepRecordingAfterAuto {
            keepRecordingAfterAuto = false
            phase = .recording
            app.statusItem?.update()
            return
        }
        if doc.guide.steps.isEmpty && doc.guide.title.isEmpty && targetGuideID == nil {
            app.library.delete(id)
            guideID = nil
            phase = .idle
            app.statusItem?.update()
            return
        }
        await finishRecording()
    }

    // MARK: Driving the loop without a person (the stress test)

    /// What dragging over `rect` does, without the crosshair.
    func testCapture(rect: CGRect, screen: NSScreen) {
        guard phase != .captioning else { return }
        overlay.hide()
        stopWaitingForClick()
        if phase != .selecting { noteSourceApp(); targetGuideID = guideID }
        phase = .selecting
        captured(rect: rect, screen: screen, content: ScreenCapturer.prefetchContent())
    }

    /// What Return in the caption row does, after saying `words`.
    func testNext(saying words: String? = nil) {
        if let words { barModel?.testSay(words) }
        barModel?.onNext()
    }

    /// Where the step card's shot is on screen, if a card is up.
    var testCardImageFrame: CGRect? { card?.plan.imageOnScreen }

    // MARK: Selection and capture

    private var targetGuideID: UUID?

    /// The app in front when a guide starts; new guides remember it so the library can file them by app.
    @ObservationIgnored private var sourceAppName: String?

    private func noteSourceApp() {
        guard let front = NSWorkspace.shared.frontmostApplication,
              front.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        sourceAppName = front.localizedName
    }

    /// The app whose window is under `point` (AppKit global coordinates), or failing that the app in front.
    /// Each step remembers it, so a guide that moves between apps can say where each step happens.
    private func appName(at point: CGPoint) -> String? {
        let own = ProcessInfo.processInfo.processIdentifier
        let primaryHeight = NSScreen.screens.first?.frame.maxY ?? 0
        for w in AutoCaptureSession.onScreenWindows() where w.layer == 0 && w.pid != own && w.alpha > 0.01 {
            let r = CGRect(x: w.bounds.minX, y: primaryHeight - w.bounds.maxY, width: w.bounds.width, height: w.bounds.height)
            if r.contains(point), let name = NSRunningApplication(processIdentifier: w.pid)?.localizedName { return name }
        }
        if let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != own { return front.localizedName }
        return sourceAppName
    }

    private func beginSelection(target: UUID?) {
        guard ensureScreenPermission() else { return }
        stopWaitingForClick()
        noteSourceApp()
        targetGuideID = target
        let previous = phase
        phase = .selecting
        app.statusItem?.update()
        let content = ScreenCapturer.prefetchContent()
        overlay.show(onSelect: { [weak self] rect, screen in
            self?.captured(rect: rect, screen: screen, content: content)
        }, onCancel: { [weak self] in
            guard let self else { return }
            self.phase = previous == .selecting ? .idle : previous
            if self.phase == .captioning { self.phase = self.guideID == nil ? .idle : .recording }
            self.app.statusItem?.update()
            // Esc (or a plain click) in the middle of a guide means "let me use the app first".
            if self.phase == .recording { self.rearmAfterNextClick() }
        }, onDone: previous == .recording ? { [weak self] in
            guard let self else { return }
            self.phase = .recording
            Task { await self.finishRecording() }
        } : nil)
    }

    // MARK: The loop

    /// The walk keeps moving: once a step is saved the crosshair comes straight back for the next one.
    private func rearm() {
        guard app.settings.loopSteps, phase == .recording, auto == nil, let id = guideID else { return }
        beginSelection(target: id)
    }

    @ObservationIgnored private var rearmMonitor: Any?
    @ObservationIgnored private var rearmTimer: DispatchWorkItem?
    /// How long the pointer must be quiet after the last click before the crosshair comes back.
    static let rearmQuiet: TimeInterval = 1.0

    /// After Esc on the crosshair: let the person click around in the app being documented, and bring
    /// the crosshair back once the clicking has stopped for a moment.
    private func rearmAfterNextClick() {
        stopWaitingForClick()
        guard app.settings.loopSteps, auto == nil else { return }
        rearmMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.rearmTimer?.cancel()
                let work = DispatchWorkItem { [weak self] in
                    guard let self, self.phase == .recording, self.auto == nil, let id = self.guideID else { return }
                    self.beginSelection(target: id)
                }
                self.rearmTimer = work
                DispatchQueue.main.asyncAfter(deadline: .now() + Self.rearmQuiet, execute: work)
            }
        }
    }

    private func stopWaitingForClick() {
        if let rearmMonitor { NSEvent.removeMonitor(rearmMonitor) }
        rearmMonitor = nil
        rearmTimer?.cancel()
        rearmTimer = nil
    }

    private func ensureScreenPermission() -> Bool {
        Permissions.screenRecordingForFirstUse()
    }

    private func captured(rect: CGRect, screen: NSScreen, content: ContentPrefetch) {
        // Something answers the moment the mouse is let go: the dim stays and the selection is held
        // while the screenshot is taken. (Quick Shot Guide's own windows are never in the screenshot.)
        let stage = CaptureStage(screen: screen, selection: rect)
        self.stage?.dismiss(animated: false)
        self.stage = stage
        stage.show()
        Task {
            do {
                let started = Date()
                let shot = try await ScreenCapturer.capture(rect: rect, on: screen, showsCursor: app.settings.showPointer,
                                                            content: await content.value())
                // The card's layout, and a copy of the screenshot made for this screen (see `DisplayImage`).
                let plan = StepCardPlan.make(shot: rect.size, visible: screen.visibleFrame, captionSize: StepCardPanel.captionSize,
                                             showsTools: app.settings.showWorkbench)
                let pixels = CGSize(width: plan.imageSize.width * screen.backingScaleFactor,
                                    height: plan.imageSize.height * screen.backingScaleFactor)
                let space = screen.colorSpace?.cgColorSpace
                let image = shot.image
                let display = await Task.detached(priority: .userInitiated) {
                    DisplayImage.prepare(image, pixels: pixels, space: space)
                }.value
                // Done or Discard arrived while the screenshot was being taken: there's no walk to add it to.
                guard phase == .selecting, self.stage === stage else {
                    stage.dismiss(animated: true)
                    return
                }
                let doc = documentForRecording()
                let file = doc.store.newImageName()
                var step = Step(imageFile: file, pixelSize: CGSize(width: shot.image.width, height: shot.image.height), scale: shot.scale)
                step.app = appName(at: CGPoint(x: rect.midX, y: rect.midY))
                // The card shows the screenshot straight from memory; its PNG is written behind the card.
                doc.hold(shot.image, as: file)
                doc.appendStep(step)
                currentStepID = step.id
                writeBehind(shot.image, as: file, step: step.id, doc: doc)
                app.lastCaptureMilliseconds = Int(Date().timeIntervalSince(started) * 1000)
                let bench = WorkbenchModel(doc: doc, stepID: step.id, original: shot.image, display: display,
                                           displayPixels: pixels, displaySpace: space)
                showStep(step, bench: bench, plan: plan, selection: rect, doc: doc)
            } catch {
                stage.dismiss(animated: true)
                if self.stage === stage { self.stage = nil }
                phase = guideID == nil ? .idle : .recording
                app.statusItem?.update()
                report(error)
            }
        }
    }

    // MARK: Writing screenshots behind the card

    /// Screenshots still being written to disk, by step.
    @ObservationIgnored private var imageWrites: [UUID: Task<Error?, Never>] = [:]

    /// Turns the screenshot into a PNG and writes it away from the main thread. On a Retina display that
    /// takes long enough to feel, and the card has no need to wait for it.
    private func writeBehind(_ image: CGImage, as file: String, step stepID: UUID, doc: GuideDocument) {
        let write = ImageWrites.start(image, as: file, in: doc.store, guideID: doc.id)
        imageWrites[stepID] = write
        Task { [weak self, weak doc] in
            let error = await write.value
            guard let self else { return }
            self.imageWrites[stepID] = nil
            guard let doc, !doc.isDeleted else { return }
            if let error {
                self.screenshotNotSaved(stepID, in: doc, error: error)
            } else {
                doc.release(file)
            }
        }
    }

    /// The PNG couldn't be written (the disk is full, say). A step can't be kept without its picture.
    private func screenshotNotSaved(_ stepID: UUID, in doc: GuideDocument, error: Error) {
        if currentStepID == stepID {
            let model = barModel
            closePanel()
            lastShot = nil
            currentStepID = nil
            phase = guideID == nil ? .idle : .recording
            app.statusItem?.update()
            Task { await model?.cancel() }
        }
        doc.removeStep(stepID, undoable: false)
        report(error)
    }

    private func documentForRecording() -> GuideDocument {
        if let id = guideID ?? targetGuideID, let doc = app.library.document(for: id) {
            guideID = id
            return doc
        }
        let doc = app.library.create(styleID: app.settings.defaultStyleID, captionMode: app.settings.captionMode)
        if let name = sourceAppName { doc.change(nil) { $0.appName = name } }
        guideID = doc.id
        return doc
    }

    // MARK: The step card

    @ObservationIgnored private var card: StepCardPanel?
    /// The shot just taken and where, for its flight to the menu bar when the step is saved.
    @ObservationIgnored private var lastShot: (image: CGImage, rect: CGRect)?

    /// After a capture: one card in the middle of the screen with the shot, its tools and the caption row.
    /// With the tools switched off in Settings, the shot and the caption row.
    private func showStep(_ step: Step, bench: WorkbenchModel, plan: StepCardPlan, selection: CGRect, doc: GuideDocument) {
        let model = CaptionBarModel(stepNumber: doc.guide.steps.count, dictation: app.dictation,
                                    locale: app.settings.dictationLocale, floating: true)
        model.edits.markupOnly = dragMarkupOnly
        model.onNext = { [weak self, weak model] in
            guard let self, let model else { return }
            Task { await self.commitCurrentStep(model: model, thenRearm: true) }
        }
        model.onFinish = { [weak self, weak model] in
            guard let self, let model else { return }
            Task { await self.commitCurrentStep(model: model); await self.finishRecording() }
        }
        model.onCancel = { [weak self, weak model] in
            guard let self, let model else { return }
            Task { await self.cancelCurrentStep(model: model) }
        }
        barModel = model
        let card = StepCardPanel(workbench: bench, caption: model, plan: plan)
        bench.returnFocus = { [weak card] in card?.makeKey() }
        lastShot = (bench.display, plan.imageOnScreen)
        self.card = card
        // The card is in place and has the keyboard at once, so talking or typing can start while the
        // screenshot is still travelling to it; it shows when the screenshot lands.
        card.present()
        if let stage {
            stage.lift(bench.display, from: selection, to: plan.imageOnScreen) { [weak card] in card?.reveal() }
        } else {
            card.reveal()
        }
        phase = .captioning
        app.statusItem?.update()
        if app.settings.startListening { model.startListening() }
        read(bench.original, for: step, into: bench, doc: doc)
    }

    /// Takes the card away. The dim behind it fades, unless the crosshair is coming straight back with its own.
    private func closePanel(fading: Bool = true) {
        card?.orderOut(nil)
        card = nil
        barModel = nil
        stage?.dismiss(animated: fading)
        stage = nil
    }

    /// Reads the shot on this Mac, once: things to snap marks to, and private details to blur.
    private func read(_ image: CGImage, for step: Step, into model: WorkbenchModel, doc: GuideDocument) {
        let snap = app.settings.snapMarks && app.settings.showWorkbench
        let blur = app.settings.autoBlur
        guard snap || blur else { return }
        model.scanning = blur
        let stepID = step.id
        Task { [weak model] in
            let reading = await ShotReader.read(image, snap: snap, blur: blur)
            model?.snapTargets = reading.snapTargets
            model?.scanning = false
            // A quick Return can save the step and close its card before the reading is done.
            // The private details are blurred all the same.
            guard !reading.sensitive.isEmpty, !doc.isDeleted, doc.guide.steps.contains(where: { $0.id == stepID }) else { return }
            var kept: [CGRect] = []
            for r in reading.sensitive {
                let before = doc.guide.steps.first { $0.id == stepID }?.blurs.count ?? 0
                doc.addBlur(r, to: stepID)
                if let step = doc.guide.steps.first(where: { $0.id == stepID }), step.blurs.count > before, let added = step.blurs.last {
                    kept.append(added)
                }
            }
            model?.autoBlurs = kept
            model?.autoBlursOn = true
            model?.autoBlurred = kept.count
        }
    }

    /// The last words of the step just saved, still being collected from the recogniser.
    @ObservationIgnored private var lastWords: Task<Void, Never>?

    /// Return: keep this step and go back to the app being documented.
    private func commitCurrentStep(model: CaptionBarModel, thenRearm: Bool = false) async {
        guard phase == .captioning, let id = guideID, let stepID = currentStepID, let doc = app.library.document(for: id) else { return }
        // The saved shot shrinks into the menu bar glyph.
        if let shot = lastShot { ShotFlight.fly(shot.image, from: shot.rect, to: app.statusItem?.buttonFrame) }
        lastShot = nil
        let rearming = thenRearm && app.settings.loopSteps && auto == nil
        closePanel(fading: !rearming)
        currentStepID = nil
        phase = .recording
        app.statusItem?.stamp()
        // The crosshair comes straight back. The recogniser hands over the caption's last words behind it,
        // so the next screenshot never waits on the previous sentence.
        if thenRearm { rearm() }
        let words = Task {
            let markupOnly = model.edits.markupOnly
            self.dragMarkupOnly = markupOnly
            let said = model.edits.apply(to: await model.finishText())
            guard !doc.isDeleted else { return }
            // "Undo that" or "scratch that" right after a mark or note takes it back; never caption words.
            let parsed = SpokenCommand.parse(said)
            let words = self.takeNotes(parsed.rest, for: stepID, doc: doc)
            let spoken = await followSpokenMarkup(words, stepID: stepID, doc: doc, shotOnClick: false)
            guard !doc.isDeleted else { return }
            if !markupOnly {
                doc.setSpoken(spoken, for: stepID, undoable: false)
                scheduleCleanup(stepID: stepID, spoken: spoken, doc: doc)
            }
            self.flushNotesIfIdle(stepID, doc: doc)
        }
        lastWords = words
        await words.value
    }

    /// Esc: drop this step's screenshot.
    private func cancelCurrentStep(model: CaptionBarModel) async {
        guard phase == .captioning else { return }
        closePanel()
        lastShot = nil
        let stepID = currentStepID
        currentStepID = nil
        if let id = guideID, let stepID, let doc = app.library.document(for: id) {
            let file = doc.guide.steps.first { $0.id == stepID }?.imageFile
            let write = imageWrites[stepID]
            let store = doc.store
            doc.removeStep(stepID, undoable: false)
            if doc.guide.steps.isEmpty && doc.guide.title.isEmpty && targetGuideID == nil {
                guideID = nil
                doc.isDeleted = true
                Task {
                    // A screenshot still being written would bring the folder back; let it land first.
                    _ = await write?.value
                    app.library.delete(id)
                }
            } else if let file {
                // Only this step's screenshot goes. Other files may still be wanted by Undo in an open guide window.
                Task {
                    _ = await write?.value
                    store.removeImage(named: file, guideID: id)
                    doc.release(file)
                }
            }
        }
        phase = guideID == nil ? .idle : .recording
        app.statusItem?.update()
        await model.cancel()
    }

    /// Spoken markup: "circle Save in red, blur the email" is drawn on the step and taken out of its caption,
    /// and the thing a step names ("Tap Refund") gets the person's usual mark. The screenshot is read on
    /// this Mac. Returns the caption without the markup instructions.
    private func followSpokenMarkup(_ said: String, stepID: UUID, doc: GuideDocument, shotOnClick: Bool) async -> String {
        let preferences = app.settings.markPreferences
        let asked = preferences.spoken && SpokenMarkup.asksForMarkup(said)
        guard !said.isEmpty, asked || (preferences.auto != .off && !shotOnClick),
              let step = doc.guide.steps.first(where: { $0.id == stepID }), let image = doc.image(for: step) else { return said }
        // Marks already drawn by hand say where to look; nothing is added by itself on top of them.
        guard asked || step.marks.isEmpty else { return said }
        let text = await ShotTextReader.read(image)
        guard !doc.isDeleted, let now = doc.guide.steps.first(where: { $0.id == stepID }) else { return said }
        // Where the person pointed: the click, or the middle of the area they dragged over. When the words they
        // named are on the screenshot more than once, the one nearest that point is marked.
        let focus = now.marks.first(where: { $0.kind == .click })?.start ?? CGPoint(x: 0.5, y: 0.5)
        let plan = SpokenMarkup.plan(spoken: said, text: text, preferences: preferences, nextNumber: now.nextMarkNumber,
                                     hasClick: shotOnClick || !now.marks.isEmpty, focus: focus, actVerb: "Click")
        for mark in plan.marks { doc.addMark(mark, to: stepID) }
        for blur in plan.blurs { doc.addBlur(blur, to: stepID) }
        if !plan.isEmpty { lastSpokenMarkup = (stepID, plan.marks.map(\.id), plan.blurs) }
        return plan.caption
    }

    /// "Undo that", "scratch that", "delete that step": take back the last spoken markup when it was the last
    /// thing done, else the previous step.
    private func apply(_ commands: [SpokenCommand], to doc: GuideDocument) {
        for command in commands {
            guard let last = doc.guide.steps.last else { return }
            if command == .undoLast, let undo = lastSpokenMarkup, undo.stepID == last.id {
                for id in undo.marks { doc.removeMark(id, from: last.id) }
                for blur in undo.blurs {
                    if let i = doc.guide.steps.last?.blurs.firstIndex(where: { abs($0.minX - blur.minX) < 0.002 && abs($0.minY - blur.minY) < 0.002 }) {
                        doc.removeBlur(at: i, from: last.id)
                    }
                }
                lastSpokenMarkup = nil
            } else {
                deleteFromStrip(last.id)
            }
        }
    }

    // MARK: The Record strip

    /// The last steps, newest last, for the strip in the Record panel.
    private func refreshStrip(_ doc: GuideDocument) {
        guard let auto else { return }
        auto.steps = doc.guide.steps.count
        auto.recent = doc.guide.steps.suffix(5).compactMap { step in
            doc.image(for: step).map { AutoCaptureSession.Thumb(id: step.id, image: $0) }
        }
        fitStrip()
    }

    private func fitStrip() {
        guard let auto, let autoPanel else { return }
        let showing = !auto.recent.isEmpty || auto.lastDeleted != nil
        // After SwiftUI has laid out the new thumbnails.
        DispatchQueue.main.async { [weak self] in self?.stripPanel?.fit(below: autoPanel.frame, showing: showing) }
    }

    /// × on a thumbnail, or a spoken "scratch that": the step goes, and Undo in the panel brings it back.
    func deleteFromStrip(_ stepID: UUID) {
        guard let id = guideID, let doc = app.library.document(for: id), let i = doc.index(of: stepID) else { return }
        auto?.lastDeleted = (doc.guide.steps[i], i)
        if lastSpokenMarkup?.stepID == stepID { lastSpokenMarkup = nil }
        doc.removeStep(stepID)
        refreshStrip(doc)
        app.statusItem?.update()
    }

    func undoStripDelete() {
        guard let (step, index) = auto?.lastDeleted, let id = guideID, let doc = app.library.document(for: id) else { return }
        auto?.lastDeleted = nil
        doc.insertStep(step, at: index)
        refreshStrip(doc)
        app.statusItem?.update()
    }

    /// Bullets, tips and warnings said for each step. Kept for the session: whenever the step's text is tidied
    /// again (more words said after the last click), they go back under it.
    @ObservationIgnored private var pendingNotes: [UUID: [TextBlock]] = [:]

    /// Note commands in what was said: bullets, tips and warnings go under the step's text (in its full text,
    /// never the caption), "title this …" names the guide. Returns the words left for markup and the caption.
    private func takeNotes(_ said: String, for stepID: UUID, doc: GuideDocument) -> String {
        let n = SpokenCommand.notes(said)
        guard !n.isEmpty else { return said }
        if let title = n.title, !title.isEmpty { doc.setTitle(title) }
        if !n.tags.isEmpty { doc.addTags(n.tags) }
        if !n.blocks.isEmpty { pendingNotes[stepID, default: []] += n.blocks }
        return n.rest
    }

    /// Notes for a step whose text is not being tidied (nothing else was said) go under its text now.
    private func flushNotesIfIdle(_ stepID: UUID, doc: GuideDocument) {
        guard !doc.cleanupPending.contains(stepID), let notes = pendingNotes[stepID], !notes.isEmpty,
              let step = doc.guide.steps.first(where: { $0.id == stepID }) else { return }
        let base = step.full ?? step.short ?? step.spoken
        doc.applyCleanup(stepID, short: step.short ?? StepText.action(base), full: StepText.adding(notes, to: base))
    }

    private func scheduleCleanup(stepID: UUID, spoken: String, doc: GuideDocument) {
        guard !spoken.isEmpty else { return }
        doc.cleanupPending.insert(stepID)
        let previous = cleanupChain
        let useModel = app.settings.cleanupEnabled
        pendingCleanups += 1
        cleanupChain = Task {
            await previous?.value
            await quietMoment()
            let result = await CaptionCleaner.clean(spoken, useModel: useModel)
            // The model sometimes leaves off the full stop the rules add; every caption ends the same way.
            var short = result.short
            if let last = short.last, !".!?".contains(last) { short += "." }
            // A one-line full text ends the same way.
            let full = result.full == result.short ? short : result.full
            let notes = self.pendingNotes[stepID] ?? []
            if !doc.isDeleted { doc.applyCleanup(stepID, short: short, full: StepText.adding(notes, to: full)) }
            pendingCleanups -= 1
        }
    }

    /// Tidying a caption wakes the on-device model, which is heavy work for the Mac. It waits while the
    /// crosshair is up or a screenshot is being taken, because that is when a stutter would be felt, and
    /// runs while the next caption is being said or once the walk is over.
    private func quietMoment() async {
        var waited = 0
        while phase == .selecting, waited < 600 {
            try? await Task.sleep(for: .milliseconds(100))
            waited += 1
        }
    }

    /// How long Done waits for the captions and the title before opening the guide anyway. Short: a window
    /// that opens at once and tidies itself a second later feels quicker than one that makes you wait.
    static let finishWait: Duration = .milliseconds(400)

    /// ⌘Return or Done: suggest a title and open Pick a Look. Captions still being tidied and the title
    /// fill themselves in if they take longer than a moment.
    private func finishRecording() async {
        dragMarkupOnly = false   // Markup Only ends with the recording
        guard let id = guideID, let doc = app.library.document(for: id) else {
            phase = .idle
            app.statusItem?.update()
            return
        }
        stopWaitingForClick()
        guideID = nil
        targetGuideID = nil
        phase = .idle
        app.statusItem?.update()
        takeHowToTitle(doc)
        let needsTitle = doc.guide.title.isEmpty
        let useModel = app.settings.cleanupEnabled
        let words = lastWords
        let finishing = Task {
            await words?.value
            await cleanupChain?.value
            guard needsTitle, !doc.isDeleted else { return }
            let captions = doc.guide.steps.map { $0.caption(.short) }
            // A guide recorded in one app is filed under that app, not the one that was in front when Record began.
            let used = Set(doc.guide.steps.compactMap(\.app))
            if used.count == 1, let only = used.first, doc.guide.appName != only, !doc.isDeleted { doc.change(nil) { $0.appName = only } }
            // The app of each step (known while recording); a drag guide has only the app it started in.
            let stepApps = doc.guide.steps.compactMap(\.app)
            let apps = stepApps.isEmpty ? [doc.guide.appName].compactMap { $0 } : stepApps
            let title = await CaptionCleaner.title(for: captions, apps: apps, spoken: doc.guide.steps.map(\.spoken), useModel: useModel)
            if doc.guide.title.isEmpty, !doc.isDeleted { doc.change(nil) { $0.title = title } }
        }
        // A real limit: the window opens after this long whatever the model is doing.
        _ = await Waiting.finished(within: Self.finishWait) { await finishing.value }
        guard !doc.isDeleted else { return }
        app.autoSaver.guideChanged(doc)
        // No title was said: the suggestion is asked about once, at Pick a Look (its name field is selected).
        if needsTitle { app.windows.titleToConfirm.insert(id) }
        // A guide already open in its editor goes back there; a new walk ends at Pick a Look.
        if app.windows.openGuideIDs.contains(id) {
            app.windows.openGuide(id, selectTitle: needsTitle)
        } else {
            app.windows.showLook(id)
        }
    }

    private func report(_ error: Error) {
        if case ScreenCapturer.Failure.noPermission = error {
            _ = Permissions.screenRecordingForFirstUse()
            return
        }
        let alert = NSAlert(error: error)
        alert.messageText = String(localized: "Quick Shot Guide couldn’t take the screenshot")
        NSApp.activate()
        alert.runModal()
    }

    // While retaking from an open guide window, get Quick Shot Guide's windows out of the way.
    @ObservationIgnored private var hiddenWindows: [NSWindow] = []

    private func hideAppWindowsForCapture() {
        // They're excluded from the capture anyway; moving them aside lets the user see what's behind.
        hiddenWindows = NSApp.windows.filter { $0.isVisible && !($0 is NSPanel) }
        for w in hiddenWindows { w.orderOut(nil) }
    }

    private func restoreAppWindows() {
        for w in hiddenWindows { w.orderFront(nil) }
        hiddenWindows.last?.makeKeyAndOrderFront(nil)
        hiddenWindows.removeAll()
    }
}

/// The app a Dock click brought to the front, filled in by a workspace notification.
@MainActor private final class ActivatedApp { var name: String? }
