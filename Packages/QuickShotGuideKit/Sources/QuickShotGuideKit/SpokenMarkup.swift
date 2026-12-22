import Foundation
import CoreGraphics

// Spoken markup: "circle Save in red, number it two, blur the email" becomes marks and blurs on the
// screenshot, and "Tap Refund" can mark Refund by itself. Everything here is plain logic over the text
// already read from the screenshot on the device; nothing is sent anywhere.

/// One word read from a screenshot, with its box in the screenshot's unit space (0...1, top-left origin).
public struct ReadWord: Sendable, Equatable {
    public var text: String
    public var box: CGRect
    public init(_ text: String, _ box: CGRect) { self.text = text; self.box = box }
}

/// One line of text read from a screenshot.
public struct ReadLine: Sendable, Equatable {
    public var words: [ReadWord]
    public var box: CGRect
    public var text: String { words.map(\.text).joined(separator: " ") }

    public init(words: [ReadWord]) {
        self.words = words
        box = words.dropFirst().reduce(words.first?.box ?? .zero) { $0.union($1.box) }
    }

    /// How wide a character is likely to be, next to an average one, in the proportional type screens use.
    static func width(_ c: Character) -> CGFloat {
        if "iIl.,:;'|!·•".contains(c) { return 0.45 }
        if "fjrt()[]-\"".contains(c) { return 0.6 }
        if "mwMW@".contains(c) { return 1.5 }
        if c.isUppercase || c.isNumber || "$#%&".contains(c) { return 1.15 }
        return 1
    }

    /// A line whose word boxes are not known: the line's box is shared out by the likely width of each word.
    /// (Vision gives an accurate box for a whole line; its boxes for parts of a line are rougher than this.)
    public init(_ text: String, box: CGRect) {
        let parts = text.split(separator: " ").map(String.init)
        let space: CGFloat = 0.5
        let widths = parts.map { $0.reduce(CGFloat(0)) { $0 + ReadLine.width($1) } }
        let total = max(0.001, widths.reduce(0, +) + space * CGFloat(max(0, parts.count - 1)))
        var x = box.minX
        var made: [ReadWord] = []
        for (p, w) in zip(parts, widths) {
            let wide = box.width * w / total
            made.append(ReadWord(p, CGRect(x: x, y: box.minY, width: wide, height: box.height)))
            x += wide + box.width * space / total
        }
        words = made
        self.box = box
    }
}

/// What was read from one screenshot: its lines of text and the box-shaped controls found in it.
public struct ShotText: Sendable, Equatable {
    public var lines: [ReadLine]
    public var controls: [CGRect]
    /// The screenshot's width over its height: a round mark is this much taller in unit space than it is wide.
    public var aspect: CGFloat
    public init(lines: [ReadLine] = [], controls: [CGRect] = [], aspect: CGFloat = 1) {
        self.lines = lines; self.controls = controls; self.aspect = aspect > 0 ? aspect : 1
    }
    public static let empty = ShotText()
    /// Everything a tap on the screenshot could mean.
    public var targets: [CGRect] { lines.map(\.box) + controls }
}

/// The mark Quick Shot Guide adds by itself to the thing a step names ("Tap Refund").
public enum AutoMark: String, Codable, Sendable, CaseIterable {
    case off, box, circle, highlight, click, number

    public var kind: MarkKind? {
        switch self {
        case .off: nil
        case .box: .box
        case .circle: .circle
        case .highlight: .highlight
        case .click: .click
        case .number: .number
        }
    }
}

/// How the person likes their marks.
public struct MarkPreferences: Sendable, Equatable {
    /// The mark added to the thing a step names; `.off` adds none.
    public var auto: AutoMark
    /// The colour for new marks, as six hex digits; empty means the look's own.
    public var colorHex: String
    /// Whether spoken markup ("circle Save in red") is followed.
    public var spoken: Bool
    public init(auto: AutoMark = .box, colorHex: String = "", spoken: Bool = true) {
        self.auto = auto; self.colorHex = colorHex; self.spoken = spoken
    }
}

/// One thing asked for out loud.
public struct MarkRequest: Sendable, Equatable {
    public enum Action: Sendable, Equatable { case mark(MarkKind), blur, recolor }
    public var action: Action
    /// The words naming the thing; empty means "it" (the thing just marked, or the thing the step names).
    public var target: String
    public var colorHex: String?
    public var number: Int?
    /// Plainly markup ("circle …", "blur …"): taken out of the caption even when the thing is not found.
    /// Otherwise ("highlight …") the words stay in the caption unless the thing is found on the screenshot.
    public var certain: Bool
    /// The thing was named with "the" ("blur the total"): for a blur, that means the value beside the label.
    public var named: Bool
}

/// What following the spoken markup produced.
public struct MarkPlan: Sendable, Equatable {
    /// The caption with the markup instructions taken out.
    public var caption: String
    public var marks: [Mark]
    public var blurs: [CGRect]
    /// Things asked for that were not found on the screenshot.
    public var missed: [String]
    public var isEmpty: Bool { marks.isEmpty && blurs.isEmpty }
}

// MARK: Finding the thing that was named

public enum TargetFinder {
    public struct Hit: Sendable, Equatable {
        public var box: CGRect
        public var line: Int
        public var words: Range<Int>
        public var score: Double
        /// The words are the whole of their line: a button's label or a row's title, not part of a sentence.
        public var whole: Bool
    }

    /// Letters and digits only, lower case, accents folded: "Wi-Fi" and "wifi" are the same word.
    public static func norm(_ s: String) -> String {
        let folded = s.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil).lowercased()
        return String(String.UnicodeScalarView(folded.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }))
    }

    static func distance(_ a: String, _ b: String) -> Int {
        let x = Array(a), y = Array(b)
        if x.isEmpty { return y.count }
        if y.isEmpty { return x.count }
        var row = Array(0...y.count)
        for i in 1...x.count {
            var previous = row[0]
            row[0] = i
            for j in 1...y.count {
                let cost = x[i - 1] == y[j - 1] ? 0 : 1
                let next = min(row[j] + 1, row[j - 1] + 1, previous + cost)
                previous = row[j]
                row[j] = next
            }
        }
        return row[y.count]
    }

    /// The place on the screenshot these words most plainly mean. `fuzzy` forgives a plural or one wrong
    /// letter (a slip of the recogniser); without it only the same words count. `focus` is where the person
    /// pointed (the click, or the middle of the area they dragged over): when the same words are on the
    /// screenshot more than once and neither is plainly the button, the one nearest it wins.
    public static func find(_ phrase: String, in text: ShotText, fuzzy: Bool = true, focus: CGPoint? = nil) -> Hit? {
        let want = phrase.split(whereSeparator: { $0 == " " || $0 == "\n" }).map { norm(String($0)) }.filter { !$0.isEmpty }.joined()
        guard want.count >= 2 else { return nil }
        var best: Hit?
        for (li, line) in text.lines.enumerated() {
            let ws = line.words.map { norm($0.text) }
            let filled = max(1, ws.filter { !$0.isEmpty }.count)
            for a in ws.indices where !ws[a].isEmpty {
                var run = ""
                for b in a..<min(ws.count, a + 8) {
                    run += ws[b]
                    if run.count > want.count + 2 { break }
                    var quality = 0.0
                    if run == want { quality = 1 }
                    else if fuzzy, run == want + "s" || run + "s" == want { quality = 0.8 }
                    else if fuzzy, want.count >= 5, abs(run.count - want.count) <= 1, distance(run, want) <= 1 { quality = 0.7 }
                    guard quality > 0 else { continue }
                    let matched = ws[a...b].filter { !$0.isEmpty }.count
                    // A whole line's box is exact; part of a line is worked out from its words.
                    let box = matched == filled ? line.box : line.words[a...b].dropFirst().reduce(line.words[a].box) { $0.union($1.box) }
                    // The words alone on their line (a button, a row's title) beat the same words inside a sentence,
                    // and a label with a button or row drawn round it beats bare text. Then bigger type, then higher up:
                    // the same word is often a row, a figure further down and a tab at the bottom.
                    let whole = matched == filled
                    let inControl = whole && control(around: box, in: text.controls) != nil
                    var score = quality * 10 + (whole ? 3 : Double(matched) / Double(filled)) + (inControl ? 1.5 : 0)
                        + min(Double(box.height) * 10, 1)
                    if let focus {
                        score -= Double(hypot(box.midX - focus.x, box.midY - focus.y)) * 3
                    } else {
                        score -= Double(box.minY) * 0.3
                    }
                    if score > (best?.score ?? -100) { best = Hit(box: box, line: li, words: a..<(b + 1), score: score, whole: whole) }
                }
            }
        }
        return best
    }

    /// The button or field drawn round a piece of text, when there is one that fits it closely.
    public static func control(around box: CGRect, in controls: [CGRect]) -> CGRect? {
        let centre = CGPoint(x: box.midX, y: box.midY)
        let area = max(box.width * box.height, 0.000001)
        return controls
            .filter { $0.contains(centre) && $0.width >= box.width * 0.9 && $0.height >= box.height * 0.9
                && $0.height <= max(box.height * 5, 0.03) && $0.width <= 0.96 && $0.width * $0.height <= max(area * 60, 0.002) }
            .min { $0.width * $0.height < $1.width * $1.height }
    }
}

// MARK: Understanding what was said

public enum SpokenMarkup {
    static let colours: [String: String] = [
        "red": "FF3B30", "yellow": "FFCC00", "green": "34C759", "blue": "0A84FF", "black": "111114",
        "white": "FFFFFF", "orange": "FF9500", "purple": "AF52DE", "pink": "FF2D55",
    ]
    static let numbers: [String: Int] = [
        "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10,
        "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16, "seventeen": 17,
        "eighteen": 18, "nineteen": 19, "twenty": 20,
    ]
    static let shapes: [String: MarkKind] = [
        "circle": .circle, "ring": .circle, "box": .box, "rectangle": .box, "square": .box, "outline": .box, "border": .box,
        "highlight": .highlight, "arrow": .arrow, "spotlight": .spotlight, "click marker": .click, "marker": .click,
        "number": .number,
    ]
    static let colourPattern = "(red|yellow|green|blue|black|white|orange|purple|pink)"
    /// Words that carry a colour by what they mean: a warning is red, the thing to do is green, a tip yellow, info blue.
    static let meanings: [(pattern: String, hex: String)] = [
        ("important|warning|careful|don'?t|do not", "FF3B30"),
        ("click here|do this|this one|correct", "34C759"),
        ("note|tip|heads up", "FFCC00"),
        ("info|optional", "0A84FF"),
    ]
    static let meaningPattern = "(important|warning|careful|don'?t|do not|click here|do this|this one|correct|note|tip|heads up|info|optional)"

    /// The colour a meaning word stands for: "warning" → red.
    public static func meaningColour(_ word: String?) -> String? {
        guard let word = word?.lowercased() else { return nil }
        return meanings.first { groups("^(?:\($0.pattern))$", word) != nil }?.hex
    }
    static let numberPattern = "(\\d{1,2}|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|thirteen|fourteen|fifteen|sixteen|seventeen|eighteen|nineteen|twenty)"
    static let shapePattern = "(click marker|circle|ring|box|rectangle|square|outline|border|highlight|arrow|spotlight|marker|number)"
    static let pronouns: Set<String> = ["it", "that", "this", "there", "here", "one", "that one", "this one"]

    static func groups(_ pattern: String, _ s: String) -> [String?]? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let whole = NSRange(s.startIndex..., in: s)
        guard let m = re.firstMatch(in: s, options: [], range: whole) else { return nil }
        return (0..<m.numberOfRanges).map { i in
            let r = m.range(at: i)
            return r.location == NSNotFound ? nil : Range(r, in: s).map { String(s[$0]) }
        }
    }

    static func number(_ s: String?) -> Int? {
        guard let s = s?.lowercased() else { return nil }
        return Int(s) ?? numbers[s]
    }

    static func colour(_ s: String?) -> String? { s.flatMap { colours[$0.lowercased()] } }

    /// "the Save button" → ("Save", named: true); "it" → ("", false).
    static func target(_ raw: String) -> (words: String, named: Bool) {
        var t = raw.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".,;:!?\"“”'")))
        var named = false
        if let g = groups("^(the|that|this|a|an|my|your)\\s+(.+)$", t), let rest = g[2] {
            named = g[1]?.lowercased() == "the"
            t = rest
        }
        if pronouns.contains(t.lowercased()) { return ("", false) }
        return (t, named)
    }

    /// "Save button" → "Save": the name without the kind of thing it is, tried when the full words are not
    /// on the screenshot ("Damaged item" is a name; "the Save button" is a button called Save).
    static func withoutKind(_ target: String) -> String? {
        groups("^(.+?)\\s+(button|field|link|tab|icon|menu|option|row|checkbox|check box|label|text|word|words|line|item|section|heading|title)$", target)?[1]
    }

    /// The named thing on the screenshot: by its full words, then without the kind of thing it is.
    /// "Create PRI" read off a split button whose divider looks like an I, when "Create PR" was said: the
    /// stray last character goes. Only when the label is the named words plus one character.
    static func trimmingStrayTail(_ label: String?, named target: String) -> String? {
        guard var label else { return nil }
        let want = TargetFinder.norm(target), got = TargetFinder.norm(label)
        if !want.isEmpty, got.count == want.count + 1, got.hasPrefix(want), let last = label.last, "I|1!".contains(last) {
            label.removeLast()
        }
        return label
    }

    static func locate(_ target: String, in text: ShotText, focus: CGPoint? = nil) -> TargetFinder.Hit? {
        // The click landed on these words: that place, even when the same words are elsewhere and look more like a button.
        if let focus, let pointed = ClickCaption.hit(at: focus, in: text), let li = text.lines.firstIndex(where: { $0.box == pointed.box }) {
            let one = ShotText(lines: [text.lines[li]], controls: text.controls, aspect: text.aspect)
            if var hit = TargetFinder.find(target, in: one) ?? withoutKind(target).flatMap({ TargetFinder.find($0, in: one) }) {
                hit.line = li
                return hit
            }
        }
        func find(_ s: String) -> TargetFinder.Hit? { TargetFinder.find(s, in: text, focus: focus) }
        if let hit = find(target) ?? withoutKind(target).flatMap(find) { return hit }
        // Dictation noise in front of the name ("and create PR", "uh the Save button"): try again without it.
        guard let g = groups("^(?:(?:and|the|on|uh|um|er|a|an)\\s+)+(.+)$", target), let rest = g[1] else { return nil }
        return find(rest) ?? withoutKind(rest).flatMap(find)
    }

    /// The words of a found thing as they are written on the screenshot ("Create PR", not "create pr").
    static func label(of hit: TargetFinder.Hit, in text: ShotText) -> String {
        let words = text.lines[hit.line].words[hit.words].map(\.text).joined(separator: " ")
        return words.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".,;:!?\"“”'()[]")))
    }

    /// One clause of what was said, read as markup; nil when it is ordinary caption words.
    public static func request(_ clause: String) -> MarkRequest? {
        var s = clause.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".,;:!?")))
        if let g = groups("^(?:(?:and|then|also|now|please|okay|ok|so)\\s+)+(.+)$", s), let rest = g[1] { s = rest }
        guard !s.isEmpty else { return nil }
        let c = colourPattern, n = numberPattern, m = meaningPattern

        // A meaning as the colour: "circle Save as a warning", "box it as important" → "… in red".
        if let g = groups("^(.+?)\\s+(?:as|for)\\s+(?:an?\\s+)?\(m)$", s), let head = g[1], let hex = meaningColour(g[2]),
           let name = colours.first(where: { $0.value == hex })?.key, request(head) != nil {
            s = "\(head) in \(name)"
        }
        // A meaning on its own is markup too: "warning here", "tip on Save", "this one", "click here".
        if let g = groups("^\(m)(?:\\s+(here|there|this|that|it))?$", s), let word = g[1]?.lowercased(),
           g[2] != nil || ["click here", "do this", "this one"].contains(word) {
            return MarkRequest(action: .mark(.box), target: "", colorHex: meaningColour(word), number: nil, certain: true, named: false)
        }
        if let g = groups("^\(m)\\s+(?:on|at|around|over|for)\\s+(.+)$", s), let what = g[2] {
            let t = target(what)
            return MarkRequest(action: .mark(.box), target: t.words, colorHex: meaningColour(g[1]), number: nil, certain: true, named: t.named)
        }
        // Badges: "number this", "badge it 3", "badge Save", "number here".
        if let g = groups("^(?:number|badge)\\s+(?:this|that|it|here|there)(?:\\s+(?:as\\s+)?(?:number\\s+)?\(n))?$", s) {
            return MarkRequest(action: .mark(.number), target: "", colorHex: nil, number: number(g[1]), certain: true, named: false)
        }
        if let g = groups("^badge\\s+(.+?)(?:\\s+(?:as\\s+)?(?:number\\s+)?\(n))?$", s), let what = g[1] {
            let t = target(what)
            return MarkRequest(action: .mark(.number), target: t.words, colorHex: nil, number: number(g[2]), certain: true, named: t.named)
        }

        // "put a red circle around Save", "draw a box round the total", "add number two on Send"
        if let g = groups("^(?:put|draw|add|make|place|drop)\\s+(?:(?:a|an|the)\\s+)?(?:\(c)\\s+)?\(shapePattern)(?:\\s+\(n))?\\s+(?:around|round|on|over|to|at|pointing to|pointing at|next to|by|beside)\\s+(.+?)(?:\\s+(?:in|with)\\s+\(c))?$", s),
           let shape = g[2].flatMap({ shapes[$0.lowercased()] }), let what = g[4] {
            let t = target(what)
            return MarkRequest(action: .mark(shape), target: t.words, colorHex: colour(g[1]) ?? colour(g[5]), number: number(g[3]), certain: true, named: t.named)
        }
        // "red circle around Save", "a red box around the total", "arrow to Refund": the same with no verb.
        if let g = groups("^(?:(?:a|an)\\s+)?(?:\(c)\\s+)?(circle|ring|box|rectangle|square|outline|border|arrow|spotlight|click marker|marker)\\s+(?:around|round|on|over|to|at|pointing to|pointing at)\\s+(.+?)(?:\\s+(?:in|with)\\s+\(c))?$", s),
           let shape = g[2].flatMap({ shapes[$0.lowercased()] }), let what = g[3] {
            let t = target(what)
            return MarkRequest(action: .mark(shape), target: t.words, colorHex: colour(g[1]) ?? colour(g[4]), number: nil, certain: true, named: t.named)
        }
        // "circle Save in red", "box the total", "spotlight the sidebar"
        if let g = groups("^(circle|box|outline|spotlight)\\s+(.+?)(?:\\s+(?:in|with)\\s+\(c))?$", s),
           let shape = g[1].flatMap({ shapes[$0.lowercased()] }), let what = g[2] {
            let t = target(what)
            return MarkRequest(action: .mark(shape), target: t.words, colorHex: colour(g[3]), number: nil, certain: true, named: t.named)
        }
        // "highlight the due date": could also be an instruction to the reader, so it only counts when found.
        if let g = groups("^highlight\\s+(.+?)(?:\\s+(?:in|with)\\s+\(c))?$", s), let what = g[1] {
            let t = target(what)
            return MarkRequest(action: .mark(.highlight), target: t.words, colorHex: colour(g[2]), number: nil, certain: t.words.isEmpty, named: t.named)
        }
        // "point to Save", "arrow to the total"
        if let g = groups("^(?:point|arrow)\\s+(?:an\\s+arrow\\s+)?(?:to|at)\\s+(.+?)(?:\\s+(?:in|with)\\s+\(c))?$", s), let what = g[1] {
            let t = target(what)
            return MarkRequest(action: .mark(.arrow), target: t.words, colorHex: colour(g[2]), number: nil, certain: true, named: t.named)
        }
        // "arrow here", "point there", "arrow to this": the thing pointed at.
        if let g = groups("^(?:point|arrow)(?:\\s+(?:to|at))?\\s+(?:here|there|this|that|it)(?:\\s+(?:in|with)\\s+\(c))?$", s) {
            return MarkRequest(action: .mark(.arrow), target: "", colorHex: colour(g[1]), number: nil, certain: true, named: false)
        }
        // "number it two", "number Save 3", "label the total as 2", "make it number two"
        if let g = groups("^(?:make|call)\\s+(?:it|that|this)\\s+number\\s+\(n)$", s) {
            return MarkRequest(action: .mark(.number), target: "", colorHex: nil, number: number(g[1]), certain: true, named: false)
        }
        if let g = groups("^(?:number|label)\\s+(.+?)\\s+(?:as\\s+|with\\s+)?(?:number\\s+)?\(n)$", s), let what = g[1] {
            let t = target(what)
            return MarkRequest(action: .mark(.number), target: t.words, colorHex: nil, number: number(g[2]), certain: t.words.isEmpty, named: t.named)
        }
        // "blur the email", "blur out Dana Reyes", "hide the total"
        if let g = groups("^(blur|redact|hide|cover)\\s+(?:out\\s+|up\\s+)?(.+)$", s), let verb = g[1]?.lowercased(), let what = g[2] {
            let t = target(what)
            return MarkRequest(action: .blur, target: t.words, colorHex: nil, number: nil, certain: verb == "blur" || verb == "redact", named: t.named)
        }
        // "make it blue", "in red"
        if let g = groups("^(?:make\\s+(?:it|that|this)\\s+|colou?r\\s+(?:it|that|this)\\s+|in\\s+)\(c)$", s) {
            return MarkRequest(action: .recolor, target: "", colorHex: colour(g[1]), number: nil, certain: true, named: false)
        }
        return nil
    }

    /// Whether any part of what was said is markup, so the screenshot is only read when there is a reason to.
    public static func asksForMarkup(_ spoken: String) -> Bool {
        clauses(spoken).contains { request($0.body) != nil }
    }

    /// A shape word said on its own, then the thing: "Circle, create PR in red", "circle and Save", "box uh the total".
    /// The recogniser puts a comma or a filler word after the pause, which would leave a bare "Circle" as its own
    /// clause. Only at the start of what was said or of a sentence or clause, never after "the" ("click the circle, then …"
    /// is untouched because "circle" does not start a clause there).
    static func joiningBareShape(_ spoken: String) -> String {
        guard let re = try? NSRegularExpression(pattern: "(^|[.!?;,]\\s*|\\b(?:and|then)\\s+)(circle|box|outline|spotlight|highlight|blur)(?:\\s*,\\s*|\\s+(?:and|on|uh|um|er)\\s+(?:(?:uh|um|er)\\s+)?)", options: [.caseInsensitive]) else { return spoken }
        let joined = re.stringByReplacingMatches(in: spoken, range: NSRange(spoken.startIndex..., in: spoken), withTemplate: "$1$2 ")
        // The same for a meaning word: "Important, this." is one piece of markup.
        guard let meaning = try? NSRegularExpression(pattern: "(^|[.!?;,]\\s*)(important|warning|careful|note|tip|heads up|info|optional|correct)\\s*,\\s*(here|there|this|that)\\b", options: [.caseInsensitive]) else { return joined }
        return meaning.stringByReplacingMatches(in: joined, range: NSRange(joined.startIndex..., in: joined), withTemplate: "$1$2 $3")
    }

    /// What was said, cut where one instruction ends and the next begins. Each piece keeps the
    /// separator that came before it, so the caption can be put back exactly as it was said.
    static func clauses(_ said: String) -> [(lead: String, body: String)] {
        let spoken = joiningBareShape(said)
        // The recogniser often leaves out the comma: "Click Create PR circle it in red" is cut before "circle",
        // unless a word like "the", "to" or a colour says it belongs to what came before ("Click the circle icon", "open the Box app").
        let markupStart = "(?<!\\bthe|\\ba|\\ban|\\bthis|\\bthat|\\bmy|\\byour|\\bto|\\bred|\\byellow|\\bgreen|\\bblue|\\bblack|\\bwhite|\\borange|\\bpurple|\\bpink)\\s+(?=(?:circle|box|outline|spotlight|blur|redact|highlight|point to|arrow to|put a|draw a|number it)\\b)"
        guard let re = try? NSRegularExpression(pattern: "(?<=[.!?])\\s+|\\s*[,;]\\s*(?:(?:and|then)\\s+)*|\\s+and\\s+then\\s+|\\s+then\\s+|\\s+and\\s+|" + markupStart, options: [.caseInsensitive]) else {
            return [(lead: "", body: spoken)]
        }
        var out: [(lead: String, body: String)] = []
        var at = spoken.startIndex
        var lead = ""
        for m in re.matches(in: spoken, options: [], range: NSRange(spoken.startIndex..., in: spoken)) {
            guard let r = Range(m.range, in: spoken), r.lowerBound >= at else { continue }
            out.append((lead: lead, body: String(spoken[at..<r.lowerBound])))
            lead = String(spoken[r])
            at = r.upperBound
        }
        out.append((lead: lead, body: String(spoken[at...])))
        return out.filter { !$0.body.isEmpty }
    }

    static let verbs: Set<String> = ["click", "tap", "press", "select", "choose", "pick", "open", "hit", "check", "uncheck",
                                     "toggle", "enable", "disable", "find"]
    static let verbPairs: Set<String> = ["go to", "switch to", "turn on", "turn off", "head to", "navigate to", "scroll to", "look for"]
    static let stops: Set<String> = ["and", "then", "to", "in", "on", "at", "for", "from", "so", "button", "tab", "link", "menu",
                                     "icon", "field", "option", "you", "your", "it", "that", "if", "when", "which", "again",
                                     "with", "under", "next", "before", "after", "until", "or"]

    /// The things a caption tells the reader to act on, last first, each as its most likely wordings
    /// (longest first): "Open Counter and tap Orders" → [["Orders"], ["Counter"]].
    public static func namedThings(in caption: String) -> [[String]] {
        let raw = caption.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init)
        func bare(_ w: String) -> String { w.trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?\"“”'()")) }
        var found: [[String]] = []
        var i = 0
        while i < raw.count {
            let one = bare(raw[i]).lowercased()
            let two = i + 1 < raw.count ? one + " " + bare(raw[i + 1]).lowercased() : ""
            var start: Int?
            if verbPairs.contains(two) { start = i + 2 } else if verbs.contains(one) { start = i + 1 }
            guard var j = start else { i += 1; continue }
            if j < raw.count, ["on", "the", "a", "an", "your", "my"].contains(bare(raw[j]).lowercased()) { j += 1 }
            if j < raw.count, ["the", "a", "an", "your", "my"].contains(bare(raw[j]).lowercased()) { j += 1 }
            var words: [String] = []
            while j < raw.count, words.count < 5 {
                let w = bare(raw[j])
                if w.isEmpty || stops.contains(w.lowercased()) || verbs.contains(w.lowercased()) { break }
                words.append(w)
                let ended = raw[j].last.map { ".,;:!?".contains($0) } ?? false
                j += 1
                if ended { break }
            }
            if !words.isEmpty {
                found.append((1...words.count).reversed().map { words.prefix($0).joined(separator: " ") })
            }
            i = max(j, i + 1)
        }
        return found.reversed()
    }

    // MARK: Making the marks

    static let unit = CGRect(x: 0, y: 0, width: 1, height: 1)

    /// A mark of this kind on a found thing.
    /// `avoiding`: the screenshot's lines of text, so a number or an arrow is not drawn over other words.
    public static func mark(_ kind: MarkKind, on box: CGRect, color: String?, number: Int?, avoiding: [CGRect] = [], aspect: CGFloat = 1) -> Mark {
        let hex = (color?.isEmpty ?? true) ? nil : color
        func corners(_ r: CGRect) -> Mark {
            let c = r.intersection(unit)
            return Mark(kind: kind, start: c.origin, end: CGPoint(x: c.maxX, y: c.maxY), color: hex)
        }
        switch kind {
        case .box, .spotlight:
            return corners(SnapGeometry.padded(box))
        case .highlight:
            return corners(box.insetBy(dx: -0.004, dy: -0.003))
        case .circle:
            // An ellipse has to stand well clear of the words to go round them.
            return corners(box.insetBy(dx: -max(0.012, box.width * 0.16), dy: -max(0.010, box.height * 0.5)))
        case .click:
            return Mark(kind: .click, start: CGPoint(x: box.midX, y: box.midY), color: hex)
        case .number:
            // Beside the thing, on the first side where the badge covers no other words.
            // The badge is about a twentieth of the screenshot's width across, and round, so taller in unit space
            // on a wide screenshot.
            let rx: CGFloat = 0.028, ry = 0.028 * aspect
            let gx = rx + 0.012, gy = ry + 0.012 * aspect
            let spots = [CGPoint(x: box.minX - gx, y: box.midY), CGPoint(x: box.maxX + gx, y: box.midY),
                         CGPoint(x: box.midX, y: box.minY - gy), CGPoint(x: box.midX, y: box.maxY + gy),
                         CGPoint(x: box.minX - gx * 0.8, y: box.minY - gy * 0.8), CGPoint(x: box.maxX + gx * 0.8, y: box.minY - gy * 0.8)]
            // How much of other words a badge here would cover; nil when it would hang off the screenshot.
            func covered(_ p: CGPoint) -> CGFloat? {
                guard p.x >= rx, p.x <= 1 - rx, p.y >= ry, p.y <= 1 - ry else { return nil }
                let badge = CGRect(x: p.x - rx, y: p.y - ry, width: rx * 2, height: ry * 2)
                return avoiding.reduce(0) { sum, r in
                    let i = r.intersection(badge)
                    return sum + (i.isNull ? 0 : i.width * i.height)
                }
            }
            let below = [CGPoint(x: box.minX - gx * 0.8, y: box.maxY + gy * 0.8), CGPoint(x: box.maxX + gx * 0.8, y: box.maxY + gy * 0.8)]
            var best: (spot: CGPoint, cover: CGFloat)?
            for spot in spots + below {
                guard let cover = covered(spot) else { continue }
                if cover == 0 { best = (spot, 0); break }
                if cover < (best?.cover ?? .greatestFiniteMagnitude) { best = (spot, cover) }
            }
            let fallback = CGPoint(x: min(max(box.minX - gx, rx), 1 - rx), y: min(max(box.midY, ry), 1 - ry))
            return Mark(kind: .number, start: best?.spot ?? fallback, number: number ?? 1, color: hex)
        case .arrow:
            // Pointing at a corner, from the first side where the arrow crosses no other words.
            let reach: CGFloat = 0.10, off: CGFloat = 0.006
            let reachY = min(0.16, reach * max(aspect, 0.5))
            let corners: [(end: CGPoint, dx: CGFloat, dy: CGFloat)] = [
                (CGPoint(x: box.maxX + off, y: box.maxY + off), 1, 1), (CGPoint(x: box.minX - off, y: box.maxY + off), -1, 1),
                (CGPoint(x: box.maxX + off, y: box.minY - off), 1, -1), (CGPoint(x: box.minX - off, y: box.minY - off), -1, -1),
            ]
            func start(_ c: (end: CGPoint, dx: CGFloat, dy: CGFloat)) -> CGPoint { CGPoint(x: c.end.x + c.dx * reach, y: c.end.y + c.dy * reachY) }
            func free(_ c: (end: CGPoint, dx: CGFloat, dy: CGFloat)) -> Bool {
                let s = start(c)
                guard s.x >= 0.02, s.x <= 0.98, s.y >= 0.02, s.y <= 0.98 else { return false }
                let path = CGRect(x: min(s.x, c.end.x), y: min(s.y, c.end.y), width: abs(s.x - c.end.x), height: abs(s.y - c.end.y)).insetBy(dx: 0.01, dy: 0.01)
                return !avoiding.contains { $0.intersects(path) && !$0.intersects(box) }
            }
            let chosen = corners.first(where: free) ?? (box.maxX < 0.82 && box.maxY < 0.84 ? corners[0] : corners[3])
            let s = start(chosen)
            return Mark(kind: .arrow, start: CGPoint(x: min(max(s.x, 0.02), 0.98), y: min(max(s.y, 0.02), 0.98)), end: chosen.end, color: hex)
        case .text:
            return Mark(kind: .text, start: CGPoint(x: box.minX, y: max(0.02, box.minY - 0.03)), text: "", color: hex)
        }
    }

    static func blurBox(_ r: CGRect) -> CGRect {
        r.insetBy(dx: -0.006, dy: -max(0.004, r.height * 0.2)).intersection(unit)
    }

    static let kindsByName: [(words: [String], kind: SensitiveText.Kind)] = [
        (["email", "emailaddress", "emails", "emailaddresses"], .email),
        (["phone", "phonenumber", "phonenumbers", "number", "telephone"], .phone),
        (["card", "cardnumber", "creditcard", "creditcardnumber"], .card),
        (["ssn", "social", "socialsecuritynumber"], .ssn),
    ]

    /// The boxes to blur for "blur <target>".
    static func blurs(for request: MarkRequest, in text: ShotText) -> [CGRect] {
        let key = TargetFinder.norm(request.target)
        // A kind of private detail: every one of them on the screenshot.
        if let kind = kindsByName.first(where: { $0.words.contains(key) })?.kind {
            var out: [CGRect] = []
            for line in text.lines {
                let string = line.text
                for match in SensitiveText.matches(in: string) where match.kind == kind {
                    // Which words the match covers: words are joined by single spaces in `string`.
                    var offset = 0
                    var box: CGRect?
                    let lower = string.distance(from: string.startIndex, to: match.range.lowerBound)
                    let upper = string.distance(from: string.startIndex, to: match.range.upperBound)
                    for w in line.words {
                        let end = offset + w.text.count
                        if end > lower && offset < upper { box = box.map { $0.union(w.box) } ?? w.box }
                        offset = end + 1
                    }
                    if let box { out.append(blurBox(box)) }
                }
            }
            if !out.isEmpty { return out }
        }
        guard let hit = locate(request.target, in: text) else { return [] }
        guard request.named else { return [blurBox(hit.box)] }
        // "the total": the value beside the label. First the rest of its own line, then whatever sits to its right.
        let line = text.lines[hit.line]
        let after = line.words[hit.words.upperBound...].filter { !TargetFinder.norm($0.text).isEmpty }
        if let first = after.first {
            return [blurBox(after.dropFirst().reduce(first.box) { $0.union($1.box) })]
        }
        let band = hit.box.insetBy(dx: 0, dy: -hit.box.height * 0.4)
        let beside = text.lines.enumerated()
            .filter { $0.offset != hit.line && $0.element.box.minX >= hit.box.maxX && $0.element.box.midY >= band.minY && $0.element.box.midY <= band.maxY }
            .min { $0.element.box.minX < $1.element.box.minX }
        return [blurBox(beside?.element.box ?? hit.box)]
    }

    /// Follows what was said over one screenshot.
    /// - Parameters:
    ///   - nextNumber: the number the next number mark should carry.
    ///   - hasClick: the step already shows where to click (Shoot on Every Click), so no mark is added by itself.
    ///   - focus: where the person pointed, in unit space: the click, or the middle of the area they dragged over.
    ///     Picks between the same words found more than once.
    ///   - actVerb: the word a caption made from markup alone starts with ("Click" on a Mac, "Tap" on iPhone).
    public static func plan(spoken: String, text: ShotText, preferences: MarkPreferences, nextNumber: Int = 1, hasClick: Bool = false,
                            focus: CGPoint? = nil, actVerb: String = "Click") -> MarkPlan {
        var marks: [Mark] = []
        var blurs: [CGRect] = []
        var missed: [String] = []
        var kept: [(lead: String, body: String)] = []
        var lastBox: (tight: CGRect, wide: CGRect)?
        var number = nextNumber
        var explicit = false
        var pendingColour: String?
        // The first thing marked out loud, as written on the screenshot: the caption when nothing else was said.
        var firstMarked: String?

        // The thing the step itself names, for "it" said before anything has been marked.
        // A found thing two ways: its words alone, and the button or row round them when they are its whole label.
        func target(_ hit: TargetFinder.Hit) -> (tight: CGRect, wide: CGRect) {
            (hit.box, (hit.whole ? TargetFinder.control(around: hit.box, in: text.controls) : nil) ?? hit.box)
        }
        // A box or spotlight takes the whole button or row; a circle, arrow, number or highlight goes to its words,
        // the way they are drawn by hand.
        func place(_ kind: MarkKind, _ t: (tight: CGRect, wide: CGRect)) -> CGRect {
            switch kind {
            case .box, .spotlight, .click: t.wide
            case .circle, .arrow, .number, .highlight, .text: t.tight
            }
        }
        func named(in caption: String) -> (tight: CGRect, wide: CGRect)? {
            for wordings in namedThings(in: caption) {
                for w in wordings {
                    if let hit = TargetFinder.find(w, in: text, fuzzy: false, focus: focus) { return target(hit) }
                }
            }
            return nil
        }

        // "Circle this", "blur that", "arrow here" with nothing named or marked before: the thing under the
        // focus (the click, or the middle of the dragged area), else a small box round the point itself.
        let pointed: (tight: CGRect, wide: CGRect, label: String?)? = focus.map { f in
            if let hit = ClickCaption.hit(at: f, in: text) { return (hit.box, hit.control ?? hit.box, hit.label) }
            let r = CGRect(x: f.x - 0.03, y: f.y - 0.025, width: 0.06, height: 0.05)
            return (r, r, nil)
        }

        let avoiding = text.lines.map(\.box)
        let pieces = clauses(spoken)
        let requests: [MarkRequest?] = preferences.spoken ? pieces.map { request($0.body) } : pieces.map { _ in nil }
        let ordinary = zip(pieces, requests).filter { $0.1 == nil }.map { $0.0.body }.joined(separator: ". ")
        let main = named(in: ordinary)

        // "Blur the developer name, Dana Reyes": when the thing named isn't on the screenshot and the next
        // piece is a short name that is, word for word, that piece is what was meant.
        var renamed: [Int: String] = [:]
        var taken = Set<Int>()
        for (i, request) in requests.enumerated() {
            guard let request, request.certain, request.action != .recolor, !request.target.isEmpty,
                  i + 1 < pieces.count, requests[i + 1] == nil, !taken.contains(i) else { continue }
            let foundAsSaid = request.action == .blur ? !SpokenMarkup.blurs(for: request, in: text).isEmpty : locate(request.target, in: text, focus: focus) != nil
            guard !foundAsSaid else { continue }
            let next = pieces[i + 1].body.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".,;:!?\"“”")))
            let words = next.split(separator: " ")
            guard (1...5).contains(words.count), let first = words.first, !verbs.contains(first.lowercased()),
                  TargetFinder.find(next, in: text, fuzzy: false) != nil else { continue }
            renamed[i] = next
            taken.insert(i + 1)
        }

        for (i, (piece, original)) in zip(pieces, requests).enumerated() {
            if taken.contains(i) { continue }
            guard var request = original else { kept.append(piece); continue }
            if let name = renamed[i] { request.target = name; request.named = false }
            switch request.action {
            case .recolor:
                if let i = marks.indices.last { marks[i].color = request.colorHex } else { pendingColour = request.colorHex }
            case .blur:
                let pronoun = (lastBox ?? main) ?? pointed.map { (tight: $0.tight, wide: $0.wide) }
                let found = request.target.isEmpty ? pronoun.map { [blurBox($0.tight)] } ?? [] : SpokenMarkup.blurs(for: request, in: text)
                if found.isEmpty {
                    if request.certain { missed.append(request.target) } else { kept.append(piece) }
                } else {
                    blurs += found
                }
            case .mark(let kind):
                var found: (tight: CGRect, wide: CGRect)?
                if request.target.isEmpty {
                    found = lastBox ?? main
                    if found == nil, let pointed {
                        found = (pointed.tight, pointed.wide)
                        if firstMarked == nil { firstMarked = pointed.label }
                    }
                } else if let hit = locate(request.target, in: text, focus: focus) {
                    found = target(hit)
                    if firstMarked == nil { firstMarked = trimmingStrayTail(label(of: hit, in: text), named: request.target) }
                }
                guard let found else {
                    if request.certain { missed.append(request.target.isEmpty ? "it" : request.target) } else { kept.append(piece) }
                    continue
                }
                let colour = request.colorHex ?? pendingColour ?? preferences.colorHex
                marks.append(mark(kind, on: place(kind, found), color: colour, number: request.number ?? number, avoiding: avoiding, aspect: text.aspect))
                if kind == .number { number = max(number, (request.number ?? number) + 1) }
                lastBox = found
                explicit = true
            }
        }

        var caption = kept.count == pieces.count ? spoken : rebuild(kept)
        // The whole sentence was markup ("circle Create PR in red"): the step still says what to do.
        if caption.isEmpty, let firstMarked, !firstMarked.isEmpty { caption = "\(actVerb) \(firstMarked)" }

        // Nothing was asked for out loud: mark the thing the step names, the way the person likes it.
        if !explicit, !hasClick, let kind = preferences.auto.kind, let main {
            marks.append(mark(kind, on: place(kind, main), color: pendingColour ?? preferences.colorHex, number: number, avoiding: avoiding, aspect: text.aspect))
        }
        return MarkPlan(caption: caption, marks: marks, blurs: blurs, missed: missed)
    }

    /// The caption words that were not markup, joined as they were said.
    static func rebuild(_ kept: [(lead: String, body: String)]) -> String {
        var out = ""
        for (i, piece) in kept.enumerated() {
            out += i == 0 ? piece.body : piece.lead + piece.body
        }
        var s = out.trimmingCharacters(in: .whitespacesAndNewlines)
        if let g = groups("^(?:(?:and|then)\\s+)+(.+)$", s), let rest = g[1] { s = rest }
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: ",; ").union(.whitespacesAndNewlines))
        if let first = s.first, first.isLowercase { s = first.uppercased() + s.dropFirst() }
        return s
    }
}
