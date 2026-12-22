import Foundation
import CoreGraphics
import Observation

// MARK: 14a. Structure without command words

/// Bullets, tips and warnings from how people talk, with no command words: "First click Export, then choose CSV,
/// and finally pick a folder", "There are three things: …", "By the way, …", "Make sure you don't …".
/// Rules only; nothing is added that was not said. Ordinary prose stays a caption: "Click the first tab",
/// "If it fails, then try again".
public enum SpokenStructure {
    /// Words that start a list item when they open a sentence or clause.
    static let itemStarts = #"(?:first(?:ly)?|second(?:ly)?|third(?:ly)?|fourth|then|next|after that|afterwards|also|and finally|finally|lastly|and then|one|two|three|four|step (?:one|two|three|four|\d))"#
    /// "There are three things", "a few things to note", "here's what to do", "you need to do two things".
    static let announcement = #"^(?:so\s+|okay\s+|ok\s+)?(?:there (?:are|is) (?:a few|several|two|three|four|five|\d) (?:things|steps)|(?:a few|two|three|four|several) (?:things|steps) to (?:note|do|know|check)|here(?:'s| is) what (?:to do|you do|you need)|you (?:need|have) to do (?:a few|two|three|four|\d) things)\b[^.!?]*[.!?:]?$"#
    static let tipCues = ["by the way", "just so you know", "heads up", "fyi", "you can also", "if you want", "optionally", "pro tip", "a quick way", "a shortcut", "faster"]
    static let warningCues = ["be careful", "careful", "don't ", "do not ", "never ", "watch out", "otherwise", "avoid "]

    /// The action and the blocks under it.
    public static func structure(_ spoken: String) -> (action: String, blocks: [TextBlock]) {
        let s = structureWithSources(spoken)
        return (s.action, s.blocks)
    }

    /// The same, with the words each block came from (sequence word included), for undoing it.
    public static func structureWithSources(_ spoken: String) -> (action: String, blocks: [TextBlock], sources: [String]) {
        // Words kept "as said" carry an invisible marker; it must outlive the tidying so they are not read as a
        // command below. A private-use stand-in survives it and is taken out of what is kept.
        let keep = "\u{E000}"
        let text = CaptionRules.clean(spoken.replacingOccurrences(of: "\u{2060}", with: keep))
        guard !text.isEmpty else { return ("", [], []) }
        var action = ""
        var blocks: [TextBlock] = []
        var sources: [String] = []
        let allPieces = pieces(text)
        // A single word is a step only when nothing else of substance was said ("Create." alone: click Create).
        let alonePiece = allPieces.filter { !CaptionRules.isFiller($0, alone: true) }.count <= 1
        for marked in allPieces {
            let kept = marked.contains(keep)
            let raw = marked.replacingOccurrences(of: keep, with: "")
            var piece = raw
            // A command, never words: markup ("Circle this in red", "highlight this in yellow") or a note command
            // left with nothing after it ("Add a bullet"). Words kept as said stay.
            if !kept && isCommandOnly(piece) { continue }
            // "And.", "Now.", "We're done.": nothing to keep.
            if !kept && CaptionRules.isFiller(piece, alone: alonePiece) { continue }
            let before = blocks.count
            defer { if blocks.count > before { sources.append(raw) } }
            let lower = piece.lowercased()
            // "There are three things:" says a list follows; it is not a step itself.
            if SpokenMarkup.groups(announcement, lower) != nil { continue }
            if let cue = warningCues.first(where: { (" " + lower).contains(" " + $0) }) {
                blocks.append(.note(.warning, sentence(dropLeading(piece, cue == "careful" || cue == "be careful" ? cue : nil))))
                continue
            }
            if let cue = tipCues.first(where: { (" " + lower).contains(" " + $0) }) {
                let lead = ["by the way", "just so you know", "heads up", "fyi", "pro tip"].contains(cue) ? cue : nil
                blocks.append(.note(.tip, sentence(dropLeading(piece, lead))))
                continue
            }
            // "First …", "then …", "and finally …": the sequence word goes; the first plain instruction is the
            // action and every later cued one a bullet. A later instruction with no sequence word ("Open About to
            // see the model", said after a click that did not register) is its own plain line, not a sub-step.
            var cued = false
            if let g = SpokenMarkup.groups("^\(itemStarts)[,:]?\\s+(.+)$", piece), let rest = g[1] { piece = rest; cued = true }
            if action.isEmpty {
                action = sentence(piece)
            } else if !cued && startsNewStep(piece) {
                blocks.append(.paragraph(sentence(piece)))
            } else {
                blocks.append(.bullet(sentence(piece)))
            }
        }
        if action.isEmpty, let i = blocks.firstIndex(where: { if case .note = $0 { return true } else { return false } }) {
            if case .note(_, let t) = blocks[i] { action = t; blocks.remove(at: i); sources.remove(at: i) }
        }
        return tidyRambling(action: action, blocks: blocks, sources: sources)
    }

    /// Longest line kept from talk: more words than this in one breath is rambling, not a step's words (it stays
    /// in "What you said").
    static let rambleWords = 30

    /// Long talk (build 43 stress test, ten minutes said over one step): no line repeated, no run-on line dumped in
    /// as a bullet, and when the opening was only talk ("What we're going to do here is…") while a plain
    /// instruction came later ("Click Save."), the instruction is the step.
    static func tidyRambling(action: String, blocks: [TextBlock], sources: [String]) -> (action: String, blocks: [TextBlock], sources: [String]) {
        func words(_ t: String) -> Int { t.split(whereSeparator: { $0 == " " || $0 == "\n" }).count }
        func text(_ b: TextBlock) -> String? {
            switch b {
            case .bullet(let t), .paragraph(let t): return t
            default: return nil
            }
        }
        var action = action
        var kept: [TextBlock] = [], keptSources: [String] = []
        var seen = Set<String>()
        for (i, b) in blocks.enumerated() {
            let key = "\(b)".lowercased()
            if seen.contains(key) { continue }
            if let t = text(b), words(t) > rambleWords { continue }
            if case .note(_, let t) = b, words(t) > rambleWords { continue }
            seen.insert(key)
            kept.append(b)
            keptSources.append(i < sources.count ? sources[i] : "")
        }
        let talkOnly = !action.isEmpty && !startsWithAction(action)
        if talkOnly || words(action) > rambleWords,
           let i = kept.firstIndex(where: { text($0).map { startsWithAction($0) && words($0) <= rambleWords } ?? false }),
           let promoted = text(kept[i]) {
            let old = action
            action = promoted
            kept.remove(at: i)
            keptSources.remove(at: i)
            // The opening stays as a plain line only when it says something (short, not "what we're going to do").
            if words(old) <= 12 && !isPreamble(old) && !seen.contains("paragraph(\"\(old)\")".lowercased()) {
                kept.insert(.paragraph(old), at: 0)
                keptSources.insert(old, at: 0)
            }
        } else if words(action) > rambleWords {
            action = ""
        }
        return (action, kept, keptSources)
    }

    /// Talk that announces rather than instructs: "What we're going to do here is…", "So I'm going to show you…",
    /// "Like I was saying…".
    static func isPreamble(_ t: String) -> Bool {
        t.lowercased().range(of: #"\b(?:going to|gonna|let me|let's see|i was saying|i mean|you know|kind of|sort of|basically|honestly|what we(?:'re| are)|i'm|i am)\b"#,
                             options: .regularExpression) != nil
    }

    /// Whether words begin with an instruction ("Click …", "Go to …", "Open …").
    public static func startsWithAction(_ words: String) -> Bool {
        let w = words.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{2060}\u{E000}"))).lowercased()
        return w.range(of: #"^(?:now\s+|then\s+|and\s+)?(?:click|double-click|right-click|tap|press|select|choose|pick|open|close|go|head|navigate|switch|turn|type|enter|find|drag|scroll|check|uncheck|toggle|enable|disable|save|add|remove|delete|search|sign|log|copy|paste|set|change|edit|use|make sure|ensure|confirm|wait|look|start|install|update|allow)\b"#,
                       options: .regularExpression) != nil
    }

    /// Whether words go somewhere new ("Open About", "Go back to General", "Click Storage"): a step of its own,
    /// where "Check the resolution" is a sub-step.
    static func startsNewStep(_ words: String) -> Bool {
        words.trimmingCharacters(in: .whitespaces).lowercased()
            .range(of: #"^(?:now\s+|and\s+)?(?:click|double-click|right-click|tap|press|open|go|head|navigate|switch to|select|choose)\b"#, options: .regularExpression) != nil
    }

    static func isCommandOnly(_ piece: String) -> Bool {
        let p = piece.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".,;:!?")))
        if SpokenMarkup.request(p) != nil || SpokenCommand.command(p) != nil { return true }
        return SpokenMarkup.groups(#"^(?:and\s+)?(?:add (?:a |another )?(?:bullet|tip|warning|note)(?: point)?|bullet(?: point)?|next point|tip|warning|note|careful|important|title this(?: guide)?|tag this(?: guide)?)$"#, p.lowercased()) != nil
    }

    /// Whether the words carry list or aside cues (then the rules decide, not the model).
    public static func hasCues(_ spoken: String) -> Bool {
        let (_, blocks) = structure(spoken)
        return !blocks.isEmpty
    }

    /// Sentences, and within them clauses cut before a sequence word that opens a new step
    /// ("…, then choose CSV", "… and finally pick a folder"). "If …, then …" is one piece.
    static func pieces(_ text: String) -> [String] {
        var out: [String] = []
        for s in StepText.sentences(text) {
            if s.range(of: #"^\s*(?:if|when|once)\b"#, options: [.regularExpression, .caseInsensitive]) != nil { out.append(s); continue }
            // After a comma any sequence word starts a step; without one only "then", "after that" and "finally" do
            // ("the next page" and "Also Send To" are words of the sentence).
            let marked = s.replacingOccurrences(of: #",\s*(?:and\s+)?(?=(?:then|next|after that|finally|lastly|also)\s+\w)|\s+(?:and\s+)?(?=(?:then|after that|finally)\s+\w)"#,
                                                with: "\u{1F}", options: [.regularExpression, .caseInsensitive])
            out += marked.components(separatedBy: "\u{1F}").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " ,;")) }.filter { !$0.isEmpty }
        }
        return out
    }

    static func dropLeading(_ s: String, _ cue: String?) -> String {
        guard let cue else { return s }
        return s.replacingOccurrences(of: "^\\s*\(NSRegularExpression.escapedPattern(for: cue))[,:]?\\s*", with: "", options: [.regularExpression, .caseInsensitive])
    }

    static func sentence(_ s: String) -> String {
        var t = s.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",;:")))
        t = t.replacingOccurrences(of: #"^(?:and|so)\s+"#, with: "", options: [.regularExpression, .caseInsensitive])
        if let f = t.first, f.isLowercase { t = f.uppercased() + t.dropFirst() }
        if let l = t.last, !".!?".contains(l) { t += "." }
        return t
    }
}

// MARK: 14b–14d. One pipeline for everything said for a step

/// Something Quick Shot Guide understood in what was said, shown live while the person talks and undoable.
public struct Understood: Equatable, Sendable, Identifiable {
    public enum Kind: String, Sendable { case bullet, tip, warning, title, tag, mark, blur, undo, ignored }
    public var kind: Kind
    /// What to show: "Choose CSV", "red circle · Save", "Undone".
    public var text: String
    /// The words it came from, exactly as said: how a label is undone or kept as plain words.
    public var source: String
    public var id: String { kind.rawValue + "|" + source }
    /// The short line for the moment it was understood: "Bullet added", "Circled Save".
    public var feedback: String {
        switch kind {
        case .bullet: "Bullet added"
        case .tip: "Tip added"
        case .warning: "Warning added"
        case .title: "Titled “\(text)”"
        case .tag: "Tagged \(text)"
        case .mark: text.isEmpty ? "Marked" : text.prefix(1).uppercased() + text.dropFirst()
        case .blur: "Blurred"
        case .undo: "Undone"
        case .ignored: "Didn’t catch a command"
        }
    }
}

public struct SpokenResult: Equatable, Sendable {
    /// The step's one-line instruction, no command words and no filler. Empty with Markup Only.
    public var caption: String
    /// Bullets, tips and warnings, from the way it was said and from note commands.
    public var blocks: [TextBlock]
    public var title: String?
    public var tags: [String]
    /// Undo commands that reach back to the previous step or its markup.
    public var commands: [SpokenCommand]
    public var marks: [Mark]
    public var blurs: [CGRect]
    public var missed: [String]
    /// Everything understood, in the order said, for the live view.
    public var understood: [Understood]
    /// The step's full text in the StepText format.
    public var full: String { StepText.compose((caption.isEmpty ? [] : [.action(caption)]) + blocks) }
    /// The line to show for the latest thing understood.
    public var feedback: String? { understood.last?.feedback }

    /// Nothing said yet.
    public static let empty = SpokenResult(caption: "", blocks: [], title: nil, tags: [], commands: [], marks: [], blurs: [], missed: [], understood: [])
}

public enum SpokenPipeline {
    /// Everything said for one step, turned into what is saved: undo commands, note commands, markup, then the
    /// remaining words structured into an action, bullets, tips and warnings, with filler removed. The original
    /// words are kept by the caller only as the step's `spoken`.
    /// - `text`: the screenshot's words, when there is a shot (marks are placed on it); nil while only listening.
    /// - `markupOnly`: everything said is an instruction; nothing becomes caption text.
    /// - `asWords`: sources the person turned back into plain words (not interpreted).
    /// - `dropped`: sources the person undid (left out altogether).
    public static func process(_ said: String, text: ShotText? = nil, preferences: MarkPreferences = MarkPreferences(),
                               focus: CGPoint? = nil, hasClick: Bool = false, nextNumber: Int = 1, actVerb: String = "Click",
                               markupOnly: Bool = false, asWords: Set<String> = [], dropped: Set<String> = []) -> SpokenResult {
        let spoken = SpokenEdits.prepare(said, asWords: asWords, dropped: dropped)
        var understood: [Understood] = []

        // Undo commands ("undo that", "scratch that") come out first.
        let parsed = SpokenCommand.parse(spoken)
        if SpokenMarkup.clauses(spoken).contains(where: { SpokenCommand.command($0.body) != nil }) {
            understood.append(Understood(kind: .undo, text: "Undone", source: "undo"))
        }
        var rest = parsed.rest

        // Note commands: bullets, tips, warnings, a title, tags.
        let notes = SpokenCommand.notes(rest)
        rest = notes.rest
        var blocks: [TextBlock] = []
        for (i, b) in notes.blocks.enumerated() {
            let source = i < notes.blockSources.count ? notes.blockSources[i] : ""
            switch b {
            case .bullet(let t): understood.append(Understood(kind: .bullet, text: t, source: source))
            case .note(.tip, let t): understood.append(Understood(kind: .tip, text: t, source: source))
            case .note(.warning, let t): understood.append(Understood(kind: .warning, text: t, source: source))
            default: break
            }
            blocks.append(b)
        }
        if let t = notes.title { understood.append(Understood(kind: .title, text: t, source: notes.titleSource ?? t)) }
        if !notes.tags.isEmpty { understood.append(Understood(kind: .tag, text: notes.tags.joined(separator: ", "), source: notes.tagsSource ?? "")) }

        // Markup: marks and blurs on the shot (when there is one), and the words for them taken out.
        var marks: [Mark] = [], blurs: [CGRect] = [], missed: [String] = []
        let pieces = SpokenMarkup.clauses(rest)
        var kept: [(lead: String, body: String)] = []
        var markup: [(lead: String, body: String)] = []
        for piece in pieces {
            let words = piece.body.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".,;:!?")))
            if preferences.spoken, !asWords.contains(words), let r = SpokenMarkup.request(piece.body) {
                markup.append(piece)
                understood.append(Understood(kind: r.action == .blur ? .blur : .mark, text: describe(r), source: words))
            } else {
                kept.append(piece)
            }
        }
        if let text, !markup.isEmpty || (!hasClick && preferences.auto != .off) {
            let plan = SpokenMarkup.plan(spoken: rest, text: text, preferences: preferences, nextNumber: nextNumber,
                                         hasClick: hasClick, focus: focus, actVerb: actVerb)
            marks = plan.marks
            blurs = plan.blurs
            missed = plan.missed
            rest = plan.caption
        } else {
            rest = SpokenMarkup.rebuild(kept)
        }

        // Markup Only: nothing said becomes caption text.
        if markupOnly {
            if understood.isEmpty && !rest.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                understood.append(Understood(kind: .ignored, text: "", source: rest))
            }
            return SpokenResult(caption: "", blocks: blocks, title: notes.title, tags: notes.tags, commands: parsed.commands,
                                marks: marks, blurs: blurs, missed: missed, understood: understood)
        }

        // What is left: the action, and bullets, tips and warnings from the way it was said.
        let structured = SpokenStructure.structureWithSources(rest)
        for (i, b) in structured.blocks.enumerated() {
            let source = i < structured.sources.count ? structured.sources[i] : ""
            switch b {
            case .bullet(let t): understood.append(Understood(kind: .bullet, text: t, source: source))
            case .note(.tip, let t): understood.append(Understood(kind: .tip, text: t, source: source))
            case .note(.warning, let t): understood.append(Understood(kind: .warning, text: t, source: source))
            default: break
            }
        }
        let caption = structured.action.isEmpty ? "" : SensitiveText.redacted(CaptionRules.properlyNamed(structured.action))
        var all = structured.blocks.map(Self.redacted)
        for b in blocks.map(Self.redacted) where !all.contains(b) {
            if case .bullet = b, let i = all.firstIndex(where: { if case .note = $0 { return true } else { return false } }) { all.insert(b, at: i) } else { all.append(b) }
        }
        return SpokenResult(caption: caption, blocks: all, title: notes.title, tags: notes.tags, commands: parsed.commands,
                            marks: marks, blurs: blurs, missed: missed, understood: understood)
    }

    static func redacted(_ b: TextBlock) -> TextBlock {
        switch b {
        case .action(let t): .action(SensitiveText.redacted(t))
        case .paragraph(let t): .paragraph(SensitiveText.redacted(t))
        case .bullet(let t): .bullet(SensitiveText.redacted(t))
        case .note(let k, let t): .note(k, SensitiveText.redacted(t))
        }
    }

    /// "red circle · Save", "arrow · Refund", "badge 2", "blur · the email".
    static func describe(_ r: MarkRequest) -> String {
        var parts: [String] = []
        switch r.action {
        case .mark(let kind):
            let colour = r.colorHex.map { MarkColours.name($0).lowercased() }
            var k = MarkList.kindName(kind).lowercased()
            if kind == .number { k = "badge" + (r.number.map { " \($0)" } ?? "") }
            parts.append([colour, k].compactMap { $0 }.joined(separator: " "))
        case .blur: parts.append("blur")
        case .recolor: parts.append(MarkColours.name(r.colorHex).lowercased())
        }
        if !r.target.isEmpty { parts.append(r.target) }
        return parts.joined(separator: " · ")
    }

}

/// Words to keep as said, and words undone, while a step is being spoken, and Markup Only. Shared by the Mac's
/// Record panel and caption bar and the iPhone and iPad walk; read when the step is saved.
@Observable
public final class SpokenEdits {
    /// Markup Only: everything said is an instruction; nothing becomes caption text. Off by default.
    public var markupOnly = false
    public var asWords: Set<String> = []
    public var dropped: Set<String> = []

    public init() {}

    /// The words ready for the step: undone labels taken out, kept-as-words labels shielded from being read as
    /// commands (an invisible word joiner in front, removed when the caption is tidied). Clears the choices.
    public func apply(to said: String) -> String {
        let s = Self.prepare(said, asWords: asWords, dropped: dropped)
        asWords = []
        dropped = []
        return s
    }

    /// Undone words taken out; kept-as-words shielded from being read as commands (a word joiner in front,
    /// removed when the caption is tidied). A source is found by its words in order, whatever the case,
    /// punctuation or full stop the tidied label added ("Choose CSV." finds "choose csv").
    public static func prepare(_ said: String, asWords: Set<String>, dropped: Set<String>) -> String {
        var s = said
        for d in dropped { if let r = find(d, in: s) { s.replaceSubrange(r, with: " ") } }
        for w in asWords { if let r = find(w, in: s) { s.insert("\u{2060}", at: r.lowerBound) } }
        return s.replacingOccurrences(of: #"[ \t]{2,}"#, with: " ", options: .regularExpression)
    }

    static func find(_ source: String, in text: String) -> Range<String.Index>? {
        let words = source.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
        guard !words.isEmpty else { return nil }
        let pattern = words.map(NSRegularExpression.escapedPattern(for:)).joined(separator: #"[^\p{L}\p{N}]+"#) + #"[.!?,;]?"#
        return text.range(of: pattern, options: [.regularExpression, .caseInsensitive])
    }

    public func reset() { asWords = []; dropped = []; markupOnly = false }
}
