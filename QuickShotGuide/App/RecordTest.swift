import AppKit
import QuickShotGuideKit

/// `--self-test record`: Record's real step code without the screen or the mouse. Reads
/// Application Support/SelfTest/record-in/frames.json (`{"app": …, "trailing": …, "frames": [{file, click: [x, y], spoken}]}`,
/// clicks in the screenshot's unit space, top-left origin) and the PNGs beside it, records them into a temporary
/// library as if each were a click, exports the guide as a PDF to SelfTest/record-out/guide.pdf, and reports
/// every step's caption, marks and blurs.
enum RecordTest {
    /// `markupOnly`, and a label (as the live view shows it) to undo or to keep as words, for item 14.
    struct Frame: Decodable { var file: String; var click: [Double]; var spoken: String; var markupOnly: Bool?; var undoLabel: String?; var keepLabel: String? }
    struct Input: Decodable { var app: String?; var trailing: String?; var closing: String?; var frames: [Frame] }

    @MainActor
    static func run(input file: String = "frames.json", output: String = "record-out") async -> [String: Any] {
        guard let support = try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true) else {
            return ["pass": false, "reason": "no Application Support"]
        }
        let inDir = support.appending(path: "SelfTest/record-in")
        let outDir = support.appending(path: "SelfTest/\(output)")
        try? FileManager.default.removeItem(at: outDir)
        try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        guard let data = try? Data(contentsOf: inDir.appending(path: file)),
              let input = try? JSONDecoder().decode(Input.self, from: data) else {
            return ["pass": false, "reason": "couldn't read record-in/frames.json"]
        }
        var frames: [(image: CGImage, click: CGPoint, spoken: String, edits: SpokenEdits?)] = []
        var live: [[String: Any]] = []
        for f in input.frames {
            guard let image = ImageProcessing.load(url: inDir.appending(path: f.file)), f.click.count == 2 else {
                return ["pass": false, "reason": "couldn't load \(f.file)"]
            }
            // What the live view shows for these words, and the person's choices on it.
            let shown = SpokenPipeline.process(f.spoken, markupOnly: f.markupOnly ?? false)
            var edits: SpokenEdits?
            if f.markupOnly != nil || f.undoLabel != nil || f.keepLabel != nil {
                let e = SpokenEdits()
                e.markupOnly = f.markupOnly ?? false
                if let l = f.undoLabel, let u = shown.understood.first(where: { $0.text == l }) { e.dropped.insert(u.source) }
                if let l = f.keepLabel, let u = shown.understood.first(where: { $0.text == l }) { e.asWords.insert(u.source) }
                edits = e
            }
            if !f.spoken.isEmpty {
                live.append(["said": f.spoken, "caption": shown.caption, "feedback": shown.feedback ?? "",
                             "labels": shown.understood.map { "\($0.kind.rawValue): \($0.text)" }])
            }
            // As dictation hands the words over: misheard screen words put right ("pays the password").
            frames.append((image, CGPoint(x: f.click[0], y: f.click[1]), SpeechPhrases.fixingMishearings(f.spoken), edits))
        }

        let root = FileManager.default.temporaryDirectory.appending(path: "RecordTest-\(UUID().uuidString)")
        let defaults = UserDefaults(suiteName: "QuickShotGuideRecordTest") ?? .standard
        defaults.removePersistentDomain(forName: "QuickShotGuideRecordTest")
        let app = AppModel(store: GuideStore(root: root), settings: AppSettings(defaults: defaults))
        AppModel.shared = app
        let started = Date()
        // The screen as it is when Done is pressed, for words said after the last click.
        let closing = input.closing.flatMap { ImageProcessing.load(url: inDir.appending(path: $0)) }
        let doc = await app.capture.recordForTest(frames, trailing: input.trailing ?? "", closing: closing, app: input.app)

        var steps: [[String: Any]] = []
        for step in doc.guide.steps {
            steps.append([
                "caption": step.caption(.short),
                "image": step.imageFile,
                "full": step.caption(.full),
                "spoken": step.spoken,
                "marks": step.marks.map { m -> [String: Any] in
                    var d: [String: Any] = ["kind": "\(m.kind)", "at": [Double(m.start.x), Double(m.start.y), Double(m.end.x), Double(m.end.y)]]
                    if let c = m.color { d["color"] = c }
                    if let n = m.number { d["number"] = n }
                    return d
                },
                "blurs": step.blurs.map { [Double($0.minX), Double($0.minY), Double($0.width), Double($0.height)] },
            ])
        }
        let suggested = CaptionRules.suggestedTitle(spoken: doc.guide.steps.map(\.spoken), apps: doc.guide.steps.compactMap(\.app),
                                                    captions: doc.guide.steps.map { $0.caption(.short) })
        var out: [String: Any] = ["suggestedTitle": suggested, "steps": steps, "frames": frames.count, "seconds": Date().timeIntervalSince(started),
                                  "title": doc.guide.title, "tags": doc.guide.tags ?? [], "live": live]
        // The Markdown vault for this guide, as auto-save writes it, into record-out/vault.
        let vault = outDir.appending(path: "vault")
        let vaultFiles = MarkdownVault.files(app.exportInput(for: doc), related: ["Set Up Billing"])
        for file in vaultFiles {
            let url = vault.appending(path: file.path)
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? file.data.write(to: url)
        }
        out["vault"] = vaultFiles.map(\.path)
        out["markdown"] = vaultFiles.first.flatMap { String(data: $0.data, encoding: .utf8) } ?? ""
        // Search over the guide just made: a word from a step finds it, and says which step.
        let hits = GuideSearch.search("delete account", in: [doc.guide])
        out["search"] = hits.map { ["step": ($0.stepIndex ?? -1) + 1, "snippet": $0.snippet] as [String: Any] }
        // Item 12, the stale-guide check: step 1 against its own screen (still there) and against the settings page (gone).
        if let first = doc.guide.steps.first, let shot = doc.image(for: first) {
            let then = ShotTextReader.readNow(shot)
            if let target = GuideCheck.target(of: first, shotText: then) {
                let same = GuideCheck.check(label: target.label, at: target.at, in: then)
                let changed = frames.last.map { GuideCheck.check(label: target.label, at: target.at, in: ShotTextReader.readNow($0.image)) }
                out["check"] = ["label": target.label, "sameScreen": "\(same)", "otherScreen": "\(changed.map { "\($0)" } ?? "")"]
                if let changed { doc.setReview(GuideCheck.review(for: changed), for: first.id) }
            }
        }
        // An agent's report through a real skills folder: sync the guide, leave a note the way the connector
        // does, and let the agent link read it.
        let skills = FileManager.default.temporaryDirectory.appending(path: "RecordTestSkills-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: skills, withIntermediateDirectories: true)
        if (try? SkillSync.sync([app.exportInput(for: doc)], into: skills)) != nil, let name = SkillSync.manifest(in: skills).folders.first(where: { $0.value == doc.id })?.key {
            let reviews = skills.appending(path: AgentReview.folderName)
            try? FileManager.default.createDirectory(at: reviews, withIntermediateDirectories: true)
            let note = #"{"guide":"\#(name)","step":2,"note":"The Code button is now a dropdown."}"#
            try? Data(note.utf8).write(to: reviews.appending(path: "\(name)-2-1.json"))
            app.agentLink.readReviews(in: skills)
            out["agentReview"] = doc.guide.steps.count > 1 ? (doc.guide.steps[1].review?.note ?? "none") : "none"
            out["agentReviewFileRemoved"] = (try? FileManager.default.contentsOfDirectory(atPath: reviews.path))?.isEmpty ?? false
            out["skillChecks"] = SkillExporter.markdown(doc.guide).components(separatedBy: "\n").filter { $0.contains("Check first:") || $0.contains("Needs review:") }
        }
        // Smart framing, before and after: the same guide's pages with whole captures and with each step framed.
        out["framed"] = doc.guide.steps.map { $0.framing.map { [Double($0.minX), Double($0.minY), Double($0.width), Double($0.height)] } ?? [] }
        for (name, framed) in [("before", false), ("after", true)] {
            let input = ExportInput(guide: doc.guide, images: doc.imagesByIndex(), style: Styles.clean, footer: "", framed: framed)
            let pages = PDFExporter.pages(input, paper: .usLetter)
            out["\(name)Pages"] = pages.count
            for (k, page) in pages.prefix(4).enumerated() {
                if let img = PageImage.render(page, scale: 1, image: { input.exportImage($0) }, logo: nil), let png = ImageProcessing.pngData(img) {
                    try? png.write(to: outDir.appending(path: "\(name)-page-\(k + 1).png"))
                }
            }
        }
        out["needsReview"] = doc.guide.stepsNeedingReview.map { $0 + 1 }
        out["skipped"] = (doc.guide.skipped ?? []).map { $0.step.caption(.short) }
        do {
            let input = ExportInput(guide: doc.guide, images: doc.imagesByIndex(), style: Styles.clean, footer: "")
            let pdf = try PDFExporter.data(input, paper: .usLetter)
            try pdf.write(to: outDir.appending(path: "guide.pdf"))
            out["pdfBytes"] = pdf.count
            out["pass"] = !doc.guide.steps.isEmpty && pdf.count > 0
        } catch {
            out["pass"] = false
            out["reason"] = "export: \(error)"
        }
        return out
    }
}
