import AppKit
import ScreenCaptureKit
import Speech
@preconcurrency import AVFoundation
import QuickShotGuideKit

/// `Quick Shot Guide --self-test capture|dictation|cleanup|export [--no-prompt] [--live]`
/// Runs the real code path once inside the sandboxed app, prints a JSON result, saves it
/// to the container's Application Support/SelfTest folder, and quits.
final class SelfTestRunner: NSObject, NSApplicationDelegate {
    let test: String
    let prompt: Bool
    private var synth: AVSpeechSynthesizer?

    init(test: String, prompt: Bool) {
        self.test = test
        self.prompt = prompt
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 300) {
            Self.emit(["test": self.test, "pass": false, "reason": "timed out after 300 s"], name: self.test)
            exit(2)
        }
        Task {
            var result: [String: Any] = ["test": test, "date": ISO8601DateFormatter().string(from: .now),
                                         "macOS": ProcessInfo.processInfo.operatingSystemVersionString]
            switch test {
            case "capture": result.merge(await capture()) { $1 }
            case "dictation": result.merge(await dictation()) { $1 }
            case "replay": result.merge(await replay()) { $1 }
            case "cleanup": result.merge(await cleanup()) { $1 }
            case "export": result.merge(await export()) { $1 }
            case "snapshots": result.merge(await SnapshotRunner.run()) { $1 }
            case "film": result.merge(await FilmRunner.run()) { $1 }
            case "ramble": result.merge(await FilmRunner.ramble()) { $1 }
            case "stress": result.merge(await StressTest.run()) { $1 }
            case "imageprep": result.merge(await ImagePrepTest.run()) { $1 }
            case "agent": result.merge(await AgentLinkTest.run()) { $1 }
            case "record": result.merge(await RecordTest.run()) { $1 }
            // Replays a saved recording of your own (SelfTest/record-in/real.json): screenshots, clicks and the words as heard.
            case "record-real": result.merge(await RecordTest.run(input: "real.json", output: "record-real-out")) { $1 }
            // The same for the other recordings below. None of them ship with the source.
            case "record-plugins": result.merge(await RecordTest.run(input: "plugins.json", output: "record-plugins-out")) { $1 }
            case "library": result.merge(await LibraryWindowTest.run()) { $1 }
            case "vault": result.merge(await VaultTest.run()) { $1 }
            case "panel": result.merge(await PanelTest.run()) { $1 }
            case "ui": result.merge(await UIShotsTest.run()) { $1 }
            case "voice": result.merge(await VoiceStepTest.run()) { $1 }
            case "voice-prompt": result.merge(await VoiceStepTest.run(input: "prompt-voice.json")) { $1 }
            case "record-agent": result.merge(await RecordTest.run(input: "agent.json", output: "record-agent-out")) { $1 }
            case "record-prompt": result.merge(await RecordTest.run(input: "prompt.json", output: "record-prompt-out")) { $1 }
            case "glass": result.merge(await GlassShotsTest.run()) { $1 }
            case "windows": result.merge(await WindowShotsTest.run()) { $1 }
            case "record-long": result.merge(await RecordLongTest.run()) { $1 }
            case "polish":
                // The fixture guide's steps through Polish, to read what the on-device model really does.
                let store = GuideStore(root: FileManager.default.temporaryDirectory.appending(path: "Polish-\(UUID().uuidString)"))
                let steps = (try? FixtureFactory.install(into: store, stepCount: 6))?.steps.map { StepText.action($0.caption(.full)) } ?? []
                let tidy = await CaptionCleaner.polish(steps, tone: .tidy, useModel: true)
                result["appleIntelligence"] = CaptionCleaner.unavailableReason ?? "available"
                result["before"] = steps
                result["tidy"] = tidy ?? []
                result["shorter"] = await CaptionCleaner.polish(steps, tone: .shorter, useModel: true) ?? []
                result["formal"] = await CaptionCleaner.polish(steps, tone: .formal, useModel: true) ?? []
                result["friendlier"] = await CaptionCleaner.polish(steps, tone: .friendlier, useModel: true) ?? []
                result["pass"] = tidy != nil
            case "sample":
                // Adds the fixture guide to the real library, for the manual test.
                if let store = try? GuideStore.appDefault(), let g = try? FixtureFactory.install(into: store, stepCount: 6) {
                    result["pass"] = true
                    result["guide"] = g.displayTitle
                } else {
                    result["pass"] = false
                }
            default:
                result["pass"] = false
                result["reason"] = "usage: --self-test capture|dictation|cleanup|export"
            }
            Self.emit(result, name: test)
            exit((result["pass"] as? Bool) == true ? 0 : 1)
        }
    }

    static func emit(_ result: [String: Any], name: String) {
        let data = (try? JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys])) ?? Data()
        FileHandle.standardOutput.write(data)
        FileHandle.standardOutput.write(Data("\n".utf8))
        if let dir = try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appending(path: "SelfTest") {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? data.write(to: dir.appending(path: "\(name).json"))
        }
    }

    // MARK: capture

    func capture() async -> [String: Any] {
        var out: [String: Any] = [:]
        var access = CGPreflightScreenCaptureAccess()
        out["screenRecordingAllowed"] = access
        if !access && prompt {
            access = Permissions.requestScreenRecording()
            // Stay alive a moment so macOS can show its request and list Quick Shot Guide in System Settings.
            if !access { try? await Task.sleep(for: .seconds(6)) }
        }
        guard access else {
            out["pass"] = false
            out["reason"] = "Screen Recording isn't allowed for Quick Shot Guide yet. Allow it in System Settings > Privacy & Security > Screen & System Audio Recording, then run this again."
            return out
        }
        guard let screen = NSScreen.main else { out["pass"] = false; out["reason"] = "no screen"; return out }
        // A red window of Quick Shot Guide's own over the area to capture. It must not appear in the screenshot.
        let sel = NSRect(x: screen.frame.minX + 200, y: screen.frame.minY + 200, width: 320, height: 200)
        let w = NSWindow(contentRect: sel, styleMask: .borderless, backing: .buffered, defer: false)
        w.backgroundColor = .systemRed
        w.level = .floating
        w.orderFrontRegardless()
        try? await Task.sleep(for: .milliseconds(700))
        do {
            let t0 = Date()
            let shot = try await ScreenCapturer.capture(rect: sel, on: screen, showsCursor: false, content: nil)
            guard let png = ImageProcessing.pngData(shot.image) else { throw CocoaError(.fileWriteUnknown) }
            let store = try GuideStore.appDefault()
            let dir = store.root.appending(path: "SelfTest")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try png.write(to: dir.appending(path: "capture-excluded.png"), options: .atomic)
            out["releaseToSavedMs"] = Int(Date().timeIntervalSince(t0) * 1000)
            // The same rectangle without excluding Quick Shot Guide: the red window must show here.
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            let id = ScreenCapturer.displayID(of: screen)
            if let display = content.displays.first(where: { $0.displayID == id }) {
                let config = SCStreamConfiguration()
                config.sourceRect = ScreenCapturer.displayLocalRect(sel, screenFrame: screen.frame)
                config.width = shot.image.width
                config.height = shot.image.height
                let pid = ProcessInfo.processInfo.processIdentifier
                out["ownWindowsSeen"] = content.windows.filter { $0.owningApplication?.processID == pid }.count
                let included = try await SCScreenshotManager.captureImage(
                    contentFilter: SCContentFilter(display: display, including: content.applications, exceptingWindows: []),
                    configuration: config)
                out["redFractionIncluded"] = Self.redFraction(included)
                if CommandLine.arguments.contains("--images") {
                    out["includedPNG"] = ImageProcessing.pngData(included)?.base64EncodedString()
                    out["excludedPNG"] = png.base64EncodedString()
                }
            }
            w.orderOut(nil)
            out["pixelSize"] = "\(shot.image.width)x\(shot.image.height)"
            out["expectedPixelSize"] = "\(Int(sel.width * screen.backingScaleFactor))x\(Int(sel.height * screen.backingScaleFactor))"
            out["scale"] = shot.scale
            let redEx = Self.redFraction(shot.image)
            out["redFractionExcluded"] = redEx
            let sizeOK = shot.image.width == Int(sel.width * screen.backingScaleFactor)
            let included = out["redFractionIncluded"] as? Double ?? 0
            out["pass"] = redEx < 0.1 && included > 0.9 && sizeOK
            out["savedTo"] = dir.appending(path: "capture-excluded.png").path
        } catch {
            w.orderOut(nil)
            out["pass"] = false
            out["reason"] = "\(error)"
        }
        return out
    }

    static func redFraction(_ image: CGImage) -> Double {
        let rep = NSBitmapImageRep(cgImage: image)
        var red = 0, total = 0
        let step = max(1, image.width / 40)
        for x in stride(from: 0, to: image.width, by: step) {
            for y in stride(from: 0, to: image.height, by: step) {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                total += 1
                if c.redComponent > 0.6 && c.redComponent - max(c.greenComponent, c.blueComponent) > 0.3 { red += 1 }
            }
        }
        return total == 0 ? 0 : Double(red) / Double(total)
    }

    // MARK: dictation

    static let sentences = [
        "Click the New Invoice button and fill in the customer name.",
        "Open System Settings and click Wi-Fi in the sidebar on the left.",
        "Select the folder and press command I to open the Get Info window.",
    ]

    /// `--self-test replay`: the Debug 25 test script, spoken by the synthesiser into files (no microphone, no
    /// sound), through the recogniser set up exactly as Record's (confidences, the command-word fixes, the
    /// keep rule), then split between clicks by `HeardSplit` and read by `SpokenPipeline`.
    func replay() async -> [String: Any] {
        let script: [[String]] = [
            ["Title this. Mac health check.", "Start on the General page."],
            ["Open Storage. There are two things to check. First, wait for the bars to finish loading. Second, look at the biggest category.", "Tip. The numbers can take a minute to settle."],
            ["Open Date and Time. Box this in green.", "Make sure the time zone is right.", "Tag this onboarding."],
            ["Title is Mac health check."],
        ]
        do {
            let locale = await DictationService.supportedLocale(for: Locale(identifier: "en-US"))
            let service = DictationService()
            var phrases: [String] = []
            var heardRows: [[String: Any]] = []
            var split = HeardSplit()
            var steps: [[String: Any]] = []
            for click in script {
                for line in click {
                    let file = try await synthesize(line)
                    let transcriber = try await service.prepareModel(locale: locale)
                    let analyzer = SpeechAnalyzer(modules: [transcriber])
                    let collector = Task { () throws -> [(String, [Double])] in
                        var out: [(String, [Double])] = []
                        for try await r in transcriber.results where r.isFinal {
                            out.append((String(r.text.characters), r.text.runs.compactMap { $0.transcriptionConfidence }))
                        }
                        return out
                    }
                    let audio = try AVAudioFile(forReading: file)
                    if let last = try await analyzer.analyzeSequence(from: audio) { try await analyzer.finalizeAndFinish(through: last) }
                    else { await analyzer.cancelAndFinishNow() }
                    for (raw, conf) in try await collector.value {
                        let text = SpeechPhrases.fixingCommandWord(raw)
                        let kept = SpeechPhrases.keep(confidences: conf, text: text)
                        phrases.append(kept ? text : "")
                        heardRows.append(["said": line, "heard": raw, "fixed": text, "kept": kept,
                                          "confidence": conf.isEmpty ? -1 : conf.reduce(0, +) / Double(conf.count)])
                    }
                    try? FileManager.default.removeItem(at: file)
                }
                let words = split.take(phrases: phrases, volatile: "")
                let r = SpokenPipeline.process(words, markupOnly: false)
                steps.append(["words": words, "caption": r.caption, "title": r.title ?? "", "tags": r.tags,
                              "labels": r.understood.map { "\($0.kind.rawValue): \($0.text)" }])
            }
            let allWords = heardRows.allSatisfy { ($0["kept"] as? Bool) == true }
            return ["heard": heardRows, "steps": steps, "pass": !phrases.isEmpty && allWords && !(steps.first?["title"] as? String ?? "").isEmpty
                    && !(steps.last?["title"] as? String ?? "").isEmpty]
        } catch {
            return ["pass": false, "reason": "\(error)"]
        }
    }

    func dictation() async -> [String: Any] {
        var out: [String: Any] = [:]
        out["transcriberAvailable"] = SpeechTranscriber.isAvailable
        if CommandLine.arguments.contains("--live") {
            return await liveDictation()
        }
        do {
            let locale = await DictationService.supportedLocale(for: Locale(identifier: "en-US"))
            out["locale"] = locale.identifier
            var rows: [[String: Any]] = []
            var total = 0.0
            for sentence in Self.sentences {
                let file = try await synthesize(sentence)
                let transcriber = SpeechTranscriber(locale: locale, preset: .transcription)
                let service = DictationService()
                _ = try await service.prepareModel(locale: locale)
                let analyzer = SpeechAnalyzer(modules: [transcriber])
                let collector = Task { () throws -> String in
                    var text = ""
                    for try await r in transcriber.results where r.isFinal { text += String(r.text.characters) }
                    return text
                }
                let audio = try AVAudioFile(forReading: file)
                if let last = try await analyzer.analyzeSequence(from: audio) {
                    try await analyzer.finalizeAndFinish(through: last)
                } else {
                    await analyzer.cancelAndFinishNow()
                }
                let heard = try await collector.value
                let acc = Self.wordAccuracy(expected: sentence, heard: heard)
                total += acc
                rows.append(["expected": sentence, "heard": heard, "wordAccuracy": acc])
            }
            let mean = total / Double(Self.sentences.count)
            out["rows"] = rows
            out["meanWordAccuracy"] = mean
            out["pass"] = mean >= 0.9
        } catch {
            out["pass"] = false
            out["reason"] = "\(error)"
        }
        return out
    }

    /// `--live`: listens to the microphone for 10 seconds through the same service the caption bar uses.
    func liveDictation() async -> [String: Any] {
        var out: [String: Any] = ["mode": "live"]
        let service = DictationService()
        await service.start(locale: Locale.current)
        out["statusAfterStart"] = "\(service.status)"
        guard service.isListening else {
            out["pass"] = false
            out["reason"] = "dictation didn't start: \(service.status)"
            return out
        }
        FileHandle.standardError.write(Data("Listening for 10 seconds. Say: Click the New Invoice button and fill in the customer name.\n".utf8))
        try? await Task.sleep(for: .seconds(10))
        let text = await service.stop()
        out["heard"] = text
        out["wordAccuracy"] = Self.wordAccuracy(expected: Self.sentences[0], heard: text)
        out["pass"] = !text.isEmpty
        return out
    }

    func synthesize(_ text: String) async throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "selftest-\(UUID().uuidString).caf")
        let synth = AVSpeechSynthesizer()
        self.synth = synth
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "en-US")
        let box = SynthBox(url: url)
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            box.cont = cont
            DispatchQueue.global().asyncAfter(deadline: .now() + 20) { box.finish() }
            synth.write(utterance, toBufferCallback: SynthBox.callback(box))
        }
        if let e = box.error { throw e }
        if box.frames == 0 { throw CocoaError(.fileWriteUnknown) }
        box.file = nil
        return url
    }

    static func wordAccuracy(expected: String, heard: String) -> Double {
        func words(_ s: String) -> [String] {
            s.lowercased().replacingOccurrences(of: "-", with: "")
                .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
        }
        let a = words(expected), b = words(heard)
        guard !a.isEmpty else { return 0 }
        var d = Array(0...b.count)
        for i in 1...a.count {
            var prev = d[0]
            d[0] = i
            for j in stride(from: 1, through: b.count, by: 1) {
                let tmp = d[j]
                d[j] = a[i - 1] == b[j - 1] ? prev : min(prev, d[j], d[j - 1]) + 1
                prev = tmp
            }
        }
        return max(0, 1 - Double(d[b.count]) / Double(a.count))
    }

    // MARK: cleanup

    struct Fixture: Decodable { let id: Int; let screen: String; let spoken: String }

    func cleanup() async -> [String: Any] {
        var out: [String: Any] = [:]
        out["appleIntelligence"] = CaptionCleaner.unavailableReason ?? "available"
        guard let url = Bundle.main.url(forResource: "spoken-captions", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let fixtures = try? JSONDecoder().decode([Fixture].self, from: data) else {
            out["pass"] = false
            out["reason"] = "fixtures missing from the app bundle"
            return out
        }
        var rows: [[String: Any]] = []
        let t0 = Date()
        var modelCount = 0
        for f in fixtures {
            let r = await CaptionCleaner.clean(f.spoken, useModel: true)
            if r.source == .model { modelCount += 1 }
            rows.append(["id": f.id, "screen": f.screen, "spoken": f.spoken, "short": r.short, "full": r.full, "source": r.source.rawValue])
        }
        let title = await CaptionCleaner.title(for: rows.prefix(5).compactMap { $0["short"] as? String }, useModel: true)
        out["ms"] = Int(Date().timeIntervalSince(t0) * 1000)
        out["rows"] = rows
        out["fromModel"] = modelCount
        out["fromRules"] = fixtures.count - modelCount
        out["sampleTitle"] = title
        out["pass"] = rows.count == 20 && rows.allSatisfy { !(($0["short"] as? String) ?? "").isEmpty }
        return out
    }

    // MARK: export

    func export() async -> [String: Any] {
        var out: [String: Any] = [:]
        let (guide, images) = FixtureFactory.guide(stepCount: 10)
        let dir = FileManager.default.temporaryDirectory.appending(path: "SelfTestExport")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        do {
            var t0 = Date()
            let input = ExportInput(guide: guide, images: images, style: Styles.clean, footer: "")
            let pdf = try PDFExporter.data(input, paper: .usLetter)
            out["pdfSeconds"] = Date().timeIntervalSince(t0)
            out["pdfBytes"] = pdf.count
            t0 = Date()
            let pptx = try PPTXExporter.data(ExportInput(guide: guide, images: images, style: Styles.blueprint, footer: ""))
            out["pptxSeconds"] = Date().timeIntervalSince(t0)
            out["pptxBytes"] = pptx.count
            let report = PPTXValidator.validate(pptx)
            out["pptxProblems"] = report.problems
            out["pass"] = report.isValid && pdf.count < 5_000_000 && (out["pdfSeconds"] as? Double ?? 9) < 3
        } catch {
            out["pass"] = false
            out["reason"] = "\(error)"
        }
        return out
    }
}

/// Writes synthesised speech to a file; used off the main actor by AVSpeechSynthesizer.
nonisolated final class SynthBox: @unchecked Sendable {
    let url: URL
    var file: AVAudioFile?
    var error: Error?
    var frames = 0
    var done = false
    var cont: CheckedContinuation<Void, Never>?
    let lock = NSLock()

    init(url: URL) { self.url = url }

    func finish() {
        lock.lock()
        defer { lock.unlock() }
        if !done { done = true; cont?.resume() }
    }

    static func callback(_ box: SynthBox) -> AVSpeechSynthesizer.BufferCallback {
        { buffer in
            guard let pcm = buffer as? AVAudioPCMBuffer else { return }
            if pcm.frameLength == 0 { box.finish(); return }
            box.frames += Int(pcm.frameLength)
            do {
                if box.file == nil {
                    box.file = try AVAudioFile(forWriting: box.url, settings: pcm.format.settings,
                                               commonFormat: pcm.format.commonFormat, interleaved: pcm.format.isInterleaved)
                }
                try box.file?.write(from: pcm)
            } catch {
                box.error = error
            }
        }
    }
}
