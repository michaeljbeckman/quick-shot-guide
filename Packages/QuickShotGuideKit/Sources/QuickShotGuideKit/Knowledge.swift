import Foundation
import CoreGraphics

// MARK: Tags

public enum Tags {
    /// "  Finance " → "finance"; "#Taxes" → "taxes". Empty when nothing is left.
    public static func normalize(_ tag: String) -> String {
        tag.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "#,.;")))
            .lowercased()
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
    }

    /// Adds tags, normalised, without repeats, keeping the order they came in.
    public static func adding(_ new: [String], to existing: [String]?) -> [String] {
        var out = existing ?? []
        for t in new.map(normalize) where !t.isEmpty && !out.contains(t) { out.append(t) }
        return out
    }

    /// Tags suggested for a guide: the apps its steps were captured in, not already used. Only when no step
    /// knows its app (older guides, drag guides) the app the guide was started in: Record started from Finder
    /// and done in Chrome suggests "google chrome", not "finder".
    public static func suggested(for guide: Guide, stepApps: [String] = []) -> [String] {
        let have = Set(guide.tags ?? [])
        var out: [String] = []
        let known = stepApps + guide.steps.compactMap(\.app)
        for a in known.isEmpty ? [guide.appName].compactMap({ $0 }) : known {
            let t = normalize(a)
            if !t.isEmpty, !have.contains(t), !out.contains(t) { out.append(t) }
        }
        return out
    }

    /// Every tag in the library with how many guides carry it, most used first.
    public static func counts(_ guides: [Guide]) -> [(tag: String, count: Int)] {
        var n: [String: Int] = [:]
        for g in guides { for t in Set(g.tags ?? []) { n[t, default: 0] += 1 } }
        return n.map { ($0.key, $0.value) }.sorted { ($0.count, $1.tag) > ($1.count, $0.tag) }
    }
}

// MARK: Links

public enum WikiLinks {
    /// "See [[Send a Weekly Invoice]] first" → ["Send a Weekly Invoice"]. "[[Title|shown]]" gives "Title".
    public static func titles(in text: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: #"\[\[([^\[\]\|\n]{1,120})(?:\|[^\[\]\n]*)?\]\]"#) else { return [] }
        let ns = text as NSString
        var out: [String] = []
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let t = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
            if !t.isEmpty, !out.contains(where: { $0.caseInsensitiveCompare(t) == .orderedSame }) { out.append(t) }
        }
        return out
    }

    /// The guide with this title (case and spacing don't matter); nil when there is none.
    public static func resolve(_ title: String, in guides: [Guide]) -> Guide? {
        let want = key(title)
        return guides.first { key($0.displayTitle) == want }
    }

    static func key(_ s: String) -> String {
        s.lowercased().components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
    }
}

public enum Knowledge {
    /// All the words of a guide's steps: every caption form and what was said.
    public static func stepTexts(_ step: Step) -> [String] {
        [step.edited, step.full, step.short, step.spoken].compactMap { $0 }.filter { !$0.isEmpty }
    }

    /// The guides this one links to: its own links, then "[[Title]]" links in its steps that name a guide.
    public static func links(of guide: Guide, in all: [Guide]) -> [UUID] {
        var out: [UUID] = []
        for id in guide.links ?? [] where id != guide.id && !out.contains(id) && all.contains(where: { $0.id == id }) { out.append(id) }
        for step in guide.steps {
            for title in Set(stepTexts(step).flatMap(WikiLinks.titles)).sorted() {
                if let g = WikiLinks.resolve(title, in: all), g.id != guide.id, !out.contains(g.id) { out.append(g.id) }
            }
        }
        return out
    }

    /// The guides that link here, newest first.
    public static func backlinks(to id: UUID, in all: [Guide]) -> [UUID] {
        all.filter { $0.id != id && links(of: $0, in: all).contains(id) }
            .sorted { $0.updatedAt > $1.updatedAt }
            .map(\.id)
    }
}

// MARK: Search

public enum GuideSearch {
    public struct Hit: Equatable, Sendable {
        public var guideID: UUID
        public var score: Double
        /// The step whose words matched best, if a step matched.
        public var stepIndex: Int?
        /// The matching words to show under the title.
        public var snippet: String
    }

    static func words(_ s: String) -> [String] {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
    }

    /// Guides matching every word of `query` somewhere (a word matches the start of a word: "invo" finds
    /// "invoice"), ranked: title, then tags, then app, then step text, then what was said; newer breaks ties.
    public static func search(_ query: String, in guides: [Guide]) -> [Hit] {
        let terms = words(query)
        guard !terms.isEmpty else { return [] }
        var hits: [Hit] = []
        for g in guides {
            let title = words(g.displayTitle)
            let tags = (g.tags ?? []).flatMap(words)
            let app = words(g.appName ?? "")
            let steps = g.steps.map { s in (caption: words([s.edited, s.full, s.short].compactMap { $0 }.joined(separator: " ")), spoken: words(s.spoken)) }
            var score = 0.0
            var bestStep: (Int, Double)?
            var allFound = true
            for t in terms {
                func has(_ ws: [String]) -> Bool { ws.contains { $0.hasPrefix(t) } }
                var found = false
                if has(title) { score += 5; found = true }
                if has(tags) { score += 4; found = true }
                if has(app) { score += 3; found = true }
                for (i, s) in steps.enumerated() {
                    let w = (has(s.caption) ? 2.0 : 0) + (has(s.spoken) ? 1.0 : 0)
                    if w > 0 {
                        found = true
                        let total = w + (bestStep?.0 == i ? bestStep!.1 : 0)
                        if bestStep == nil || total > bestStep!.1 { bestStep = (i, total) }
                    }
                }
                if let b = bestStep { score += min(b.1, 2) }
                if !found { allFound = false; break }
            }
            guard allFound, score > 0 else { continue }
            let snippet = bestStep.map { i in
                let s = g.steps[i.0]
                return StepText.action(s.caption(.full).isEmpty ? s.spoken : s.caption(.full))
            } ?? (g.tags ?? []).joined(separator: ", ")
            hits.append(Hit(guideID: g.id, score: score, stepIndex: bestStep?.0, snippet: snippet))
        }
        let updated = Dictionary(uniqueKeysWithValues: guides.map { ($0.id, $0.updatedAt) })
        return hits.sorted { ($0.score, updated[$0.guideID] ?? .distantPast) > ($1.score, updated[$1.guideID] ?? .distantPast) }
    }
}

// MARK: Markdown vault

/// One Markdown file per guide, for a folder that opens directly in Obsidian: front matter (title, app, tags,
/// date), the steps with their screenshots (blurs burned in, markup drawn; never the originals) in a folder
/// beside the file, and the related guides as wiki links.
public enum MarkdownVault {
    /// A file name from a title: what a file system and Obsidian both accept.
    public static func fileName(for title: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\\\:*?\"<>|#^[]").union(.newlines).union(.controlCharacters)
        let cleaned = title.components(separatedBy: bad).joined(separator: " ")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ".")))
        let name = cleaned.isEmpty ? CaptionRules.untitled : cleaned
        return String(name.prefix(100))
    }

    /// The Markdown for one guide. `related` are the titles of guides it links to and that link to it.
    public static func markdown(_ guide: Guide, related: [String], imagePaths: [Int: String], name: String) -> String {
        var lines = ["---", "title: \(SkillExporter.yamlQuoted(guide.displayTitle))"]
        if let app = guide.appName, !app.isEmpty { lines.append("app: \(SkillExporter.yamlQuoted(app))") }
        let tags = guide.tags ?? []
        lines.append(tags.isEmpty ? "tags: []" : "tags:\n" + tags.map { "  - \(SkillExporter.yamlQuoted($0))" }.joined(separator: "\n"))
        lines.append("date: \(SkillExporter.day(guide.createdAt))")
        lines.append("updated: \(SkillExporter.day(guide.updatedAt))")
        lines.append("quickshotguide: \(guide.id.uuidString)")
        lines.append("---")
        lines.append("")
        lines.append("# \(guide.displayTitle)")
        for (i, step) in guide.steps.enumerated() {
            lines.append("")
            var first = true
            for block in StepText.parse(step.caption(.full)) {
                switch block {
                case .action(let t):
                    lines.append(first ? "## \(i + 1). \(t)" : t)
                    first = false
                case .paragraph(let t): lines.append(t)
                case .bullet(let t): lines.append("- \(t)")
                case .note(let kind, let t):
                    lines.append("")
                    lines.append("> [!\(kind == .tip ? "tip" : "warning")]")
                    lines.append("> \(t)")
                }
            }
            if first { lines.append("## \(i + 1).") }
            if let path = imagePaths[i] {
                lines.append("")
                lines.append("![Step \(i + 1)](<\(path)>)")
            }
        }
        if !related.isEmpty {
            lines.append("")
            lines.append("## Related")
            for t in related { lines.append("- [[\(fileName(for: t))]]") }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// The guide's .md and its screenshots, paths relative to the vault folder.
    public static func files(_ input: ExportInput, related: [String], name: String? = nil) -> [SkillExporter.File] {
        let base = name ?? fileName(for: input.guide.displayTitle)
        let folder = "\(base) images"
        var paths: [Int: String] = [:]
        var images: [SkillExporter.File] = []
        for (i, step) in input.guide.steps.enumerated() {
            guard let original = input.images[i] else { continue }
            // Blurs burned in and markup drawn: the original screenshot never leaves the library.
            let drawn = AnnotatedImage.render(original, step: step, style: input.style)
            guard let png = ImageProcessing.pngData(drawn) else { continue }
            let file = "\(folder)/step-" + (i + 1 < 10 ? "0" : "") + "\(i + 1).png"
            paths[i] = file
            images.append(SkillExporter.File(path: file, data: png))
        }
        let text = markdown(input.guide, related: related, imagePaths: paths, name: base)
        return [SkillExporter.File(path: "\(base).md", data: Data(text.utf8))] + images
    }
}
