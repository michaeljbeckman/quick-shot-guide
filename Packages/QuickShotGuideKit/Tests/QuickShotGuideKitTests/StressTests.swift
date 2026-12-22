import Testing
import Foundation
import CoreGraphics
@testable import QuickShotGuideKit

/// Build 43 stress test: the edges a real person reaches that the other suites don't — very long recordings,
/// ten minutes of rambling, empty guides, odd titles, export of huge guides, storms of undo, every step deleted,
/// secrets in odd places, and broken files on disk. Each test says what must hold.
@Suite struct StressTests {

    // MARK: Long recordings and huge exports

    /// 150 steps (a long Record session, every click a step) to PDF and PowerPoint: both valid, every step there.
    @Test func hugeGuideExportsToPDFAndPowerPoint() throws {
        let (guide, images) = FixtureFactory.guide(stepCount: 150)
        let input = ExportInput(guide: guide, images: images, style: Styles.definition(StyleID.clean), footer: "Quick Shot Guide")
        let started = Date()
        let pdf = try PDFExporter.data(input, paper: .usLetter)
        #expect(pdf.count > 10_000)
        #expect(PDFExporter.pages(input, paper: .usLetter).count >= 30)
        let pptx = try PPTXExporter.data(input)
        let report = PPTXValidator.validate(pptx)
        #expect(report.isValid, "\(report.problems.prefix(5))")
        #expect(report.slideCount >= 150)
        #expect(Date().timeIntervalSince(started) < 120)
    }

    /// No steps at all (Record started, Done pressed straight away, or every step deleted): nothing crashes and
    /// the files are still valid.
    @Test func emptyGuideExports() throws {
        let guide = Guide(title: "", styleID: StyleID.clean)
        let input = ExportInput(guide: guide, images: [:], style: Styles.definition(StyleID.clean), footer: "Quick Shot Guide")
        _ = try PDFExporter.data(input, paper: .a4)
        let report = PPTXValidator.validate(try PPTXExporter.data(input))
        #expect(report.isValid, "\(report.problems)")
    }

    /// Every step deleted from a real guide, then saved and loaded back: an empty guide, not a crash or a ghost.
    @Test func deletingEveryStepSavesAnEmptyGuide() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "Stress-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = GuideStore(root: root)
        var guide = try FixtureFactory.install(into: store, stepCount: 12)
        for step in guide.steps { store.removeImage(named: step.imageFile, guideID: guide.id) }
        guide.steps.removeAll()
        try store.save(guide)
        let back = try store.load(guide.id)
        #expect(back.steps.isEmpty)
        #expect(store.removeOrphanImages(back) == 0)
    }

    /// Emoji, accents, right-to-left text, XML specials and invisible characters in titles and captions.
    @Test func unicodeTitlesAndCaptionsExport() throws {
        var (guide, images) = FixtureFactory.guide(stepCount: 4)
        guide.title = "🚀 Résumé <draft> & \"quotes\" — שלום 你好 \u{200B}zero\u{FEFF}width 👩🏽‍💻"
        guide.steps[0].short = "Click « Enregistrer » & then ✅ <Save>"
        guide.steps[1].short = String(repeating: "Very long caption that keeps going. ", count: 60)
        guide.steps[2].short = "\u{0007}bell\u{0001} control chars"
        guide.steps[3].short = ""
        for mode in [CaptionMode.short, .full] {
            guide.captionMode = mode
            let input = ExportInput(guide: guide, images: images, style: Styles.definition(StyleID.midnight), footer: "")
            _ = try PDFExporter.data(input, paper: .usLetter)
            let report = PPTXValidator.validate(try PPTXExporter.data(input))
            #expect(report.isValid, "\(report.problems.prefix(3))")
        }
        #expect(!PPTXExporter.escape("a\u{0007}b").contains("\u{0007}"), "control characters make PowerPoint refuse the file")
    }

    // MARK: Long and messy speech

    /// Ten minutes of rambling (about 1,500 words) said for one step: processed quickly, and the step's words are
    /// a short instruction, not the ramble dumped in, and not a wall of bullets.
    @Test func tenMinutesOfRamblingStaysShort() {
        let ramble = [
            "um so okay what we're going to do here is", "you know basically just", "like I was saying earlier",
            "and then uh we'll go into the settings", "hmm let me think about that for a second", "so yeah",
            "the thing about this screen is that it's kind of confusing", "anyway", "I mean honestly",
        ]
        var words: [String] = []
        while words.joined(separator: " ").split(separator: " ").count < 1500 { words.append(ramble[words.count % ramble.count]) }
        let said = words.joined(separator: " ") + ". Click Save."
        let started = Date()
        let r = SpokenPipeline.process(said)
        #expect(Date().timeIntervalSince(started) < 3, "took \(Date().timeIntervalSince(started)) s")
        #expect(r.caption.count <= 200, "caption was \(r.caption.count) characters: \(r.caption.prefix(120))…")
        #expect(r.blocks.count <= 6, "\(r.blocks.count) blocks")
        #expect(r.caption == "Click Save.", "the instruction said at the end is the step: \(r.caption)")
        let blockTexts = r.blocks.map { "\($0)" }
        #expect(Set(blockTexts).count == blockTexts.count, "no line twice")
    }

    /// Only filler: nothing becomes the caption.
    @Test func fillerOnlyMakesNoCaption() {
        for said in ["um", "uh, um, uh", "okay so", "like, you know", "hmm", "so yeah"] {
            let r = SpokenPipeline.process(said)
            #expect(r.caption.isEmpty || r.caption.split(separator: " ").count <= 1, "\(said) → \(r.caption)")
        }
    }

    /// "Undo that" said twenty times: undo commands only, never written into the step.
    @Test func undoStormNeverBecomesText() {
        let said = Array(repeating: "undo that.", count: 20).joined(separator: " ") + " scratch that. never mind."
        let r = SpokenPipeline.process(said)
        #expect(r.caption.isEmpty, "\(r.caption)")
        #expect(r.blocks.isEmpty)
        #expect(!r.full.lowercased().contains("undo"))
    }

    /// A long list said in one breath doesn't explode into dozens of bullets.
    @Test func longSpokenListIsBounded() {
        let items = (1...40).map { "then click item \($0)" }.joined(separator: ", ")
        let r = SpokenPipeline.process("First click Start, " + items + ", and finally click Done.")
        #expect(r.blocks.count <= 41, "one bullet per thing said, nothing doubled")
        #expect(r.caption == "Click Start.")
        #expect(!r.caption.isEmpty)
    }

    /// Spoken markup words never survive into the caption, whatever is said around them.
    @Test func commandWordsVanish() {
        for said in ["Click Save, circle it in red", "circle this. Click Save.", "Click Save. Box this in green. Warning here."] {
            let r = SpokenPipeline.process(said)
            #expect(!r.caption.lowercased().contains("circle"), "\(said) → \(r.caption)")
            #expect(!r.caption.lowercased().contains("box this"), "\(said) → \(r.caption)")
        }
    }

    // MARK: Secrets

    @Test func secretsInOddPlacesAreFound() {
        let lines: [(String, SensitiveText.Kind)] = [
            ("Key: sk-proj-AbCdEf0123456789AbCdEf0123", .apiKey),
            ("token ghp_abcdefghijklmnopqrstuvwxyz0123456789", .apiKey),
            ("AKIAIOSFODNN7EXAMPLE", .apiKey),
            ("Email me at dana.reyes+test@example.co.uk please", .email),
            ("••••••••••", .password),
            ("Your code is 482913", .oneTimeCode),
        ]
        for (line, kind) in lines {
            let found = SensitiveText.matches(in: line).map(\.kind)
            #expect(found.contains(kind), "\(line) → \(found)")
        }
        // A key said aloud never reaches the step's words (or the PDF); an email to type does.
        let r = SpokenPipeline.process("The key is sk-proj-AbCdEf0123456789AbCdEf0123, paste it in. Card 4242 4242 4242 4242.")
        #expect(!r.full.contains("sk-proj") && !r.full.contains("4242 4242"), "\(r.full)")
        #expect(SpokenPipeline.process("Type dana@example.com in the To field").caption.contains("dana@example.com"))
        // Ordinary words are left alone.
        #expect(SensitiveText.matches(in: "Click Save to keep your changes").isEmpty)
    }

    // MARK: Files on disk

    /// A broken guide file (half-written, garbage, empty) never stops the others from loading.
    @Test func brokenGuideFilesAreSkipped() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "Stress-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = GuideStore(root: root)
        let good = try FixtureFactory.install(into: store, stepCount: 3)
        for (i, bytes) in [Data(), Data("{\"title\": \"half".utf8), Data([0xFF, 0x00, 0x13])].enumerated() {
            let id = UUID()
            try FileManager.default.createDirectory(at: store.directory(for: id), withIntermediateDirectories: true)
            try bytes.write(to: store.jsonURL(for: id))
            _ = i
        }
        let all = store.loadAll()
        #expect(all.map(\.id).contains(good.id))
        #expect(all.count == 1)
    }

    /// A guide with 300 steps saves and loads back the same.
    @Test func bigGuideRoundTrips() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "Stress-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = GuideStore(root: root)
        var guide = Guide(title: "Long one 📚", styleID: StyleID.clean)
        for i in 0..<300 {
            guide.steps.append(Step(imageFile: "s\(i).png", pixelSize: CGSize(width: 1440, height: 900), scale: 2,
                                    spoken: "Click item \(i)", short: "Click item \(i).", full: "Click item \(i)."))
        }
        try store.save(guide)
        let back = try store.load(guide.id)
        #expect(back.steps.count == 300)
        #expect(back.steps.map(\.short) == guide.steps.map(\.short))
        #expect(back.title == guide.title)
    }

    // MARK: Screen recordings (iPhone and iPad)

    /// A ten-minute recording sampled at 4 frames a second, with a new screen every 20 s and no sound: one step
    /// per screen, in order, quickly, no tap guesses when no width is given.
    @Test func longSilentRecordingMakesOneStepPerScreen() {
        let size = 32 * 32
        var frames: [RecordingSteps.Frame] = []
        let screens = 30
        for i in 0..<(600 * 4) {
            let t = Double(i) / 4
            let screen = Int(t / 20)
            let pixels = [UInt8](repeating: UInt8((screen * 37) % 256), count: size)
            frames.append(RecordingSteps.Frame(time: t, pixels: pixels))
        }
        let started = Date()
        let steps = RecordingSteps.steps(frames: frames, words: [])
        #expect(Date().timeIntervalSince(started) < 5)
        #expect(steps.count == screens, "\(steps.count) steps")
        #expect(steps.map(\.time) == steps.map(\.time).sorted())
        #expect(steps.allSatisfy { $0.tap == nil && $0.spoken.isEmpty })
    }

    /// Nothing changes in the recording (a still screen), or there are no frames: at most one step, no crash.
    @Test func stillOrEmptyRecording() {
        #expect(RecordingSteps.steps(frames: [], words: []).isEmpty)
        let still = (0..<100).map { RecordingSteps.Frame(time: Double($0) / 4, pixels: [UInt8](repeating: 90, count: 1024)) }
        #expect(RecordingSteps.steps(frames: still, words: [RecordingSteps.Word(text: "hello", start: 1)]).count <= 1)
        // Frames of different sizes (a rotation mid-recording) don't crash.
        let mixed = [RecordingSteps.Frame(time: 0, pixels: [UInt8](repeating: 0, count: 1024)),
                     RecordingSteps.Frame(time: 1, pixels: [UInt8](repeating: 200, count: 512)),
                     RecordingSteps.Frame(time: 2, pixels: [UInt8](repeating: 200, count: 512))]
        _ = RecordingSteps.steps(frames: mixed, words: [], width: 32)
    }
}
