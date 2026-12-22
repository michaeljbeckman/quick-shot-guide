import Foundation
import CoreGraphics

/// A caption made from where the person clicked, for a step with no words said: "Click Save".
/// Everything is in the screenshot's unit space (top-left origin), as `ShotText` is.
public enum ClickCaption {
    /// What was under (or nearest to) the click.
    public struct Hit: Sendable, Equatable {
        /// The words, trimmed to at most `maxWords`.
        public var label: String
        /// Where those words are.
        public var box: CGRect
        /// The control drawn round them, when there is one.
        public var control: CGRect?
    }

    /// How far from the click a label may be and still count, in unit space.
    public static let reach: CGFloat = 0.06
    public static let maxWords = 6

    /// The label for a click at `point`: the text inside the control that holds the click, else the line of
    /// text under the click or nearest to it within `reach`. Long lines (a sentence with a link in it) give the
    /// few words around the click, not the whole sentence.
    public static func hit(at point: CGPoint, in text: ShotText, reach: CGFloat = reach) -> Hit? {
        // 1. A control holding the click: its own text wins.
        let holding = text.controls
            .filter { $0.insetBy(dx: -0.005, dy: -0.005).contains(point) }
            .min { $0.width * $0.height < $1.width * $1.height }
        if let control = holding {
            let inside = text.lines.filter { control.insetBy(dx: -0.01, dy: -0.01).contains(CGPoint(x: $0.box.midX, y: $0.box.midY)) }
            if let line = inside.min(by: { distance(point, $0.box) < distance(point, $1.box) }), let label = label(of: line, near: point) {
                return Hit(label: label, box: line.box, control: control)
            }
        }
        // 2. The line under the click, or the nearest one within reach.
        let near = text.lines
            .map { ($0, distance(point, $0.box)) }
            .filter { $0.1 <= reach }
            .min { $0.1 < $1.1 }
        guard let (line, _) = near, let label = label(of: line, near: point) else { return nil }
        let control = TargetFinder.control(around: line.box, in: text.controls)
        return Hit(label: label, box: line.box, control: control)
    }

    /// Where a click was, in words: "Click at the bottom right." For a click with nothing readable near it.
    public static func positional(_ p: CGPoint, verb: String = "Click") -> String {
        let v = p.y < 0.33 ? "top" : (p.y > 0.67 ? "bottom" : "middle")
        let h = p.x < 0.33 ? "left" : (p.x > 0.67 ? "right" : "")
        if v == "middle" && h.isEmpty { return "\(verb) in the middle of the window" }
        return "\(verb) at the \(v)\(h.isEmpty ? "" : " " + h)"
    }

    /// "Click Save", or "Click in Safari" when nothing readable is near the click, or "Click here".
    public static func caption(at point: CGPoint, in text: ShotText, app: String?, verb: String = "Click") -> String {
        if let hit = hit(at: point, in: text) { return "\(verb) \(hit.label)" }
        if let app, !app.trimmingCharacters(in: .whitespaces).isEmpty { return "\(verb) in \(app)" }
        return "\(verb) here"
    }

    // MARK: Helpers

    /// Distance from a point to a box; 0 inside it.
    static func distance(_ p: CGPoint, _ r: CGRect) -> CGFloat {
        let dx = max(r.minX - p.x, 0, p.x - r.maxX)
        let dy = max(r.minY - p.y, 0, p.y - r.maxY)
        return hypot(dx, dy)
    }

    /// The words of a line to use as a label: the whole line when it is short, else the words around the
    /// click (a link inside a sentence). Punctuation at the ends is dropped; nil when nothing readable is left.
    static func label(of line: ReadLine, near point: CGPoint) -> String? {
        // Icons read as text ("‹›", "⌄", "•") at either end are not part of the label.
        var words = line.words.map(\.text)
        func readable(_ w: String) -> Bool { w.contains { $0.isLetter || $0.isNumber } }
        while let first = words.first, !readable(first) { words.removeFirst() }
        while let last = words.last, !readable(last) { words.removeLast() }
        guard !words.isEmpty else { return nil }
        if words.count > maxWords {
            let all = line.words.filter { readable($0.text) }
            let nearest = all.indices.min { distance(point, all[$0].box) < distance(point, all[$1].box) } ?? 0
            // Up to three words, centred on the one clicked: enough for "privacy policy" or "Learn more".
            let lo = max(0, nearest - 1), hi = min(all.count, nearest + 2)
            words = all[lo..<hi].map(\.text)
        }
        let joined = words.joined(separator: " ")
            .trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ".,;:!?\"“”'()[]•·|")))
        let trimmed = tidyLabel(joined.split(separator: " ").prefix(maxWords).joined(separator: " "))
        return trimmed.contains(where: { $0.isLetter || $0.isNumber }) ? trimmed : nil
    }

    /// Text recognition's stray marks taken out of a label: pieces with no letter or digit ("%", "|"), and a lone
    /// letter at either end when there are real words ("Create % e" from a button's icon → "Create").
    public static func tidyLabel(_ label: String) -> String {
        var words = label.split(separator: " ").map(String.init).filter { $0.contains { $0.isLetter || $0.isNumber } }
        // Words cut from the middle of a longer line: no "and" or "the" hanging at either end, no trailing comma.
        let joiners: Set<String> = ["and", "or", "the", "a", "an", "of", "to", "with", "for", "in", "on", "at", "by"]
        if words.count > 2 {
            while words.count > 1, let last = words.last, joiners.contains(last.lowercased().trimmingCharacters(in: .punctuationCharacters)) || (last.count == 1 && last.first!.isUppercase) { words.removeLast() }
            while words.count > 1, let first = words.first, joiners.contains(first.lowercased()) { words.removeFirst() }
            if let last = words.last { words[words.count - 1] = last.trimmingCharacters(in: CharacterSet(charactersIn: ",;:")) }
        }
        func stray(_ w: String) -> Bool { w.count == 1 && w.first!.isLetter && w != "I" && w != "A" }
        if words.count > 1 {
            while words.count > 1, let last = words.last, stray(last) { words.removeLast() }
            while words.count > 1, let first = words.first, stray(first) { words.removeFirst() }
        }
        return words.joined(separator: " ")
    }
}
