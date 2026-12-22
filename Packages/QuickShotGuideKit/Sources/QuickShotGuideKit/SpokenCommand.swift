import Foundation

/// Spoken commands while recording: "undo that", "scratch that", "delete that step", "delete that", "never mind".
/// They are never kept as caption words.
public enum SpokenCommand: Equatable, Sendable {
    /// Take back the last thing: the markup said just before, or else the previous step.
    case undoLast
    /// Remove the previous step, whatever markup it has ("delete that step").
    case deleteLastStep

    public struct Parsed: Equatable, Sendable {
        /// What is left to use as the step's words (markup and caption), commands and what they took back removed.
        public var rest: String
        /// Commands that reach back before these words: to the previous step, or its markup. In the order said.
        public var commands: [SpokenCommand]
    }

    static let undoPhrases = "undo that|undo|scratch that|delete that|never mind|nevermind|forget that"
    static let stepPhrases = "delete that step|delete the last step|delete the previous step|remove that step|remove the last step"

    static func command(_ clause: String) -> SpokenCommand? {
        let s = clause.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".,;:!?")))
            .replacingOccurrences(of: "’", with: "'")
        if SpokenMarkup.groups("^(?:(?:oh|oops|no|okay|ok|wait|um|uh)\\s+)*(?:\(stepPhrases))(?:\\s+please)?$", s) != nil { return .deleteLastStep }
        if SpokenMarkup.groups("^(?:(?:oh|oops|no|okay|ok|wait|um|uh)\\s+)*(?:\(undoPhrases))(?:\\s+please)?$", s) != nil { return .undoLast }
        return nil
    }

    /// Splits what was said for one step into the words to keep and the commands that reach back further.
    /// "Circle Save in red, undo that, box it" keeps "box it": the undo takes back the circle said just before.
    /// "Scratch that" with nothing before it reaches back to the previous step.
    public static func parse(_ spoken: String) -> Parsed {
        var kept: [(lead: String, body: String)] = []
        var commands: [SpokenCommand] = []
        for piece in SpokenMarkup.clauses(spoken) {
            // "Oops," "wait," "no," on their own are only filler.
            let bare = piece.body.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".,;:!?")))
            if SpokenMarkup.groups("^(?:(?:oh|oops|no|okay|ok|wait|um|uh|hmm)\\s*)+$", bare) != nil { continue }
            guard let command = command(piece.body) else { kept.append(piece); continue }
            if command == .undoLast, !kept.isEmpty {
                kept.removeLast()   // the words said just before: markup or a caption, taken back
            } else if command == .deleteLastStep, !kept.isEmpty {
                // "Click Save, delete that step": the words so far went with the step being deleted.
                kept.removeAll()
                commands.append(command)
            } else {
                commands.append(command)
            }
        }
        return Parsed(rest: SpokenMarkup.rebuild(kept), commands: commands)
    }

    /// Whether these words are only a command, with nothing to keep.
    public static func isOnlyCommand(_ spoken: String) -> Bool {
        let p = parse(spoken)
        return !p.commands.isEmpty && p.rest.isEmpty
    }
}

// MARK: Spoken notes: bullets, tips, warnings, a title, tags

extension SpokenCommand {
    /// What note commands said for one step leave behind.
    public struct Notes: Equatable, Sendable {
        /// The words left for markup and the caption.
        public var rest: String
        /// Bullets, tips and warnings, in the order said, for the step's full text.
        public var blocks: [TextBlock]
        /// "Title this …": the guide's title.
        public var title: String?
        /// "Tag this …": tags for the guide.
        public var tags: [String]
        /// The words each block, the title and the tags came from, exactly as said (command word included):
        /// what is undone or kept as words.
        public var blockSources: [String] = []
        public var titleSource: String?
        public var tagsSource: String?
        public var isEmpty: Bool { blocks.isEmpty && title == nil && tags.isEmpty }
    }

    enum NoteCommand { case bullet, tip, warning, title, tag }

    /// "add a bullet …", "bullet …", "next point …" → a bullet; "note: …", "tip …" → a Tip; "warning …", "careful …",
    /// "important …" → a Warning; "title this …" → the guide's title; "tag this …" → tags. Each runs to the end of
    /// its sentence. Only at the start of what was said or of a sentence or clause. "Warning here" and "tip on Save"
    /// stay markup; "Note the order number" stays a caption (a note needs "note:", "note," or "note that").
    /// "Undo that" straight after a note drops it.
    public static func notes(_ spoken: String) -> Notes {
        let starts = #"(?:add a bullet point|add bullet point|add another bullet(?: point)?|next bullet(?: point)?|add a bullet|add bullet|bullet point|bullet|next point|add a note|add a tip|add a warning|note(?=\s*[:,]|\s+that\b)|tip|warning|careful|important|title this(?: guide)?(?: as)?|call this guide|tag this(?: guide)?(?: as| with)?|tag it(?: as| with)?)"#
        let pattern = #"(^|[.!?]\s+|[,;]\s*|\band then\s+|\bthen\s+|\band\s+(?=add\b|next bullet\b))"# + starts + #"\b[\s:,]*"#
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return Notes(rest: spoken, blocks: [], title: nil, tags: [])
        }
        let ns = spoken as NSString
        let matches = re.matches(in: spoken, range: NSRange(location: 0, length: ns.length))
        var rest = ""
        var blocks: [TextBlock] = []
        var title: String?
        var tags: [String] = []
        var blockSources: [String] = []
        var titleSource: String?
        var tagsSource: String?
        var at = 0
        var skipUntil = 0
        for (i, m) in matches.enumerated() {
            let keywordRange = m.range(at: 0)
            var lead = m.range(at: 1)
            // The lead (". " before the word) may already have been taken with the note before it.
            guard lead.location + lead.length >= skipUntil else { continue }
            if lead.location < skipUntil { lead = NSRange(location: skipUntil, length: lead.location + lead.length - skipUntil) }
            let word = ns.substring(with: keywordRange).dropFirst(m.range(at: 1).length).lowercased()
                .trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ":,")))
            let command: NoteCommand
            if word.hasPrefix("title") || word.hasPrefix("call this") { command = .title }
            else if word.hasPrefix("tag") { command = .tag }
            else if word.contains("bullet") || word.hasPrefix("next point") { command = .bullet }
            else if word.contains("warning") || word.hasPrefix("careful") || word.hasPrefix("important") { command = .warning }
            else { command = .tip }
            // The note's words: to the end of the sentence, or to the next note command.
            let bodyStart = keywordRange.location + keywordRange.length
            var bodyEnd = ns.length
            if let end = spoken.range(of: #"[.!?](\s|$)"#, options: .regularExpression,
                                      range: Range(NSRange(location: bodyStart, length: ns.length - bodyStart), in: spoken)!) {
                bodyEnd = NSRange(end, in: spoken).location
            }
            if i + 1 < matches.count { bodyEnd = min(bodyEnd, matches[i + 1].range.location) }
            var body = ns.substring(with: NSRange(location: bodyStart, length: max(0, bodyEnd - bodyStart)))
                .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",;:")))
            // The recogniser often ends the sentence after the command ("Add a bullet. Check the resolution."):
            // the next sentence is the note's words.
            if body.isEmpty, bodyEnd < ns.length {
                let after = bodyEnd + 1
                if after < ns.length {
                    var nextEnd = ns.length
                    if let end = spoken.range(of: #"[.!?](\s|$)"#, options: .regularExpression,
                                              range: Range(NSRange(location: after, length: ns.length - after), in: spoken)!) {
                        nextEnd = NSRange(end, in: spoken).location
                    }
                    if i + 1 < matches.count { nextEnd = min(nextEnd, matches[i + 1].range.location) }
                    let next = ns.substring(with: NSRange(location: after, length: max(0, nextEnd - after)))
                        .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",;:")))
                    // Only when the next sentence is not itself a command.
                    if !next.isEmpty, SpokenMarkup.request(next) == nil, SpokenCommand.command(next) == nil {
                        body = next
                        bodyEnd = nextEnd
                    }
                }
            }
            // Markup, not a note: "warning here", "important, this", "tip on Save", "careful around Delete".
            if command == .tip || command == .warning,
               body.isEmpty || SpokenMarkup.groups(#"^(?:here|there|this|that|it|this one)$|^(?:on|at|around|over|for)\s"#, body.lowercased()) != nil {
                continue
            }
            guard !body.isEmpty else { continue }
            // The note takes its own full stop with it.
            var end = bodyEnd
            if bodyEnd < ns.length, ".!?".contains(Character(ns.substring(with: NSRange(location: bodyEnd, length: 1)))) { end = bodyEnd + 1 }
            // "Undo that" right after: the note is dropped, and so is the undo.
            let after = ns.substring(from: end)
            if let undo = after.range(of: #"^[.!?,;]?\s*(?:(?:oh|oops|no|wait)[,\s]+)*(?:undo that|undo|scratch that|delete that|never mind|nevermind|forget that)\b[.!?,;]?"#,
                                      options: [.regularExpression, .caseInsensitive]) {
                end += NSRange(undo, in: after).length
                skipUntil = end
                rest += ns.substring(with: NSRange(location: at, length: max(0, lead.location - at))) + kept(ns.substring(with: lead))
                at = end
                continue
            }
            let text = sentence(body)
            let kwStart = m.range(at: 1).location + m.range(at: 1).length
            let said = ns.substring(with: NSRange(location: kwStart, length: max(0, bodyEnd - kwStart))).trimmingCharacters(in: .whitespacesAndNewlines)
            switch command {
            case .bullet: blocks.append(.bullet(text)); blockSources.append(said)
            case .tip: blocks.append(.note(.tip, text)); blockSources.append(said)
            case .warning: blocks.append(.note(.warning, text)); blockSources.append(said)
            case .title: title = titleCase(body.trimmingCharacters(in: CharacterSet(charactersIn: ".!?"))); titleSource = said
            case .tag: tags += tagWords(body); tagsSource = said
            }
            rest += ns.substring(with: NSRange(location: at, length: max(0, lead.location - at))) + kept(ns.substring(with: lead))
            at = end
            skipUntil = end
        }
        rest += ns.substring(from: min(at, ns.length))
        rest = rest.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",;")))
        rest = rest.replacingOccurrences(of: #"\s*([,;])\s*([.!?])"#, with: "$2", options: .regularExpression)
        rest = rest.replacingOccurrences(of: #"^[.!?,;]\s*"#, with: "", options: .regularExpression)
        rest = rest.replacingOccurrences(of: #"([.!?])\s*[.!?,;]+"#, with: "$1", options: .regularExpression)
        rest = rest.replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
        return Notes(rest: rest.trimmingCharacters(in: .whitespaces), blocks: blocks, title: title, tags: tags,
                     blockSources: blockSources, titleSource: titleSource, tagsSource: tagsSource)
    }

    /// A note command said last with nothing after it yet ("Title this.", "Tag this.", "Add a bullet."): in Record
    /// a click can come between the command and its words. Returns the words without it, and the command to put
    /// in front of what is said next.
    public static func splitDangling(_ spoken: String) -> (rest: String, dangling: String?) {
        let t = spoken.trimmingCharacters(in: .whitespacesAndNewlines)
        let pattern = #"(?:^|(?<=[.!?,;])\s*|\s+and\s+(?=add\b|next bullet\b))((?:add a bullet point|add bullet point|add another bullet(?: point)?|next bullet(?: point)?|add a bullet|add bullet|bullet point|next point|add a tip|add a warning|title this(?: guide)?(?: as)?|call this guide|tag this(?: guide)?(?: as| with)?|tag it(?: as| with)?|tip|warning))[\s.:,!?]*$"#
        guard let r = t.range(of: pattern, options: [.regularExpression, .caseInsensitive]) else { return (spoken, nil) }
        let command = String(t[r]).trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".:,!?;")))
            .replacingOccurrences(of: #"^and\s+"#, with: "", options: [.regularExpression, .caseInsensitive])
        var rest = String(t[..<r.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        rest = rest.replacingOccurrences(of: #"[,;]$"#, with: "", options: .regularExpression)
        return (rest, command + ".")
    }

    /// The words before a note command that stay in the text: "and" before "add a bullet point" goes with it.
    static func kept(_ lead: String) -> String {
        lead.trimmingCharacters(in: .whitespaces).lowercased() == "and" ? " " : lead
    }

    /// "hold option to export everything" → "Hold option to export everything."
    static func sentence(_ s: String) -> String {
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if let f = t.first, f.isLowercase { t = f.uppercased() + t.dropFirst() }
        if let l = t.last, !".!?".contains(l) { t += "." }
        return t
    }

    static func titleCase(_ s: String) -> String {
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        // The recogniser sometimes runs a spoken title together ("MacHealthCheck"); a word with two or more
        // joins is split back. Names with one ("YouTube", "iPhone", "FaceTime") stay.
        t = t.split(separator: " ", omittingEmptySubsequences: false).map { word -> String in
            let w = String(word)
            let chars = Array(w)
            let joins = chars.indices.dropFirst().filter { chars[$0].isUppercase && chars[$0 - 1].isLowercase }
            guard joins.count >= 2 else { return w }
            var out = ""
            for (i, c) in chars.enumerated() { if joins.contains(i) { out += " " }; out.append(c) }
            return out
        }.joined(separator: " ")
        // "iPhone setup" keeps its name's own capitals.
        let firstWord = t.prefix { $0 != " " }
        if let f = t.first, f.isLowercase, !firstWord.dropFirst().contains(where: \.isUppercase) { t = f.uppercased() + t.dropFirst() }
        return t
    }

    /// "finance and taxes" → ["finance", "taxes"]; tags are lower case, one or two words each.
    public static func tagWords(_ s: String) -> [String] {
        s.lowercased()
            .replacingOccurrences(of: #"[.!?#]"#, with: "", options: .regularExpression)
            .components(separatedBy: CharacterSet(charactersIn: ",;"))
            .flatMap { $0.components(separatedBy: " and ") }
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && $0.split(separator: " ").count <= 2 }
    }
}

extension StepText {
    /// The full text with spoken notes added under it: the action and anything already there stay first.
    public static func adding(_ notes: [TextBlock], to full: String) -> String {
        guard !notes.isEmpty else { return full }
        var blocks = parse(full)
        for n in notes where !blocks.contains(n) {
            if case .bullet = n, let firstNote = blocks.firstIndex(where: { if case .note = $0 { return true } else { return false } }) {
                blocks.insert(n, at: firstNote)   // bullets stay above the Tip and Warning boxes
            } else {
                blocks.append(n)
            }
        }
        return compose(blocks)
    }
}
