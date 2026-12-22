import Foundation
#if canImport(AppKit)
import AppKit
#endif

/// Words put right from what is on the screen. Text recognition misreads a button now and then ("Pludins" for
/// Plugins, "Bv" for By) and the recogniser mishears names ("mobin" for Mobbin, "figma" for Figma). The
/// screenshot's own words, and what was said, are the evidence: a word is only changed to one of those, when it
/// is close in spelling and the word as it stands isn't an ordinary word.
public enum ScreenWords {
    /// Every word read on the screenshot, as written there.
    public static func words(on text: ShotText) -> [String] {
        text.lines.flatMap { $0.words.map(\.text) }.flatMap { $0.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init) }
    }

    /// Words said, with hyphens closed up ("Plug-ins" → "Plugins").
    public static func saidWords(_ spoken: String) -> [String] {
        spoken.replacingOccurrences(of: #"(\p{L})-(\p{L})"#, with: "$1$2", options: .regularExpression)
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
    }

    /// A clicked control's label with misread words put right from what was said and what else is on screen.
    public static func correctedLabel(_ label: String, spoken: String, screen: [String]) -> String {
        let said = saidWords(spoken)
        return label.split(separator: " ").map { token -> String in
            let t = String(token)
            guard t.count >= 2, !isKnown(t) else { return t }
            // Said aloud beats the screen for a label: the person named the button.
            if let w = closest(to: t, in: said, maxDistance: t.count >= 6 ? 2 : 1, minLength: 4) { return matchCase(w, like: t) }
            // The screen's own words: the one used most often wins a tie ("By" over "be" for "Bv").
            let onScreen = screen.filter { $0 != t && isKnown($0) }
            let counts = Dictionary(onScreen.map { ($0, 1) }, uniquingKeysWith: +)
            let close = Set(onScreen).filter { $0.count >= 2 && $0.first?.lowercased() == t.first?.lowercased() && distance(t.lowercased(), $0.lowercased()) <= 1 }
            if let w = close.max(by: { (counts[$0] ?? 0, $0) < (counts[$1] ?? 0, $1) }) { return w }
            return t
        }.joined(separator: " ")
    }

    /// Caption words put right from the screen: a word that isn't an ordinary word and is close to a word on
    /// screen takes the screen's spelling ("mobin" → "Mobbin"); a word written on screen as a name keeps its
    /// capitals ("figma" → "Figma").
    public static func correctedText(_ text: String, screen: [String]) -> String {
        let names = screen.filter { $0.count >= 4 && ($0.first?.isUppercase ?? false) }
        guard !names.isEmpty, let re = try? NSRegularExpression(pattern: #"\b\p{L}{4,}\b"#) else { return text }
        let ns = text as NSString
        var out = text
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)).reversed() {
            let w = ns.substring(with: m.range)
            var fixed: String?
            if let same = names.first(where: { $0.caseInsensitiveCompare(w) == .orderedSame }), same != w, w.first?.isLowercase == true, !isKnown(w.lowercased()) {
                fixed = same
            } else if !isKnown(w), let close = closest(to: w, in: names, maxDistance: w.count >= 7 ? 2 : 1, minLength: 4, sameFirst: true) {
                fixed = close
            }
            if let fixed { out = (out as NSString).replacingCharacters(in: m.range, with: fixed) }
        }
        return out
    }

    /// A name said that is also on the screen ("figma" with "Figma" on screen → "Figma"), for a click whose own
    /// target has nothing readable.
    public static func namedThing(in said: String, screen: [String]) -> String? {
        let onScreen = Dictionary(screen.filter { $0.count >= 3 }.map { ($0.lowercased(), $0) }, uniquingKeysWith: { a, _ in a })
        for w in saidWords(said) where w.count >= 3 {
            guard let shown = onScreen[w.lowercased()], !VoiceStep.common.contains(w.lowercased()), !isKnown(w.lowercased()) || (shown.first?.isUppercase ?? false) else { continue }
            if ["want", "look", "here", "there", "this", "that", "kind", "shows", "check", "these", "right"].contains(w.lowercased()) { continue }
            return shown
        }
        return nil
    }

    // MARK: Helpers

    /// Whether a word is an ordinary word (or a word anyone would recognise), case aside.
    public static func isKnown(_ word: String) -> Bool {
        let w = word.trimmingCharacters(in: .punctuationCharacters)
        guard w.count > 1 else { return true }
        // Two letters: only the common ones are words ("By" is, "Bv" isn't).
        if w.count == 2 { return shortWords.contains(w.lowercased()) }
        if w.contains(where: \.isNumber) { return true }
        #if canImport(AppKit)
        let r = NSSpellChecker.shared.checkSpelling(of: w, startingAt: 0, language: "en", wrap: false, inSpellDocumentWithTag: 0, wordCount: nil)
        return r.location == NSNotFound
        #else
        // Without a spelling checker off the main thread (iPhone, iPad): a word with a vowel passes.
        return w.lowercased().contains(where: { "aeiouy".contains($0) })
        #endif
    }

    static let shortWords: Set<String> = ["by", "to", "in", "on", "of", "at", "or", "an", "as", "is", "it", "up", "my", "me", "we", "us",
                                          "go", "do", "no", "so", "be", "he", "if", "ok", "hi", "am", "ai", "id", "tv", "pm"]

    static func closest(to word: String, in candidates: [String], maxDistance: Int, minLength: Int, sameFirst: Bool = false) -> String? {
        let w = word.lowercased()
        var best: (String, Int)?
        for c in Set(candidates) where c.count >= minLength && c.lowercased() != w {
            if sameFirst, c.first?.lowercased() != w.first.map({ String($0) }) { continue }
            let d = distance(w, c.lowercased())
            if d <= maxDistance, d < (best?.1 ?? .max) { best = (c, d) }
        }
        return best?.0
    }

    static func matchCase(_ w: String, like original: String) -> String {
        guard let f = original.first, f.isUppercase else { return w }
        return w.prefix(1).uppercased() + w.dropFirst()
    }

    /// Edit distance (insert, delete, replace).
    public static func distance(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var prev = Array(0...b.count)
        for i in 1...a.count {
            var cur = [i] + Array(repeating: 0, count: b.count)
            for j in 1...b.count {
                cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            prev = cur
        }
        return prev[b.count]
    }
}
