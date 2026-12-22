import Foundation

/// Which click a person's words go with, and which of their words is the step itself. People talk while or
/// just before they click ("I'm clicking the Issues tab here", then the click), so those words arrive after
/// the click and would land on the next step. Words that name what an earlier click hit go back to it; words
/// that name this click's target, or say nothing about either, stay.
public enum SpokenAttribution {
    // MARK: Pieces

    /// Sentences, and clauses after a comma that start a new instruction ("open the Issues tab, start a new issue").
    public static func clauses(_ text: String) -> [String] {
        var out: [String] = []
        let sentences = text.components(separatedBy: "\n").flatMap {
            $0.replacingOccurrences(of: #"([.!?])\s+"#, with: "$1\u{1}", options: .regularExpression).components(separatedBy: "\u{1}")
        }
        for sentence in sentences where !sentence.trimmingCharacters(in: .whitespaces).isEmpty {
            var parts = sentence.components(separatedBy: ", ")
            var current = parts.removeFirst()
            for p in parts {
                if SpokenStructure.startsWithAction(p) {
                    out.append(current.trimmingCharacters(in: .whitespaces))
                    current = p
                } else {
                    current += ", " + p
                }
            }
            out.append(current.trimmingCharacters(in: .whitespaces))
        }
        return out.filter { !$0.isEmpty }
    }

    static let stopwords: Set<String> = ["the", "a", "an", "to", "of", "on", "in", "here", "there", "this", "that", "and", "or",
                                         "button", "tab", "box", "field", "link", "menu", "icon", "page", "click", "tap",
                                         "open", "select", "press", "choose", "go", "you", "your", "it", "now", "then"]

    static func tokens(_ s: String) -> [String] {
        s.lowercased().split { !$0.isLetter && !$0.isNumber }.map { w in
            var t = String(w)
            if t.count > 3, t.hasSuffix("es"), !t.hasSuffix("ses") { t.removeLast(2) }
            else if t.count > 3, t.hasSuffix("s"), !t.hasSuffix("ss") { t.removeLast() }
            return t
        }
    }

    /// How strongly words name a control: the longest run of the label's words said together, counting only
    /// words that mean something ("issues" for Issues, "new issue" for New issue). 0 when not named.
    public static func mention(_ words: String, label: String?) -> Int {
        guard let label, !label.isEmpty else { return 0 }
        let l = tokens(label), w = tokens(words)
        guard !l.isEmpty, !w.isEmpty else { return 0 }
        var best = 0
        for i in l.indices {
            for j in w.indices where w[j] == l[i] {
                var n = 0
                while i + n < l.count, j + n < w.count, l[i + n] == w[j + n] { n += 1 }
                let meaningful = l[i..<(i + n)].filter { !stopwords.contains($0) }.count
                best = max(best, meaningful)
            }
        }
        return best
    }

    // MARK: Which click

    /// Splits words heard after click N+1 between that click and the one before: the opening clauses that name
    /// the earlier click's target (more than this one's) go back to it, with any unclaimed clauses between them.
    public static func split(_ words: String, previousLabel: String?, currentLabel: String?) -> (previous: String, current: String) {
        let parts = clauses(words)
        guard !parts.isEmpty, previousLabel?.isEmpty == false else { return ("", words) }
        var lastPrevious = -1
        for (k, c) in parts.enumerated() {
            let p = mention(c, label: previousLabel), n = mention(c, label: currentLabel)
            if n > 0 && n >= p { break }
            if p > n { lastPrevious = k }
        }
        guard lastPrevious >= 0 else { return ("", words) }
        return (parts[...lastPrevious].joined(separator: " "), parts[(lastPrevious + 1)...].joined(separator: " "))
    }

    // MARK: The step itself

    /// "I'm clicking the Issues tab here", "when you click the title box", "we're going to open Settings": said
    /// about the click, as an instruction ("Click the Issues tab.", "Click the title box.").
    public static func instruction(fromNarration clause: String) -> String? {
        let c = clause.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ".,;!?")))
        let pattern = #"^(?:(?:and\s+)?(?:now|so|then|next)[,\s]+)*(?:(?:when|once|after|if)\s+)?(?:i'm|i am|we're|we are|you're|you are|i|we|you)\s+(?:(?:going to|gonna|just|now|want to|need to|have to|can)\s+)*(click|clicking|tap|tapping|open|opening|select|selecting|choose|choosing|press|pressing|go to|going to)\s+(.+?)(?:\s+(?:here|now|first|next))?$"#
        guard let re = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let m = re.firstMatch(in: c, range: NSRange(c.startIndex..., in: c)),
              let vr = Range(m.range(at: 1), in: c), let or = Range(m.range(at: 2), in: c) else { return nil }
        var verb = c[vr].lowercased()
        if verb.hasSuffix("ing") { verb = String(verb.dropLast(3)); if verb == "tapp" { verb = "tap" }; if verb == "choos" { verb = "choose" } }
        if verb == "go" || verb == "go to" { verb = "go to" }
        let object = String(c[or])
        guard !object.isEmpty else { return nil }
        return verb.prefix(1).uppercased() + verb.dropFirst() + " " + object + "."
    }

    /// The words with the instruction for this click first: the first clause that says what to do with the
    /// clicked control ("open the issues tab"), or the narration of it ("I'm clicking the Issues tab"); other
    /// narrations of the same click go. Nil when nothing said names the click as an instruction.
    /// With no label (nothing readable at the click), any narration of a click leads ("when you click the title
    /// box" → "Click the title box.").
    public static func leadingAction(_ words: String, label: String?) -> String? {
        let unlabelled = label?.isEmpty ?? true
        guard unlabelled || mention(words, label: label) > 0 else { return nil }
        var parts = clauses(words)
        let named = unlabelled ? parts.indices.filter { instruction(fromNarration: parts[$0]) != nil }
                               : parts.indices.filter { mention(parts[$0], label: label) > 0 }
        guard !named.isEmpty else { return nil }
        let action = named.first { SpokenStructure.startsWithAction(parts[$0]) }
        let narrated = named.first { instruction(fromNarration: parts[$0]) != nil }
        // The control's name alone ("Create."): click it.
        let bare = named.first { i in
            let w = tokens(parts[i]), l = Set(tokens(label ?? ""))
            return !w.isEmpty && w.allSatisfy { l.contains($0) }
        }
        guard let lead = action ?? narrated ?? bare else { return nil }
        var first: String
        if lead == action { first = parts[lead] }
        else if lead == narrated { first = instruction(fromNarration: parts[lead])! }
        else { first = "Click " + parts[lead].trimmingCharacters(in: CharacterSet(charactersIn: ".!? ")) }
        first = first.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ",;")))
        if let f = first.first, f.isLowercase { first = f.uppercased() + first.dropFirst() }
        if let l = first.last, !".!?".contains(l) { first += "." }
        // Narrations of the same click are said twice over; they go.
        let drop = Set(named.filter { $0 != lead && instruction(fromNarration: parts[$0]) != nil })
        parts = parts.indices.filter { $0 != lead && !drop.contains($0) }.map { parts[$0] }
        return ([first] + parts).joined(separator: " ")
    }

    // MARK: A title said as a sentence

    /// "This is how you open an issue." said once in a recording with no title command: the guide's title
    /// ("How to open an issue"), and the sentence it came from. Short sentences only (seven words or fewer).
    public static func howToTitle(in spoken: [String]) -> (title: String, step: Int, sentence: String)? {
        var found: [(String, Int, String)] = []
        for (i, s) in spoken.enumerated() {
            for sentence in StepText.sentences(s) {
                let t = sentence.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ".!?")))
                guard let r = t.range(of: #"^(?:so\s+|and\s+)?this is how (?:you |to |we )"#, options: [.regularExpression, .caseInsensitive]) else { continue }
                let rest = String(t[r.upperBound...])
                guard rest.split(separator: " ").count <= 6, !rest.isEmpty else { continue }
                found.append(("How to " + rest, i, sentence))
            }
        }
        guard found.count == 1, let f = found.first else { return nil }
        return (f.0, f.1, f.2)
    }
}
