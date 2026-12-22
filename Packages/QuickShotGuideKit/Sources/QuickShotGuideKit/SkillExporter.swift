import Foundation
import CoreGraphics

/// Writes a guide as an Agent Skill: a folder holding `SKILL.md` and the step screenshots.
/// It is the same guide a person reads, in the form an agent loads.
/// Format: https://agentskills.io/specification (name and description in YAML frontmatter, Markdown body).
public enum SkillExporter {
    public struct Options: Sendable {
        /// Which caption each step uses. Full captions keep bullets, tips and warnings.
        public var captionMode: CaptionMode
        /// Screenshots, with blurs burned in and markup drawn, under `assets/`.
        public var includeImages: Bool
        /// The words said while capturing, under each step. Off by default: they are unedited.
        public var includeSpoken: Bool

        public init(captionMode: CaptionMode = .full, includeImages: Bool = true, includeSpoken: Bool = false) {
            self.captionMode = captionMode
            self.includeImages = includeImages
            self.includeSpoken = includeSpoken
        }
    }

    public struct File: Sendable, Equatable {
        public var path: String
        public var data: Data
    }

    public static let maxNameLength = 64
    public static let maxDescriptionLength = 1024
    static let untitledName = "untitled-guide"

    /// The skill's name and folder: lowercase letters, digits and single hyphens, 1 to 64 characters.
    public static func name(for title: String) -> String {
        let folded = title.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive],
                                   locale: Locale(identifier: "en_US_POSIX")).lowercased()
        var out = ""
        var needsHyphen = false
        for u in folded.unicodeScalars {
            if u == "'" || u == "\u{2019}" { continue }
            let isLetter = u.value >= 97 && u.value <= 122
            let isDigit = u.value >= 48 && u.value <= 57
            if isLetter || isDigit {
                if needsHyphen && !out.isEmpty { out.append("-") }
                out.unicodeScalars.append(u)
                needsHyphen = false
            } else {
                needsHyphen = true
            }
        }
        if out.count > maxNameLength {
            out = String(out.prefix(maxNameLength))
            while out.hasSuffix("-") { out.removeLast() }
        }
        return out.isEmpty ? untitledName : out
    }

    /// The app the guide is about: its own, else the one most of its steps were shot in.
    static func appName(_ guide: Guide) -> String? {
        if let a = guide.appName.map(oneLine), !a.isEmpty { return a }
        var counts: [String: Int] = [:]
        for step in guide.steps {
            if let a = step.app.map(oneLine), !a.isEmpty { counts[a, default: 0] += 1 }
        }
        return counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.first?.key
    }

    /// What the skill does and when to use it, on one line, 1024 characters at most.
    public static func description(for guide: Guide) -> String {
        let count = guide.steps.count == 1 ? "1 step" : "\(guide.steps.count) steps"
        let place = appName(guide).map { " in \($0)" } ?? ""
        let text = "\(oneLine(guide.displayTitle)): \(count)\(place), captured from real screenshots with Quick Shot Guide. "
            + "Use when asked to do this task, or to explain how it is done here."
        return String(text.prefix(maxDescriptionLength))
    }

    /// The whole `SKILL.md`. `imageNames` maps a step's index to its screenshot's path inside the skill folder.
    public static func markdown(_ guide: Guide, options: Options = Options(), imageNames: [Int: String] = [:], name: String? = nil,
                                words: [Int: [MarkWords.Word]] = [:]) -> String {
        let title = oneLine(guide.displayTitle)
        let apps = Set(guide.steps.compactMap { $0.app.map(oneLine) }.filter { !$0.isEmpty })
        var lines: [String] = [
            "---",
            "name: \(name ?? Self.name(for: guide.displayTitle))",
            "description: \(yamlQuoted(description(for: guide)))",
            "---",
            "",
            "# \(title)",
            "",
            "Follow the steps in order. Each step says what to do. The screenshots show the screen when the guide was captured, "
                + "so go by what a step is for, not by where things were.",
            "",
            "If the screen does not match a step, or a step would send, pay for, delete or change something these steps do not cover, stop and ask.",
            "",
        ]

        var rules: [String] = []
        var stepLines: [String] = []
        for (i, step) in guide.steps.enumerated() {
            var action = ""
            var details: [String] = []
            for block in StepText.parse(step.caption(options.captionMode)) {
                switch block {
                case .action(let t): action = t
                case .paragraph(let t): details.append(t)
                case .bullet(let t): details.append("- \(t)")
                case .note(.tip, let t): details.append("- Tip: \(t)")
                case .note(.warning, let t):
                    details.append("- Rule: \(t)")
                    rules.append("Step \(i + 1): \(t)")
                }
            }
            if action.isEmpty { action = "Do what the screenshot shows." }
            stepLines.append("\(i + 1). \(action)")
            for d in details { stepLines.append("   \(d)") }
            if apps.count > 1, let app = step.app.map(oneLine), !app.isEmpty { stepLines.append("   - App: \(app)") }
            let marks = step.marks.map { describe($0, words: words[i] ?? []) }
            if !marks.isEmpty { stepLines.append("   - Marked on the screenshot: \(marks.joined(separator: "; ")).") }
            // What to look for before doing the step, so an agent can check with its own eyes.
            let named = SpokenMarkup.namedThings(in: action).first?.first
            if let verify = GuideCheck.whatToVerify(step, label: named, app: step.app ?? guide.appName) {
                stepLines.append("   - Check first: \(verify).")
            }
            if let review = step.review { stepLines.append("   - Needs review: \(oneLine(review.note))") }
            if let file = imageNames[i] { stepLines.append("   - Screenshot: \(file)") }
            if options.includeSpoken {
                let said = oneLine(step.spoken)
                if !said.isEmpty && said != oneLine(action) { stepLines.append("   - Said while capturing: \"\(said)\"") }
            }
        }

        if !rules.isEmpty {
            lines += ["## Rules", ""]
            lines += rules.map { "- \($0)" }
            lines.append("")
        }
        lines += ["## Steps", ""]
        lines += stepLines
        lines.append("")

        var about = ["- Captured: \(day(guide.createdAt))"]
        if day(guide.updatedAt) != day(guide.createdAt) { about.append("- Last changed: \(day(guide.updatedAt))") }
        if let app = appName(guide) { about.append("- App: \(app)") }
        if let tags = guide.tags, !tags.isEmpty { about.append("- Tags: \(tags.joined(separator: ", "))") }
        about.append("- Made with Quick Shot Guide from one person's screenshots and words.")
        lines += ["## About this guide", ""]
        lines += about
        return lines.joined(separator: "\n") + "\n"
    }

    /// Every file of the skill, `SKILL.md` first, each path starting with the skill's folder.
    /// `name` replaces the name made from the title (two guides with one title need different folders).
    public static func files(_ input: ExportInput, options: Options = Options(), name: String? = nil) -> [File] {
        let folder = name ?? Self.name(for: input.guide.displayTitle)
        var imageNames: [Int: String] = [:]
        var images: [File] = []
        var words: [Int: [MarkWords.Word]] = [:]
        for (i, step) in input.guide.steps.enumerated() where !step.marks.isEmpty {
            if let original = input.images[i] { words[i] = MarkWords.read(original, hiding: step.blurs) }
        }
        if options.includeImages {
            for (i, step) in input.guide.steps.enumerated() {
                guard let original = input.images[i] else { continue }
                let drawn = AnnotatedImage.render(original, step: step, style: input.style)
                guard let png = ImageProcessing.pngData(drawn) else { continue }
                let file = "assets/step-" + (i + 1 < 10 ? "0" : "") + "\(i + 1).png"
                imageNames[i] = file
                images.append(File(path: "\(folder)/\(file)", data: png))
            }
        }
        let text = markdown(input.guide, options: options, imageNames: imageNames, name: folder, words: words)
        return [File(path: "\(folder)/SKILL.md", data: Data(text.utf8))] + images
    }

    /// The skill as one zip, ready to share or install.
    public static func zip(_ input: ExportInput, options: Options = Options()) -> Data {
        var writer = ZipWriter(date: input.date)
        for file in files(input, options: options) { writer.add(file.path, file.data) }
        return writer.finish()
    }

    /// Writes the skill's folder inside `directory` and returns the folder.
    @discardableResult
    public static func write(_ input: ExportInput, options: Options = Options(), into directory: URL) throws -> URL {
        let all = files(input, options: options)
        for file in all {
            let url = directory.appending(path: file.path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try file.data.write(to: url, options: .atomic)
        }
        return directory.appending(path: name(for: input.guide.displayTitle))
    }

    // MARK: Words

    static func oneLine(_ text: String) -> String {
        text.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
    }

    static func yamlQuoted(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    static func day(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    /// Where a point sits on the screenshot, in words, so the hint survives without the picture.
    static func region(_ p: CGPoint) -> String {
        let column = p.x < 1.0 / 3 ? "left" : (p.x > 2.0 / 3 ? "right" : "")
        let row = p.y < 1.0 / 3 ? "top" : (p.y > 2.0 / 3 ? "bottom" : "")
        if row.isEmpty && column.isEmpty { return "the middle" }
        if row.isEmpty { return "the \(column) side" }
        if column.isEmpty { return "the \(row)" }
        return "the \(row) \(column)"
    }

    /// A mark in words: what it points at when the screenshot has words there, else where it sits.
    static func describe(_ mark: Mark, words: [MarkWords.Word] = []) -> String {
        let area = CGRect(x: min(mark.start.x, mark.end.x), y: min(mark.start.y, mark.end.y),
                          width: abs(mark.end.x - mark.start.x), height: abs(mark.end.y - mark.start.y))
        let quoted = { (texts: [String]) in texts.map { "\"\($0.count > 90 ? String($0.prefix(88)) + "…" : $0)\"" }.joined(separator: ", ") }
        let inside = MarkWords.inside(area, words)
        switch mark.kind {
        case .box where !inside.isEmpty: return "a box around \(quoted(inside))"
        case .circle where !inside.isEmpty: return "a circle around \(quoted(inside))"
        case .highlight where !inside.isEmpty: return "a highlight over \(quoted(inside))"
        case .spotlight where !inside.isEmpty: return "a spotlight on \(quoted(inside))"
        case .arrow:
            if let w = MarkWords.at(mark.end, words) { return "an arrow pointing at \"\(w)\"" }
        case .click:
            if let w = MarkWords.at(mark.start, words) { return "a click marker on \"\(w)\"" }
        case .number:
            if let w = MarkWords.at(mark.start, words) { return "number \(mark.number ?? 1) on \"\(w)\"" }
        default: break
        }
        let center = CGPoint(x: (mark.start.x + mark.end.x) / 2, y: (mark.start.y + mark.end.y) / 2)
        switch mark.kind {
        case .arrow: return "an arrow pointing at \(region(mark.end))"
        case .box: return "a box around \(region(center))"
        case .circle: return "a circle around \(region(center))"
        case .highlight: return "a highlight over \(region(center))"
        case .spotlight: return "a spotlight on \(region(center))"
        case .click: return "a click marker at \(region(mark.start))"
        case .number: return "number \(mark.number ?? 1) at \(region(mark.start))"
        case .text:
            let words = oneLine(mark.text ?? "")
            return words.isEmpty ? "a label at \(region(mark.start))" : "the label \"\(words)\" at \(region(mark.start))"
        }
    }
}
