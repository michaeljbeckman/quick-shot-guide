import Foundation

/// How heard phrases become one text. The recogniser hands over each phrase it finishes after a pause; joined
/// with a bare space, "Go back to General" and "About to see the model" ran into one sentence.
public enum SpeechPhrases {
    /// Joins a finished phrase onto what came before: a full stop where the earlier one has no ending punctuation,
    /// so a pause is a sentence break.
    public static func join(_ before: String, _ phrase: String) -> String {
        let a = before.trimmingCharacters(in: .whitespacesAndNewlines), b = phrase.trimmingCharacters(in: .whitespacesAndNewlines)
        if a.isEmpty { return b }
        if b.isEmpty { return a }
        let ended = a.last.map { ".!?,;:".contains($0) } ?? true
        let next = b.first.map { $0.isLowercase && !ended ? b.prefix(1).uppercased() + b.dropFirst() : b } ?? b
        return a + (ended ? " " : ". ") + next
    }

    /// Whether a finished phrase is kept, from the recogniser's confidence in its words (0…1). Words it is very
    /// unsure of on average (far-off speech, a TV in the next room) are left out. No confidences: kept.
    /// A command ("Title this.", "Tip.", "Undo that.") is always kept: they are short, and short phrases are
    /// where the recogniser is least sure.
    public static func keep(confidences: [Double], threshold: Double = 0.3, text: String = "") -> Bool {
        guard !confidences.isEmpty, !isCommand(text) else { return true }
        return confidences.reduce(0, +) / Double(confidences.count) >= threshold
    }

    /// Whether a phrase opens with a command word (notes, markup, undo).
    public static func isCommand(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return false }
        return t.range(of: #"^(?:add a bullet|add bullet|bullet|next point|add a note|add a tip|add a warning|tip|warning|careful|important|title this|call this guide|tag this|tag it|undo|scratch that|delete that|never mind|circle|highlight|box|arrow|blur|underline|number)\b"#,
                       options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Words the recogniser mishears for common screen words, fixed only where the word after makes the meaning
    /// plain: "Never pays the password" → "Never paste the password", "pays the link" → "paste the link".
    public static func fixingMishearings(_ phrase: String) -> String {
        var t = phrase
        let objects = #"(?=\s+(?:the\s+|your\s+|a\s+|an\s+|any\s+|in\s+(?:the\s+|your\s+)?)?(?:passwords?|keys?|links?|urls?|codes?|tokens?|text|address(?:es)?|it\s+in|that\s+in))"#
        for (wrong, right) in [("pays", "paste"), ("paced", "pasted"), ("based", "pasted"), ("pace", "paste")] {
            t = t.replacingOccurrences(of: #"\b"# + wrong + #"\b"# + objects, with: right, options: [.regularExpression, .caseInsensitive])
        }
        // "We're just circling up on this", "circle up on the total", "I'm circling around Save": said as markup,
        // so it reads as the command ("circle this", "circle the total", "circle Save"), which the rest knows.
        t = t.replacingOccurrences(of: #"(?:\b(?:we're|we are|i'm|i am)\s+)?(?:\b(?:going ahead and|just)\s+)*\b(?:circling|circle)\s+(?:up\s+)?(?:on|around|round)\s+"#,
                                   with: "circle ", options: [.regularExpression, .caseInsensitive])
        t = t.replacingOccurrences(of: #"(?:\b(?:we're|we are|i'm|i am)\s+)?(?:\b(?:going ahead and|just)\s+)*\bcircling\s+(?=this\b|that\b|it\b|the\b)"#,
                                   with: "circle ", options: [.regularExpression, .caseInsensitive])
        return t
    }

    /// Near-misses the recogniser makes for a command word, fixed at the start of a phrase only, where a command
    /// is said: "Tim, the numbers…" → "Tip, the numbers…", "Tack this on boarding" → "Tag this onboarding",
    /// "Morning. Do not…" → "Warning. Do not…". A near-miss needs the punctuation (or "this") a command has, so
    /// "Tim will call you" and "Morning meetings start at nine" stay as said.
    public static func fixingCommandWord(_ phrase: String) -> String {
        var t = phrase.trimmingCharacters(in: .whitespacesAndNewlines)
        let rules: [(String, String)] = [
            (#"^(?:tim|tipp|tib|tick)(?=\s*[,.:])"#, "Tip"),
            (#"^(?:morning|warming|warnings)(?=\s*[,.:])"#, "Warning"),
            (#"^(?:tack|tax|tagged|tags|tad|tech)(?=\s+(?:this|it)\b)"#, "Tag"),
            (#"^(?:titled|titles|tidal|tightle)(?=\s+this\b)"#, "Title"),
            (#"^(?:at a|and a|add the|had a) bullet\b"#, "Add a bullet"),
        ]
        // "Title is MacHealthCheck." / "The title is Mac health check." said on its own: the title command. Only
        // a short phrase that is one sentence, and not a description ("The title is shown at the top").
        if let r = t.range(of: #"^(?:the\s+)?title\s+is\s+"#, options: [.regularExpression, .caseInsensitive]) {
            let rest = String(t[r.upperBound...])
            let words = rest.split(whereSeparator: { $0 == " " })
            let oneSentence = rest.trimmingCharacters(in: CharacterSet(charactersIn: ".!? ")).range(of: #"[.!?]\s"#, options: .regularExpression) == nil
            let describes = rest.range(of: #"^(?:shown|displayed|at|in|on|now|not|too|still|missing|wrong|right|correct|set|the|a|an|empty|blank|there|here|above|below|under|over|bold|highlighted|editable|required|optional|changed|updated|cut|long|short|hidden|visible|grey|gray|greyed|grayed|different|same|what|where|how|and|but|so)\b"#,
                                    options: [.regularExpression, .caseInsensitive]) != nil
            if !words.isEmpty, words.count <= 6, oneSentence, !describes {
                t.replaceSubrange(r, with: "Title this ")
                return t
            }
        }
        for (pattern, word) in rules {
            if let r = t.range(of: pattern, options: [.regularExpression, .caseInsensitive]) {
                t.replaceSubrange(r, with: word)
                break
            }
        }
        // A tag said as two words: "on boarding" is one tag.
        if t.range(of: #"^tag (?:this|it)\b"#, options: [.regularExpression, .caseInsensitive]) != nil {
            for (two, one) in [("on boarding", "onboarding"), ("check list", "checklist"), ("work flow", "workflow"),
                               ("set up", "setup"), ("log in", "login"), ("sign up", "signup"), ("pay roll", "payroll")] {
                t = t.replacingOccurrences(of: #"\b"# + two + #"\b"#, with: one, options: [.regularExpression, .caseInsensitive])
            }
        }
        return t
    }
}

/// Which heard words go with which click in Record. The recogniser hands over phrases; the one it is still
/// hearing (volatile) may be taken by a click before it is final, and its final wording can differ ("Title this
/// Mac" becomes "Title this. Mac health check."). Counting characters lost or repeated words when that happened,
/// or when a phrase was left out; this counts finished phrases, and the words of a phrase taken while volatile.
public struct HeardSplit: Equatable, Sendable {
    /// Finished phrases already used by earlier clicks.
    public var phrasesUsed = 0
    /// Words at the start of the next phrase already used (it was volatile when a click took it).
    public var wordsUsed = 0

    public init() {}

    /// The words for the next click. `phrases` holds every finished phrase in order ("" for one left out).
    public func pending(phrases: [String], volatile: String) -> String {
        let start = phrasesUsed <= phrases.count ? phrasesUsed : 0
        var parts = Array(phrases[start...])
        var live = volatile
        if wordsUsed > 0 {
            if !parts.isEmpty { parts[0] = Self.dropping(wordsUsed, from: parts[0]) }
            else { live = Self.dropping(wordsUsed, from: live) }
        }
        return (parts + [live]).reduce("") { SpeechPhrases.join($0, $1) }
    }

    /// The words for this click, and marks them used.
    public mutating func take(phrases: [String], volatile: String) -> String {
        let words = pending(phrases: phrases, volatile: volatile)
        phrasesUsed = phrases.count
        wordsUsed = volatile.split(whereSeparator: \.isWhitespace).count
        return words
    }

    static func dropping(_ n: Int, from text: String) -> String {
        let tokens = text.split(whereSeparator: \.isWhitespace)
        guard n < tokens.count else { return "" }
        var rest = tokens.dropFirst(n).joined(separator: " ")
        // What is left starts a sentence of its own.
        rest = rest.replacingOccurrences(of: #"^[.,;:!?\s]+"#, with: "", options: .regularExpression)
        if let f = rest.first, f.isLowercase { rest = f.uppercased() + rest.dropFirst() }
        return rest
    }
}
