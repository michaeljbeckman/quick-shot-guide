import Foundation
import CoreGraphics

/// Steps from the voice, not only from clicks. While recording, a finished sentence about something on the
/// screen ("look at Figma here", "notice the total at the bottom") is a step of its own: the screen is captured,
/// framed on what was named (or where the pointer rests for "this" / "here"), boxed, and the sentence is the
/// caption. Thinking aloud, asides and talk with nothing on screen to point at are not steps. When unsure: no.
public enum VoiceStep {
    /// Whether a sentence could be a step by itself: long enough, not filler, not a command.
    public static func isCandidate(_ sentence: String) -> Bool {
        let s = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        let words = s.split(separator: " ").count
        // Judged by what it says, not its length: four words can be a step ("Notice the total here").
        guard words >= 4, words <= 30 else { return false }
        guard !CaptionRules.isFiller(s), !SpeechPhrases.isCommand(s), SpokenCommand.command(s) == nil else { return false }
        // Asides and thinking aloud.
        let lower = s.lowercased()
        let asides = [#"^(?:hmm|hm|um|uh|let me think|i think|i guess|i wonder|wait|hold on|sorry|oops|anyway)\b"#,
                      #"\b(?:can you hear me|are you there|one second|just a second|be right back|hey siri)\b"#]
        if asides.contains(where: { lower.range(of: $0, options: .regularExpression) != nil }) { return false }
        // A thought cut off ("you can go ahead and really get a good", "such as adobe, you can go").
        let last = lower.trimmingCharacters(in: CharacterSet(charactersIn: ".!?,; ")).split(separator: " ").last.map(String.init) ?? ""
        if ["a", "an", "the", "and", "or", "to", "of", "go", "good", "get", "your", "with", "for", "can", "could", "would", "is", "are", "be", "that", "this", "like", "some"].contains(last) { return false }
        // Picking up the middle of a sentence ("That you can use such as…").
        if lower.range(of: #"^(?:that|which|who|whom|whose)\b"#, options: .regularExpression) != nil { return false }
        return true
    }

    /// "this", "here", "right there": the person is pointing.
    public static func points(_ sentence: String) -> Bool {
        sentence.range(of: #"\b(?:this|these|here|right there|over there|that one)\b"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Everyday words a match on them proves nothing.
    static let common: Set<String> = ["about", "after", "again", "always", "another", "because", "before", "being", "below", "between",
        "button", "could", "every", "first", "going", "great", "might", "never", "other", "right", "should", "something", "still",
        "their", "there", "these", "thing", "things", "those", "through", "under", "until", "where", "which", "while", "would", "really",
        "check", "click", "notice", "shows", "showing", "today", "screen", "window", "page", "pages", "kind", "little", "people"]

    /// What the sentence names on screen: the line it matches best (a distinctive word read there), nearest the
    /// pointer when several do; else, when pointing, what the pointer rests on. Nil when nothing on screen fits.
    public static func referent(_ sentence: String, text: ShotText, pointer: CGPoint?) -> CGRect? {
        let said = ScreenWords.saidWords(sentence).map { $0.lowercased() }
        // Long uncommon words, and names (capitalised, not the sentence's first word).
        let names = ScreenWords.saidWords(sentence).dropFirst()
            .filter { $0.count >= 3 && ($0.first?.isUppercase ?? false) && !common.contains($0.lowercased()) }.map { $0.lowercased() }
        let distinctive = Set(said.filter { $0.count >= 5 && !common.contains($0) } + names)
        var matches: [(box: CGRect, score: Int)] = []
        // Only labels, headings and names count (a line of a few words): a match inside a paragraph, a chat or
        // a document is just more text, not the thing being shown.
        for line in text.lines where line.words.count <= 5 {
            let words = Set(line.words.flatMap { $0.text.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map { $0.lowercased() } })
            let hit = distinctive.filter { d in words.contains(d) || words.contains { ScreenWords.distance($0, d) <= (d.count >= 7 ? 1 : 0) && $0.count >= 5 } }
            if !hit.isEmpty { matches.append((line.box, hit.count)) }
        }
        // A word that is everywhere on screen proves nothing.
        if !matches.isEmpty, matches.count <= 3 {
            let best = matches.max { a, b in
                if a.score != b.score { return a.score < b.score }
                guard let p = pointer else { return false }
                return ClickCaption.distance(p, a.box) > ClickCaption.distance(p, b.box)
            }
            return best?.box
        }
        if points(sentence), let pointer, let hit = ClickCaption.hit(at: pointer, in: text, reach: 0.03),
           text.lines.first(where: { $0.box == hit.box }).map({ $0.words.count <= 5 }) ?? true {
            return hit.control?.union(hit.box) ?? hit.box
        }
        return nil
    }

    /// The framing around a referent, for its picture.
    public static func framing(around box: CGRect, pixelSize: CGSize) -> CGRect? {
        Framing.finish(box.insetBy(dx: -0.06, dy: -0.07), click: nil, marks: [], blurs: [], pixelSize: pixelSize, minimum: 0.5,
                       minimumHeight: 0.38, wholeAbove: 0.55)
    }
}
