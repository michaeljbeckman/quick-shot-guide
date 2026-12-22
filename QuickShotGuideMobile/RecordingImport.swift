import AVFoundation
import CoreTransferable
import Speech
import UIKit
import UniformTypeIdentifiers
import QuickShotGuideKit

/// A screen recording from Photos, as a file Quick Shot Guide can read.
struct RecordingFile: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { SentTransferredFile($0.url) } importing: { received in
            let copy = URL.temporaryDirectory.appending(path: "recording-\(UUID().uuidString).\(received.file.pathExtension)")
            try FileManager.default.copyItem(at: received.file, to: copy)
            return RecordingFile(url: copy)
        }
    }
}

/// Makes a guide from a screen recording made with Control Center's Screen Recording (microphone on, so what
/// was said comes too). iOS doesn't let Quick Shot Guide see taps in other apps, so steps come from where the screen
/// changes: each screen you acted on, and the last one. All on this device.
enum RecordingImport {
    /// Thumbnails this small are enough to see a screen change and ignore noise.
    static let thumb = CGSize(width: 36, height: 78)

    struct Made { let guideID: UUID?; let steps: Int; let heardWords: Bool }

    static func make(from url: URL, library: MobileLibrary, scale: CGFloat) async -> Made {
        let asset = AVURLAsset(url: url)
        guard let duration = try? await asset.load(.duration).seconds, duration > 0 else { return Made(guideID: nil, steps: 0, heardWords: false) }
        let frames = await sample(asset, duration: duration)
        let words = await transcribe(asset)
        let found = RecordingSteps.steps(frames: frames, words: words, width: Features.recordingTaps ? Int(thumb.width) : 0)
        debugLog("steps at \(found.map { String(format: "%.2f", $0.time) })")
        // Full pictures at each step's moment.
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        var shots: [Data] = []
        var texts: [ShotText] = []
        for step in found {
            if let image = try? await generator.image(at: CMTime(seconds: step.time, preferredTimescale: 600)).image,
               let png = ImageProcessing.pngData(image) {
                shots.append(png)
                if Features.recordingTaps { texts.append(await ShotTextReader.read(image)) }
            }
        }
        guard shots.count == found.count, let id = await library.add(shots, to: nil, scale: scale), var guide = library.guide(id) else {
            return Made(guideID: nil, steps: 0, heardWords: false)
        }
        let start = guide.steps.count - found.count
        for (i, step) in found.enumerated() {
            // A tap read clearly from the recording gets a click circle; no guess, no circle.
            // First what the screens say (the next page is titled with what was tapped), then a press lighting up.
            let byTitle = Features.recordingTaps && i + 1 < texts.count ? RecordingSteps.tapByTitle(before: texts[i], after: texts[i + 1]) : nil
            if Features.recordingTaps, let tap = byTitle ?? step.tap { guide.steps[start + i].marks.append(Mark(kind: .click, start: tap)) }
            debugLog(String(format: "STEP %.2f ", step.time) + ((byTitle ?? step.tap).map { String(format: "%.4f %.4f %@", $0.x, $0.y, byTitle != nil ? "title" : "press") } ?? "none"))
            guard !step.spoken.isEmpty else { continue }
            let tidy = await CaptionCleaner.clean(step.spoken, useModel: true)
            guide.steps[start + i].spoken = step.spoken
            guide.steps[start + i].short = tidy.short
            guide.steps[start + i].full = tidy.full
        }
        if !words.isEmpty {
            guide.title = await CaptionCleaner.title(for: guide.steps.map { $0.caption(guide.captionMode) }, spoken: guide.steps.map(\.spoken), useModel: true)
        }
        library.save(guide)
        try? FileManager.default.removeItem(at: url)
        return Made(guideID: id, steps: found.count, heardWords: !words.isEmpty)
    }

    /// Grey thumbnails ten times a second (a press lights up for a fraction of a second).
    static func sample(_ asset: AVAsset, duration: Double) async -> [RecordingSteps.Frame] {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 96, height: 208)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.05, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.05, preferredTimescale: 600)
        let times = stride(from: 0.0, to: duration, by: 0.1).map { CMTime(seconds: $0, preferredTimescale: 600) }
        var frames: [RecordingSteps.Frame] = []
        for await result in generator.images(for: times) {
            guard let image = try? result.image, let pixels = grey(image) else { continue }
            frames.append(.init(time: result.requestedTime.seconds, pixels: pixels))
        }
        return frames.sorted { $0.time < $1.time }
    }

    static func debugLog(_ s: String) {
        #if DEBUG
        print("RecordingImport: \(s)")
        #endif
    }

    static func grey(_ image: CGImage) -> [UInt8]? {
        let w = Int(thumb.width), h = Int(thumb.height)
        var pixels = [UInt8](repeating: 0, count: w * h)
        let ok = pixels.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return ok ? pixels : nil
    }

    /// What was said, word by word with times, if the recording has sound. On-device SpeechTranscriber, as
    /// for dictation: no speech-recognition permission is asked for.
    static func transcribe(_ asset: AVAsset) async -> [RecordingSteps.Word] {
        guard let tracks = try? await asset.loadTracks(withMediaType: .audio), !tracks.isEmpty else { return [] }
        let audio = URL.temporaryDirectory.appending(path: "recording-\(UUID().uuidString).m4a")
        defer { try? FileManager.default.removeItem(at: audio) }
        guard let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else { return [] }
        do { try await export.export(to: audio, as: .m4a) } catch { debugLog("export \(error)"); return [] }
        let file: AVAudioFile
        do { file = try AVAudioFile(forReading: audio) } catch { debugLog("audio file \(error)"); return [] }
        let locale = await DictationService.supportedLocale(for: .current)
        let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [], attributeOptions: [.audioTimeRange])
        let status = await AssetInventory.status(forModules: [transcriber])
        debugLog("speech model \(status) for \(locale.identifier)")
        if status < .installed {
            do {
                if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) { try await request.downloadAndInstall() }
            } catch { debugLog("model install \(error)") }
        }
        let collect = Task { () -> [RecordingSteps.Word] in
            var words: [RecordingSteps.Word] = []
            do {
                for try await result in transcriber.results {
                    for run in result.text.runs {
                        let text = String(result.text[run.range].characters).trimmingCharacters(in: .whitespaces)
                        guard !text.isEmpty else { continue }
                        let start = run.audioTimeRange?.start.seconds ?? result.range.start.seconds
                        words.append(.init(text: text, start: start))
                    }
                }
            } catch { debugLog("results \(error)") }
            return words
        }
        // Feed the sound in the format the transcriber wants, converted from the file's own.
        guard let target = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            debugLog("no audio format (speech model missing?)")
            collect.cancel()
            return []
        }
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let (stream, input) = AsyncStream<AnalyzerInput>.makeStream()
        do {
            try await analyzer.start(inputSequence: stream)
            let source = file.processingFormat
            guard let converter = AVAudioConverter(from: source, to: target) else { throw CocoaError(.featureUnsupported) }
            let chunk: AVAudioFrameCount = 16_384
            while file.framePosition < file.length {
                guard let buffer = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: chunk) else { break }
                try file.read(into: buffer, frameCount: chunk)
                if buffer.frameLength == 0 { break }
                let ratio = target.sampleRate / source.sampleRate
                guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 1024) else { break }
                var fed = false
                var error: NSError?
                converter.convert(to: out, error: &error) { _, status in
                    if fed { status.pointee = .noDataNow; return nil }
                    fed = true
                    status.pointee = .haveData
                    return buffer
                }
                if let error { throw error }
                if out.frameLength > 0 { input.yield(AnalyzerInput(buffer: out)) }
            }
            input.finish()
            try await analyzer.finalizeAndFinishThroughEndOfInput()
        } catch {
            debugLog("analyzer \(error)")
            input.finish()
            collect.cancel()
            return []
        }
        let words = await collect.value
        return words.sorted { $0.start < $1.start }
    }
}
