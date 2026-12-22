import Foundation
import Observation
import Speech
import QuickShotGuideKit
@preconcurrency import AVFoundation

/// Live on-device dictation: microphone → SpeechAnalyzer + SpeechTranscriber.
/// Shows the changing ("volatile") text as it arrives and keeps the final text.
///
/// Each stretch of listening is its own `Session`. Stopping hands the session off to finish what it has
/// heard, so the next stretch can start at once, and nothing here waits on the main thread for the
/// microphone to open or close.
@Observable
final class DictationService {
    enum Status: Equatable {
        case idle
        case preparing(progress: Double?)   // "Getting dictation ready…"
        case listening
        case paused
        case unavailable(String)
    }

    private(set) var status: Status = .idle
    /// Final text so far, plus the volatile tail.
    private(set) var transcript = ""
    /// The same, as the recogniser handed it over: every finished phrase in order ("" for one left out) and the
    /// phrase still being heard. Record splits words between clicks by these.
    private(set) var phrases: [String] = []
    private(set) var volatile = ""
    /// 0...1, for the level meter.
    private(set) var level: Double = 0
    /// Whether listening is getting anywhere (no input at all, sound but no words), for a sign in place of a
    /// silent "Listening…".
    private(set) var hearing: HearingWatch.State = .fine
    @ObservationIgnored private var watch = HearingWatch()
    /// Reduce background sound was switched off for this session because the microphone went silent with it.
    private(set) var backgroundSoundDropped = false

    /// The stretch of listening going on now (getting ready counts).
    @ObservationIgnored private var session: Session?
    @ObservationIgnored var onTranscript: ((String) -> Void)?

    var isListening: Bool { status == .listening }

    /// One stretch of listening: its own microphone, recogniser and text.
    final class Session {
        let microphone = Microphone()
        var analyzer: SpeechAnalyzer?
        var input: AsyncStream<AnalyzerInput>.Continuation?
        var results: Task<Void, Never>?
        var phrases: [String] = []
        var volatile = ""
        var finalized: String { phrases.reduce("") { SpeechPhrases.join($0, $1) } }
        /// Set once the session is stopped or dropped; anything still starting up gives up.
        var ended = false

        var text: String { SpeechPhrases.join(finalized, volatile) }

        /// Closes the microphone and lets the recogniser finish the audio it already has. Returns the final text.
        func finish() async -> String {
            ended = true
            await microphone.close()
            input?.finish()
            input = nil
            if let analyzer {
                let results = self.results
                // Normally well under a second. A recogniser that doesn't answer must never hold up the next step.
                let done = await Waiting.finished(within: DictationService.finishLimit) {
                    try? await analyzer.finalizeAndFinishThroughEndOfInput()
                    await results?.value
                }
                if !done {
                    results?.cancel()
                    Task.detached { await analyzer.cancelAndFinishNow() }
                }
                self.analyzer = nil
            }
            results = nil
            if !volatile.isEmpty { phrases.append(volatile); volatile = "" }
            return finalized
        }

        /// Drops everything without waiting for the recogniser.
        func drop() async {
            ended = true
            await microphone.close()
            input?.finish()
            input = nil
            results?.cancel()
            results = nil
            if let analyzer {
                self.analyzer = nil
                Task.detached { await analyzer.cancelAndFinishNow() }
            }
        }
    }

    /// The longest a stopped session may take to hand back its last words.
    static let finishLimit: Duration = .seconds(2)

    /// The transcriber locale: the requested one if supported, else English (US).
    static func supportedLocale(for requested: Locale) async -> Locale {
        if let l = await SpeechTranscriber.supportedLocale(equivalentTo: requested) { return l }
        return await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "en-US")) ?? Locale(identifier: "en-US")
    }

    /// Makes sure the model for `locale` is installed, reporting progress while `wanted` stays true.
    func prepareModel(locale: Locale, wanted: @escaping () -> Bool = { true }) async throws -> SpeechTranscriber {
        // As the progressive preset, plus each word's confidence, to leave out phrases it barely heard.
        let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults],
                                            attributeOptions: [.transcriptionConfidence])
        if await AssetInventory.status(forModules: [transcriber]) < .installed,
           let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            if wanted() { status = .preparing(progress: 0) }
            let progress = request.progress
            let poll = Task { @MainActor [weak self] in
                while !Task.isCancelled {
                    if wanted() { self?.status = .preparing(progress: progress.fractionCompleted) }
                    try? await Task.sleep(for: .milliseconds(200))
                }
            }
            defer { poll.cancel() }
            try await request.downloadAndInstall()
        }
        return transcriber
    }

    /// Starts listening. Typing works throughout; if anything is missing the status says why.
    func start(locale requested: Locale) async {
        // Already listening or getting ready: one stretch at a time.
        guard session == nil else { return }
        let s = Session()
        session = s
        watch = HearingWatch()
        hearing = .fine
        transcript = ""
        phrases = []
        volatile = ""
        /// True while this start is still the one that's wanted.
        func current() -> Bool { session === s && !s.ended }
        /// Ends this start with a reason shown under the caption field.
        func unavailable(_ reason: String) {
            guard session === s else { return }
            session = nil
            status = .unavailable(reason)
        }
        guard SpeechTranscriber.isAvailable else {
            unavailable(String(localized: "Dictation isn’t available on this Mac. Type instead."))
            return
        }
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .notDetermined:
            let allowed = await AVCaptureDevice.requestAccess(for: .audio)
            guard current() else { return }
            if !allowed {
                unavailable(String(localized: "Microphone is off. Type instead."))
                return
            }
        case .authorized: break
        default:
            unavailable(String(localized: "Microphone is off. Type instead."))
            return
        }
        status = .preparing(progress: nil)
        do {
            let locale = await Self.supportedLocale(for: requested)
            let transcriber = try await prepareModel(locale: locale) { [weak self, weak s] in s != nil && self?.session === s }
            guard current() else { return }
            guard let natural = await s.microphone.open() else {
                unavailable(String(localized: "No microphone found. Type instead."))
                return
            }
            guard current() else { await s.microphone.close(); return }
            guard let target = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber], considering: natural) else {
                await s.microphone.close()
                unavailable(String(localized: "No microphone input. Type instead."))
                return
            }
            let analyzer = SpeechAnalyzer(modules: [transcriber])
            try await analyzer.prepareToAnalyze(in: target)
            guard current() else {
                // Stopped (the person typed, or the step ended) while the model was getting ready.
                await s.microphone.close()
                await analyzer.cancelAndFinishNow()
                return
            }
            let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
            s.analyzer = analyzer
            s.input = continuation
            s.results = Task { @MainActor [weak self, weak s] in
                do {
                    for try await result in transcriber.results {
                        guard let s else { return }
                        // A command word misheard at the start of a phrase ("Tim, …" for "Tip, …") is put right.
                        let text = SpeechPhrases.fixingMishearings(SpeechPhrases.fixingCommandWord(String(result.text.characters)))
                        if result.isFinal {
                            // A phrase the recogniser is very unsure of (far-off speech, a TV) is left out, unless
                            // it is a command; each kept phrase is its own sentence, so a pause is a sentence break.
                            let confidences = result.text.runs.compactMap { $0.transcriptionConfidence }
                            s.phrases.append(SpeechPhrases.keep(confidences: confidences, text: text) ? text : "")
                            s.volatile = ""
                        } else {
                            s.volatile = text
                        }
                        // Words that arrive after the session was stopped are collected by `finish`.
                        if let self, self.session === s {
                            if !text.isEmpty { self.watch.wordsArrived(); self.hearing = self.watch.state }
                            self.transcript = s.text
                            self.phrases = s.phrases
                            self.volatile = s.volatile
                            self.onTranscript?(s.text)
                        }
                    }
                } catch {
                    // The stream ends with an error when analysis is cancelled; the text so far is kept.
                }
            }
            s.microphone.onVoiceProcessingDropped = { [weak self] in
                Task { @MainActor in self?.backgroundSoundDropped = true }
            }
            try await s.microphone.start(to: target, feeding: continuation) { [weak self, weak s] level, peak in
                Task { @MainActor in
                    guard let self, let s, self.session === s else { return }
                    self.level = level
                    self.watch.heard(level: level, peak: peak, at: ProcessInfo.processInfo.systemUptime)
                    if self.hearing != self.watch.state { self.hearing = self.watch.state }
                }
            }
            guard current() else { return }   // stopped while the microphone was opening; `finish` closes it
            try await analyzer.start(inputSequence: stream)
            guard current() else { return }
            status = .listening
        } catch {
            guard session === s else { return }
            session = nil
            await s.drop()
            if session == nil { status = .unavailable(String(localized: "Dictation couldn’t start. Type instead.")) }
        }
    }

    /// Stops listening and lets the recogniser finish the audio already captured. Returns the final text.
    /// The microphone is free for the next stretch as soon as this is called, not when it returns.
    @discardableResult
    func stop() async -> String {
        guard let s = session else {
            if case .unavailable = status {} else { status = .idle }
            return transcript
        }
        session = nil
        s.ended = true
        level = 0
        if case .unavailable = status {} else { status = .idle }
        let text = await s.finish()
        // A newer stretch may have started while this one finished; its text is the live one now.
        if session == nil { transcript = text; phrases = s.phrases; volatile = "" }
        return text
    }

    /// Pauses because the user started typing. Keeps what was heard.
    func pause() async {
        _ = await stop()
        if session == nil, status == .idle { status = .paused }
    }

    /// Drops everything (Esc).
    func cancel() async {
        let s = session
        session = nil
        s?.ended = true
        level = 0
        transcript = ""
        phrases = []
        volatile = ""
        status = .idle
        await s?.drop()
    }

    static func join(_ a: String, _ b: String) -> String {
        let x = a.trimmingCharacters(in: .whitespaces), y = b.trimmingCharacters(in: .whitespaces)
        if x.isEmpty { return y }
        if y.isEmpty { return x }
        return x + " " + y
    }
}

/// Waiting for something, but only so long.
nonisolated enum Waiting {
    nonisolated final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var taken = false
        /// True the first time only.
        func take() -> Bool {
            lock.lock(); defer { lock.unlock() }
            if taken { return false }
            taken = true
            return true
        }
    }

    /// True if `work` finished within `limit`. If it didn't, the work carries on by itself; nobody waits for it.
    static func finished(within limit: Duration, _ work: @escaping @Sendable () async -> Void) async -> Bool {
        let once = Once()
        return await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            Task.detached {
                await work()
                if once.take() { cont.resume(returning: true) }
            }
            Task.detached {
                try? await Task.sleep(for: limit)
                if once.take() { cont.resume(returning: false) }
            }
        }
    }
}

/// The microphone. Opening and closing it can take a moment (longer with Bluetooth headphones), so every
/// call runs on its own queue and the app never waits on the main thread for it.
nonisolated final class Microphone: @unchecked Sendable {
    private static let queue = DispatchQueue(label: "com.lunarpebble.quickshotguide.microphone", qos: .userInitiated)
    /// Settings › Capture › Reduce background sound. Off by default: it cancels speech played through the Mac's
    /// own speakers, and on some Macs the microphone goes silent with it (then it is switched off for that
    /// session on its own). Read each time the microphone opens.
    static let reduceBackgroundSoundKey = "reduceBackgroundSound"
    static var reduceBackgroundSound: Bool { UserDefaults.standard.object(forKey: reduceBackgroundSoundKey) as? Bool ?? false }
    /// Called (on any thread) when voice processing was switched off because the input stayed all zeros.
    var onVoiceProcessingDropped: (@Sendable () -> Void)?
    /// Voice processing went silent once on this Mac since launch: it isn't tried again until the next launch.
    nonisolated(unsafe) static var voiceProcessingFailed = false
    // Touched only on `queue`.
    private var voiceProcessing = false
    private var dropped = false
    // Touched only on `queue`.
    private var engine: AVAudioEngine?
    private var tap: AVAudioNodeTapBlock?
    private var observer: NSObjectProtocol?

    /// Opens the input and returns its own format, or nil when there's no usable microphone.
    func open() async -> AVAudioFormat? {
        await withCheckedContinuation { (cont: CheckedContinuation<AVAudioFormat?, Never>) in
            Self.queue.async {
                guard AVCaptureDevice.default(for: .audio) != nil else { cont.resume(returning: nil); return }
                let engine = AVAudioEngine()
                // Reduce background sound: Apple's voice processing on the input (noise suppression, and the Mac's
                // own playback cancelled). Other apps' sound is lowered as little as possible. No new permission.
                self.voiceProcessing = false
                self.dropped = false
                if Microphone.reduceBackgroundSound && !Microphone.voiceProcessingFailed {
                    do {
                        try engine.inputNode.setVoiceProcessingEnabled(true)
                        engine.inputNode.voiceProcessingOtherAudioDuckingConfiguration =
                            AVAudioVoiceProcessingOtherAudioDuckingConfiguration(enableAdvancedDucking: false, duckingLevel: .min)
                        // Voice processing works on input and output together (the output is its echo reference);
                        // a silent output path keeps it from failing with "downlink" errors.
                        engine.mainMixerNode.outputVolume = 0
                        self.voiceProcessing = true
                    } catch {
                        // Not available for this input: carry on without it.
                    }
                }
                let format = engine.inputNode.outputFormat(forBus: 0)
                guard format.sampleRate > 0, format.channelCount > 0 else { cont.resume(returning: nil); return }
                self.engine = engine
                cont.resume(returning: format)
            }
        }
    }

    /// Starts sending what the microphone hears to `continuation`, converted to `target`.
    func start(to target: AVAudioFormat, feeding continuation: AsyncStream<AnalyzerInput>.Continuation,
               level: @escaping @Sendable (Double, Double) -> Void) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            Self.queue.async {
                guard let engine = self.engine else { cont.resume(throwing: CancellationError()); return }
                // All-zero input for a second and a half with voice processing on: it is not working with this
                // microphone, so it is switched off and listening carries on without it.
                let zeros = ZeroRun()
                // The tap holds the microphone until `close` removes the tap.
                let mic = self
                let tap = AudioTap.make(to: target, continuation: continuation) { value, peak, seconds in
                    level(value, peak)
                    if zeros.add(peak: peak, seconds: seconds) >= 1.5 {
                        Self.queue.async { mic.dropVoiceProcessing() }
                    }
                }
                self.tap = tap
                // No format given: the tap takes whatever the input delivers, so a change of microphone can't trip it.
                engine.inputNode.installTap(onBus: 0, bufferSize: 2048, format: nil, block: tap)
                engine.prepare()
                do {
                    try engine.start()
                    self.observer = self.watch(engine)
                    cont.resume()
                } catch {
                    engine.inputNode.removeTap(onBus: 0)
                    self.engine = nil
                    self.tap = nil
                    cont.resume(throwing: error)
                }
            }
        }
    }

    /// Restarts the input without voice processing (on `queue`).
    private func dropVoiceProcessing() {
        guard voiceProcessing, !dropped, let engine, let tap else { return }
        dropped = true
        voiceProcessing = false
        Microphone.voiceProcessingFailed = true
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        try? engine.inputNode.setVoiceProcessingEnabled(false)
        engine.inputNode.installTap(onBus: 0, bufferSize: 2048, format: nil, block: tap)
        engine.prepare()
        try? engine.start()
        onVoiceProcessingDropped?()
    }

    private func watch(_ engine: AVAudioEngine) -> NSObjectProtocol {
        NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self] _ in
            self?.inputChanged()
        }
    }

    /// The input changed while listening (headphones connected, a microphone unplugged): carry on with the new one.
    private func inputChanged() {
        Self.queue.async {
            guard let engine = self.engine, let tap = self.tap, !engine.isRunning else { return }
            engine.inputNode.removeTap(onBus: 0)
            let format = engine.inputNode.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else { return }
            engine.inputNode.installTap(onBus: 0, bufferSize: 2048, format: nil, block: tap)
            engine.prepare()
            try? engine.start()
        }
    }

    /// Closes the input. Safe to call at any point, more than once.
    func close() async {
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            Self.queue.async {
                if let observer = self.observer { NotificationCenter.default.removeObserver(observer) }
                self.observer = nil
                self.tap = nil
                if let engine = self.engine {
                    engine.inputNode.removeTap(onBus: 0)
                    engine.stop()
                }
                self.engine = nil
                cont.resume()
            }
        }
    }
}

/// How long the input has been all zeros, counted on the audio thread.
nonisolated final class ZeroRun: @unchecked Sendable {
    private let lock = NSLock()
    private var seconds = 0.0
    /// Adds one buffer; returns the seconds of zeros in a row so far.
    func add(peak: Double, seconds dt: Double) -> Double {
        lock.lock(); defer { lock.unlock() }
        seconds = peak <= 0.000_000_1 ? seconds + dt : 0
        return seconds
    }
}

/// Builds the audio tap outside the main actor: it runs on the audio thread.
nonisolated enum AudioTap {
    /// Converts whatever the input delivers to the recogniser's format. Used only on the audio thread.
    final class Converter: @unchecked Sendable {
        let target: AVAudioFormat
        private var source: AVAudioFormat?
        private var converter: AVAudioConverter?

        init(to target: AVAudioFormat) { self.target = target }

        /// The converter from `format`, remade when the input's format changes; nil if there isn't one.
        func converter(from format: AVAudioFormat) -> AVAudioConverter? {
            if source != format {
                source = format
                converter = AVAudioConverter(from: format, to: target)
            }
            return converter
        }
    }

    static func make(to target: AVAudioFormat, continuation: AsyncStream<AnalyzerInput>.Continuation,
                     level: @escaping @Sendable (Double, Double, Double) -> Void) -> AVAudioNodeTapBlock {
        let box = Converter(to: target)
        return { input, _ in
            // Voice processing hands over several channels; the first is the processed voice.
            let buffer = firstChannel(input)
            level(rms(buffer), peak(buffer), Double(buffer.frameLength) / max(buffer.format.sampleRate, 1))
            if buffer.format == box.target {
                continuation.yield(AnalyzerInput(buffer: buffer))
                return
            }
            guard let converter = box.converter(from: buffer.format) else { return }
            let ratio = box.target.sampleRate / buffer.format.sampleRate
            let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio + 1024)
            guard let out = AVAudioPCMBuffer(pcmFormat: box.target, frameCapacity: capacity) else { return }
            nonisolated(unsafe) var consumed = false
            var error: NSError?
            converter.convert(to: out, error: &error) { _, status in
                if consumed { status.pointee = .noDataNow; return nil }
                consumed = true
                status.pointee = .haveData
                return buffer
            }
            if error == nil, out.frameLength > 0 { continuation.yield(AnalyzerInput(buffer: out)) }
        }
    }

    /// The loudest sample (0…1) in the first channel.
    static func peak(_ buffer: AVAudioPCMBuffer) -> Double {
        guard let data = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        var m: Float = 0
        for i in 0..<Int(buffer.frameLength) { m = max(m, abs(data[i])) }
        return Double(m)
    }

    /// More than two channels (voice processing's output): the first channel alone, as mono.
    static func firstChannel(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer {
        guard buffer.format.channelCount > 2, let data = buffer.floatChannelData?[0],
              let mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: buffer.format.sampleRate, channels: 1, interleaved: false),
              let out = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: buffer.frameLength),
              let dest = out.floatChannelData?[0] else { return buffer }
        for i in 0..<Int(buffer.frameLength) { dest[i] = data[i] }
        out.frameLength = buffer.frameLength
        return out
    }

    static func rms(_ buffer: AVAudioPCMBuffer) -> Double {
        guard let data = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        var sum: Float = 0
        for i in 0..<Int(buffer.frameLength) { sum += data[i] * data[i] }
        let rms = sqrt(sum / Float(buffer.frameLength))
        // Map roughly -50 dB...0 dB to 0...1.
        let db = 20 * log10(max(rms, 0.000_01))
        return Double(min(max((db + 50) / 50, 0), 1))
    }
}
