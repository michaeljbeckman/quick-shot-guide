import Foundation

/// The kind of note box under a step.
public enum NoteKind: String, Codable, Sendable, CaseIterable {
    case tip
    case warning

    public var label: String {
        switch self {
        case .tip: "Tip"
        case .warning: "Warning"
        }
    }
}

/// One block of a step's text.
public enum TextBlock: Equatable, Sendable {
    case action(String)          // the step's instruction, shown bold
    case paragraph(String)       // more explanation
    case bullet(String)          // a sub-step
    case note(NoteKind, String)  // a Tip or Warning box
}

/// Smart step text: a plain-text format that dictation writes and people can type.
///
///     Click Export.
///     - Choose CSV.
///     - Pick a folder.
///     Tip: Hold Option to export everything.
///     Warning: This replaces the old file.
///
/// The first ordinary line is the action; lines starting "- ", "• " or "* " are bullets;
/// "Tip:" or "Note:" lines are tips; "Warning:", "Careful:" or "Important:" lines are warnings;
/// any other line is a paragraph. A caption with none of these is just its action, as before.
public enum StepText {
    static let bulletPrefixes = ["- ", "• ", "* ", "– "]
    static let tipPrefixes = ["tip:", "note:", "pro tip:"]
    static let warningPrefixes = ["warning:", "careful:", "important:", "caution:"]

    /// A step's text as a guide should show it: the instruction, any warning, and at most one note that
    /// helps (an instruction of its own, a condition, a tip worth keeping). Thinking aloud ("So, good.",
    /// "It seems like I'm on step one still"), narration and cut-off fragments are left out; they stay in
    /// what was said, word for word.
    public static func tidyNotes(_ text: String) -> String {
        let blocks = parse(text)
        guard blocks.count > 1 else { return text }
        var kept: [TextBlock] = []
        var extra = 0
        for b in blocks {
            switch b {
            case .action: kept.append(b)
            case .note(.warning, let t) where isUsefulNote(t, warning: true): kept.append(b)
            case .bullet(let t), .paragraph(let t), .note(.tip, let t):
                if extra == 0, isUsefulNote(t) { kept.append(b); extra += 1 }
            default: break
            }
        }
        return compose(kept)
    }

    /// A note worth showing: it tells the reader to do something, or when; not narration or a fragment.
    public static func isUsefulNote(_ t: String, warning: Bool = false) -> Bool {
        let s = t.trimmingCharacters(in: .whitespaces)
        let lower = " " + s.lowercased() + " "
        let words = s.split(separator: " ")
        guard words.count >= 2, words.count >= 3 || SpokenStructure.startsWithAction(s) else { return false }
        // Cut off mid-thought: no closing punctuation and a dangling last word.
        if let last = s.last, !".!?)".contains(last) {
            let dangling = ["the", "a", "and", "to", "so", "of", "i", "i'm", "going", "checking", "but", "or", "haven't", "with", "for"]
            if dangling.contains(String(words.last!).lowercased()) { return false }
        }
        let chatter = [" i'm ", " i've ", " i am ", " i was ", " i have ", " we're ", " we are ", " it seems ", " looks like ", " you'll notice ",
                       " kind of ", " gonna ", " so, ", " okay", " all right", " alright", " really ", " um ", " uh ", " you know",
                       " my ", " me ", " just ", " oops", " anyway"]
        if chatter.contains(where: { lower.contains($0) }) { return false }
        if warning { return true }
        let cues = [" if ", " when ", " before ", " after ", " unless ", " make sure ", " don't ", " do not ", " never ", " always ", " only "]
        return SpokenStructure.startsWithAction(s) || cues.contains(where: { lower.contains($0) })
    }

    public static func parse(_ text: String) -> [TextBlock] {
        var blocks: [TextBlock] = []
        var haveAction = false
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            if let b = bulletPrefixes.first(where: { line.hasPrefix($0) }) {
                let t = String(line.dropFirst(b.count)).trimmingCharacters(in: .whitespaces)
                if !t.isEmpty { blocks.append(.bullet(t)) }
                continue
            }
            let lower = line.lowercased()
            if let p = tipPrefixes.first(where: { lower.hasPrefix($0) }) {
                let t = String(line.dropFirst(p.count)).trimmingCharacters(in: .whitespaces)
                if !t.isEmpty { blocks.append(.note(.tip, t)) }
                continue
            }
            if let p = warningPrefixes.first(where: { lower.hasPrefix($0) }) {
                let t = String(line.dropFirst(p.count)).trimmingCharacters(in: .whitespaces)
                if !t.isEmpty { blocks.append(.note(.warning, t)) }
                continue
            }
            blocks.append(haveAction ? .paragraph(line) : .action(line))
            haveAction = true
        }
        return blocks
    }

    /// Writes blocks back in the text format.
    public static func compose(_ blocks: [TextBlock]) -> String {
        withoutRepeats(blocks).map { b in
            switch b {
            case .action(let t), .paragraph(let t): t
            case .bullet(let t): "- " + t
            case .note(let k, let t): "\(k.label): " + t
            }
        }.joined(separator: "\n")
    }

    public static func compose(action: String, bullets: [String] = [], tip: String = "", warning: String = "") -> String {
        var blocks: [TextBlock] = []
        var kept: [String] = []
        // The model sometimes says the same thing twice (as a bullet and a warning, or as a tip and a warning).
        // Each thing is said once: the first place it appears wins, except that a warning beats a tip.
        func fresh(_ s: String) -> Bool { !kept.contains { sameThing($0, s) } }
        let a = action.trimmingCharacters(in: .whitespacesAndNewlines)
        if !a.isEmpty { blocks.append(.action(a)); kept.append(a) }
        for b in bullets.map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }) where !b.isEmpty && fresh(b) {
            blocks.append(.bullet(b)); kept.append(b)
        }
        let t = tip.trimmingCharacters(in: .whitespacesAndNewlines), w = warning.trimmingCharacters(in: .whitespacesAndNewlines)
        let warn = !w.isEmpty && fresh(w)
        if !t.isEmpty, fresh(t), !(warn && sameThing(t, w)) { blocks.append(.note(.tip, t)) }
        if warn { blocks.append(.note(.warning, w)) }
        return compose(blocks)
    }

    /// Two lines say the same thing when nearly all the words of the shorter one are in the longer one.
    /// A line said twice in other words ("To describe what we expect here." … "To describe what you expected.")
    /// is kept once: the later saying. The action line always stays.
    static func withoutRepeats(_ blocks: [TextBlock]) -> [TextBlock] {
        func text(_ b: TextBlock) -> String? {
            switch b { case .action: nil; case .paragraph(let t), .bullet(let t), .note(_, let t): t }
        }
        return blocks.indices.filter { i in
            guard let t = text(blocks[i]) else { return true }
            return !blocks[(i + 1)...].contains { later in text(later).map { nearlySame(t, $0) } ?? false }
        }.map { blocks[$0] }
    }

    static func nearlySame(_ a: String, _ b: String) -> Bool {
        let filler: Set<String> = ["the", "and", "you", "your", "we", "our", "here", "there", "this", "that", "what", "to", "a", "an", "it", "is", "are", "be"]
        func words(_ s: String) -> Set<String> {
            Set(s.lowercased().split { !$0.isLetter && !$0.isNumber }.map { w -> String in
                var t = String(w)
                for suffix in ["ed", "ing", "es", "s"] where t.count > suffix.count + 3 && t.hasSuffix(suffix) { t.removeLast(suffix.count); break }
                return t
            }.filter { !filler.contains($0) })
        }
        let x = words(a), y = words(b)
        guard x.count >= 2, y.count >= 2 else { return false }
        return Double(x.intersection(y).count) / Double(x.union(y).count) >= 0.75
    }

    static func sameThing(_ a: String, _ b: String) -> Bool {
        func words(_ s: String) -> Set<String> {
            Set(s.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { $0.count > 2 })
        }
        let x = words(a), y = words(b)
        guard !x.isEmpty, !y.isEmpty else { return false }
        return Double(x.intersection(y).count) / Double(min(x.count, y.count)) >= 0.8
    }

    /// The text without formatting, for search, accessibility and the "add nothing" check.
    public static func plain(_ text: String) -> String {
        parse(text).map { b in
            switch b {
            case .action(let t), .paragraph(let t), .bullet(let t): t
            case .note(let k, let t): "\(k.label): \(t)"
            }
        }.joined(separator: " ")
    }

    /// The first action, or the whole text when it has none.
    public static func action(_ text: String) -> String {
        for b in parse(text) { if case .action(let t) = b { return t } }
        return plain(text)
    }

    // MARK: Rules (used when Apple Intelligence isn't available)

    static let warningCues = ["be careful", "careful", "don't ", "do not ", "never ", "watch out", "important", "otherwise"]
    static let tipCues = ["tip", "you can also", "by the way", "if you want", "optionally", "shortcut", "pro tip", "a quick way", "faster"]

    /// Structures a spoken caption without a model: filler words removed, the first action as the
    /// action line, further actions ("then …") as bullets, and warning or tip sentences as notes.
    public static func structure(_ spoken: String) -> String {
        let s = SpokenStructure.structure(spoken)
        return compose((s.action.isEmpty ? [] : [.action(s.action)]) + s.blocks)
    }

    public static func sentences(_ text: String) -> [String] {
        var out: [String] = []
        text.enumerateSubstrings(in: text.startIndex..., options: .bySentences) { s, _, _, _ in
            if let s = s?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty { out.append(s) }
        }
        return out.isEmpty ? [text] : out
    }

    /// "Click Export, then choose CSV, and then pick a folder." → three actions.
    static func splitActions(_ sentence: String) -> [String] {
        let marked = sentence.replacingOccurrences(of: #",?\s+(?:and\s+)?then\s+"#, with: "\u{1F}",
                                                   options: [.regularExpression, .caseInsensitive])
        let parts = marked.components(separatedBy: "\u{1F}")
        let cleaned = parts.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " ,.")) }.filter { !$0.isEmpty }
        guard cleaned.count > 1 else { return [sentence] }
        return cleaned.map { s in
            let cap = s.prefix(1).uppercased() + s.dropFirst()
            return cap.hasSuffix(".") || cap.hasSuffix("!") || cap.hasSuffix("?") ? cap : cap + "."
        }
    }
}
