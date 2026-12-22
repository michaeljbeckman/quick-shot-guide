import Foundation

/// The rules-based caption cleanup used when Apple Intelligence isn't available,
/// and the checks that decide whether a model result can be trusted.
public enum CaptionRules {
    public static let untitled = "Untitled Guide"
    public static let maxShortWords = 20
    public static let maxTitleWords = 8

    /// Instructions given to the on-device model.
    public static let modelInstructions = """
    You turn a spoken description of one step in a how-to guide into a written caption. \
    Keep every fact. Do not add steps, names, numbers or details that were not said. \
    Remove filler words and false starts. Use the imperative and the speaker's own verb: Tap… if they said tap, Click… if they said click, Choose…, Enter…. \
    The short caption is one instruction of 14 words or fewer that still includes every action the speaker asked for, \
    in the order they said them. The full caption is one or two plain sentences.
    """

    /// Instructions for smart text: the spoken step organised into an action, sub-steps and notes.
    public static let smartInstructions = """
    You organise a spoken description of one step in a how-to guide into written step text. \
    Keep every fact. Do not add steps, names, numbers or details that were not said. \
    Remove filler words and false starts. Use the imperative and the speaker's own verb: Tap… if they said tap, Click… if they said click, Choose…, Enter…. \
    The action is the step's main instruction, 14 words or fewer. \
    Bullets are further actions the speaker described, in the order they said them, each 12 words or fewer; \
    leave bullets empty when the speaker described only one action. \
    The tip is something optional or helpful the speaker mentioned, and the warning is something to be careful about; \
    leave either empty when the speaker said nothing like it.
    """

    /// The model sometimes writes "Click" where the speaker said "tap", which is wrong in a guide made on iPhone
    /// or iPad. When the speaker said tap and never said click, every click in the text becomes tap.
    public static func keepingVerb(_ text: String, spoken: String) -> String {
        let text = withoutAddedVerb(text, spoken: spoken)
        func says(_ word: String) -> Bool {
            spoken.range(of: "\\b\(word)", options: [.regularExpression, .caseInsensitive]) != nil
        }
        guard says("tap"), !says("click") else { return text }
        let forms = ["clicking": "tapping", "clicked": "tapped", "clicks": "taps", "click": "tap"]
        guard let regex = try? NSRegularExpression(pattern: "\\b(clicking|clicked|clicks|click)\\b", options: .caseInsensitive) else { return text }
        var out = text
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            guard let range = Range(match.range, in: out) else { continue }
            let found = String(out[range])
            var word = forms[found.lowercased()] ?? "tap"
            if found.first?.isUppercase == true { word = word.prefix(1).uppercased() + word.dropFirst() }
            if found == found.uppercased(), found.count > 1 { word = word.uppercased() }
            out.replaceSubrange(range, with: word)
        }
        return out
    }

    /// "Open Displays" must not come back as "Tap Open Displays": a verb put in front of the verb that was said is
    /// taken off again.
    public static func withoutAddedVerb(_ text: String, spoken: String) -> String {
        let said = spoken.split(whereSeparator: { !$0.isLetter }).first.map { $0.lowercased() } ?? ""
        let words = text.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
        guard words.count >= 2, !said.isEmpty else { return text }
        let first = words[0].lowercased().trimmingCharacters(in: .punctuationCharacters)
        let second = words[1].lowercased().trimmingCharacters(in: .punctuationCharacters)
        guard ["tap", "click", "press", "select", "choose"].contains(first), ["open", "go", "head", "navigate", "switch", "close", "turn"].contains(said), second == said else { return text }
        let rest = text.drop(while: { $0 != " " }).trimmingCharacters(in: .whitespaces)
        return rest.prefix(1).uppercased() + rest.dropFirst()
    }

    /// Whether a tidied caption starts with the verb that was said ("Open Displays" must not become "Tap
    /// Displays", nor "Make sure …" become "Ensure …"). Words said without an instruction verb leave it free.
    public static func keepsSaidVerb(_ text: String, spoken: String) -> Bool {
        let said = clean(spoken)
        guard SpokenStructure.startsWithAction(said) else { return true }
        func first(_ s: String) -> String {
            var w = s.lowercased().split(whereSeparator: { !$0.isLetter && $0 != "-" }).map(String.init)
            while let f = w.first, ["now", "then", "and"].contains(f) { w.removeFirst() }
            return w.first ?? ""
        }
        let a = first(said), b = first(text)
        return a == b || (a == "tap" && b == "click") || (a == "click" && b == "tap")
    }

    /// A word said twice by accident ("Start start a new issue") once. Only for words of three letters or more
    /// that aren't doubled on purpose.
    public static func withoutStutter(_ text: String) -> String {
        guard let re = try? NSRegularExpression(pattern: #"\b([A-Za-z]{3,})\s+\1\b"#, options: .caseInsensitive) else { return text }
        let ns = text as NSString
        var out = text
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)).reversed() {
            let word = ns.substring(with: m.range(at: 1)).lowercased()
            if ["that", "had", "very", "really", "bye", "now"].contains(word) { continue }
            out = (out as NSString).replacingCharacters(in: m.range, with: ns.substring(with: m.range(at: 1)))
        }
        return out
    }

    /// A piece that carries nothing: "And.", "Now.", "So.", "Okay.", "Um.", or a sign-off ("We're done.",
    /// "That's it.", "And then we're done.").
    /// `alone`: the piece is all that was said; a single word then counts ("Create." means click Create).
    public static func isFiller(_ piece: String, alone: Bool = false) -> Bool {
        let p = piece.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".,;:!?…"))).lowercased()
        if p.isEmpty { return true }
        // One word on its own ("Use.", "We.", "Plug-ins."): a fragment, not a step.
        if !alone, !p.contains(" "), !p.contains(where: \.isNumber) { return true }
        let words = p.split(separator: " ").count
        // A greeting or the introduction ("All right, so good afternoon.", "I'm going to show you how to …").
        if p.range(of: #"^(?:(?:all right|alright|okay|ok|so|hi|hello|hey)[,\s]+)*(?:good (?:morning|afternoon|evening)|hi everyone|hello everyone|hey everyone|welcome)\b"#, options: .regularExpression) != nil { return true }
        if p.range(of: #"^(?:(?:so|and|okay|ok|now)[,\s]+)*(?:i'm|i am|we're|we are) (?:going to|gonna) (?:show|walk) you\b"#, options: .regularExpression) != nil { return true }
        if p.range(of: #"^(?:(?:all right|alright|so|and|okay|ok|now)[,\s]+)*(?:here we go|let's go|let's get started|let's begin|(?:we're|we are|i'm|i am) (?:going to|gonna) (?:go through|walk through|go ahead and see|start))\b"#, options: .regularExpression) != nil { return true }
        // Saying the click while doing it ("so we're going click on the plug-", "you would go ahead and click"):
        // the click is already the step.
        if words <= 9, p.range(of: #"^(?:(?:so|and|then|now)[,\s]+)*(?:we're|we are|i'm|i am|you'd|you would|you|we|i) (?:(?:going(?: to)?|gonna|just|go ahead and|would|will)\s+)*(?:click|tap|press)(?:\s+on)?\b"#, options: .regularExpression) != nil { return true }
        // Pointing without saying anything else ("Plug-ins right here.", "Here's Mobbin right here.").
        let bare = p.replacingOccurrences(of: #"^(?:(?:so|and|then|now|okay|ok)[,\s]+)+"#, with: "", options: .regularExpression)
        if (bare.split(separator: " ").count <= 3 || bare.range(of: #"^(?:here's|here is|there's|there is|this is|that's|that is)\b"#, options: .regularExpression) != nil),
           bare.split(separator: " ").count <= 5, bare.range(of: #"(?:right here|right there|over here|here|there)$"#, options: .regularExpression) != nil,
           bare.range(of: #"^(?:click|tap|open|select|choose|press|go)\b"#, options: .regularExpression) == nil { return true }
        if p.range(of: #"^(?:and|now|so|okay|ok|um+|uh+|er+|right|then|well|alright|all right|yeah|yes|and then|and so|so now|okay so)$"#, options: .regularExpression) != nil { return true }
        return p.range(of: #"^(?:(?:and|so|okay|ok)[,\s]+)?(?:then\s+)?(?:(?:we're|we are|i'm|i am|you're|you are)\s+(?:all\s+)?(?:done|finished)(?:\s+here)?|(?:that's|that is)\s+(?:it|all)(?:\s+for (?:this|now))?|all done|done)$"#, options: .regularExpression) != nil
    }

    /// The words without their filler sentences.
    public static func withoutFiller(_ text: String) -> String {
        // Every sentence end counts, even before a small letter ("…used to use. you would go ahead and click.").
        let all = text.replacingOccurrences(of: #"([.!?])\s+"#, with: "$1\u{1}", options: .regularExpression)
            .components(separatedBy: "\u{1}").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let alone = all.filter { !isFiller($0, alone: true) }.count <= 1
        let kept = all.filter { !isFiller($0, alone: alone) }
        return kept.joined(separator: " ")
    }

    /// Names people write a set way. Applied to finished text only, after the checks against what was said.
    static let properNames: [(pattern: String, name: String)] = [
        ("wi[- ]?fi", "Wi-Fi"), ("iphone", "iPhone"), ("ipad", "iPad"), ("icloud", "iCloud"), ("airdrop", "AirDrop"),
        ("facetime", "FaceTime"), ("imessage", "iMessage"), ("bluetooth", "Bluetooth"), ("macos", "macOS"),
        ("ipados", "iPadOS"), ("ios", "iOS"), ("youtube", "YouTube"), ("gmail", "Gmail"), ("wifi", "Wi-Fi"),
    ]

    /// "tap wifi" becomes "tap Wi-Fi". Whole words only, any case.
    public static func properlyNamed(_ text: String) -> String {
        var out = text
        for (pattern, name) in properNames {
            guard let regex = try? NSRegularExpression(pattern: "\\b\(pattern)\\b", options: .caseInsensitive) else { continue }
            out = regex.stringByReplacingMatches(in: out, range: NSRange(out.startIndex..., in: out), withTemplate: NSRegularExpression.escapedTemplate(for: name))
        }
        return out
    }

    /// Checks smart text from the model: it has an action within the length limit and adds nothing that wasn't said.
    public static func isAcceptableSmart(_ text: String, spoken: String) -> Bool {
        let action = StepText.action(text)
        guard !action.isEmpty, words(action).count <= maxShortWords else { return false }
        let blocks = StepText.parse(text)
        guard blocks.count <= 8 else { return false }
        for b in blocks {
            let t: String = switch b {
            case .action(let s), .paragraph(let s), .bullet(let s), .note(_, let s): s
            }
            if !addsNothing(t, spoken: spoken) { return false }
        }
        return true
    }

    public static let titleInstructions = """
    You write the title of a short how-to guide from its step captions. \
    The title is 8 words or fewer, starts with a verb, and uses only facts from the captions. \
    Do not end it with a full stop.
    """

    // MARK: Rules cleanup

    private static let leadingFillers = [
        "okay so", "ok so", "alright so", "all right so", "so", "okay", "ok", "alright", "all right",
        "well", "and then just", "and then", "and", "then", "first", "last thing", "like", "i guess", "i think",
    ]

    private static let removablePhrases: [String] = [
        #"\b(um+|uh+|erm+|er|hmm+)\b,?"#,
        #"\bokay so\b,?"#,
        #"\band then just\b"#,
        #"(^|,\s*)like,\s*"#,
        #",\s*like\b"#,
        #"\byou know,?"#,
        #"\bbasically,?\s*"#,
        #"\b(just|like)\s+(?=(click|type|press|choose|select|pick|open|go|drag|hit|enter|turn)\b)"#,
    ]

    /// A spoken lead-in to an instruction, with what comes before it (kept): the start, a comma, or a joining word.
    private static let leadIn =
        #"(^\s*|[,.;:]\s*|\b(?:then|and|so|first|next|now|after that)\s+)(?:you're gonna|you are going to|you're going to|you want to|you wanna|you need to|you just)\s+"#

    /// Drops fillers, collapses repeats, capitalises the first word and ends with a full stop.
    public static func clean(_ spoken: String) -> String {
        // The invisible marker that keeps words "as said" (not read as a command) never reaches the text.
        let spoken = spoken.replacingOccurrences(of: "\u{2060}", with: "")
        var s = " " + spoken.trimmingCharacters(in: .whitespacesAndNewlines) + " "
        s = withoutStutter(s)
        // A false start: a word cut off with a dash and begun again ("Click Ex- click Export").
        s = s.replacingOccurrences(of: #"\b\w+[-–—]\s+"#, with: " ", options: [.regularExpression])
        for pattern in removablePhrases {
            s = s.replacingOccurrences(of: pattern, with: " ", options: [.regularExpression, .caseInsensitive])
        }
        // "You're gonna click…" becomes "Click…", but only where a clause starts: in "the request you want to
        // look at" the words belong to the sentence.
        s = s.replacingOccurrences(of: leadIn, with: "$1", options: [.regularExpression, .caseInsensitive])
        // Collapse a word said twice in a row ("the the", "and and").
        s = s.replacingOccurrences(of: #"\b(\w+)((?:,\s*|\s+)\1\b)+"#, with: "$1", options: [.regularExpression, .caseInsensitive])
        s = tidyPunctuation(s)
        // Drop leading fillers, repeatedly ("Okay so, and then ...").
        var changed = true
        while changed {
            changed = false
            let lower = s.lowercased()
            for f in leadingFillers where lower.hasPrefix(f + " ") || lower.hasPrefix(f + ",") || lower == f {
                s = String(s.dropFirst(f.count)).trimmingCharacters(in: CharacterSet(charactersIn: " ,"))
                changed = true
                break
            }
        }
        s = tidyPunctuation(s)
        guard !s.isEmpty else { return "" }
        s = s.prefix(1).uppercased() + s.dropFirst()
        if let last = s.last, !".!?".contains(last) { s += "." }
        return s
    }

    static func tidyPunctuation(_ input: String) -> String {
        var s = input
        s = s.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\s+([,.!?;:])"#, with: "$1", options: .regularExpression)
        s = s.replacingOccurrences(of: #"([,;:])(\s*[,;:])+"#, with: "$1", options: .regularExpression)
        s = s.replacingOccurrences(of: #",\s*([.!?])"#, with: "$1", options: .regularExpression)
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: " ,;:"))
        return s
    }

    // MARK: Checks on model output

    public static func words(_ s: String) -> [String] {
        s.components(separatedBy: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "'’-")).inverted)
            .filter { !$0.isEmpty }
    }

    /// True when a model's caption keeps to the spec's limits and adds nothing that wasn't said.
    public static func isAcceptable(short: String, full: String, spoken: String) -> Bool {
        let s = short.trimmingCharacters(in: .whitespacesAndNewlines)
        let f = full.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, !f.isEmpty else { return false }
        guard words(s).count <= maxShortWords else { return false }
        return addsNothing(s, spoken: spoken) && addsNothing(f, spoken: spoken)
    }

    public static func isAcceptableTitle(_ title: String, source: String) -> Bool {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, words(t).count <= maxTitleWords else { return false }
        return addsNothing(t, spoken: source)
    }

    /// No number and no capitalised name in `text` that isn't in `spoken`.
    /// The first word of each sentence and common imperative verbs are allowed to be capitalised.
    public static func addsNothing(_ text: String, spoken: String) -> Bool {
        let spokenWords = Set(words(spoken).map { $0.lowercased() })
        let spokenDigits = Set(spoken.matches(of: /\d+/).map { String($0.output) })
        for m in text.matches(of: /\d+/) where !spokenDigits.contains(String(m.output)) {
            return false
        }
        let sentences = text.split(whereSeparator: { ".!?".contains($0) })
        for sentence in sentences {
            let ws = words(String(sentence))
            for (i, w) in ws.enumerated() where i > 0 {
                guard let first = w.first, first.isUppercase else { continue }
                if !spokenWords.contains(w.lowercased()) && !allowedCapitalised.contains(w.lowercased()) {
                    return false
                }
            }
        }
        return true
    }

    /// Words a cleaned caption may capitalise even if the speaker didn't say them.
    static let allowedCapitalised: Set<String> = ["i", "return", "tab", "esc", "command", "option", "shift", "control"]

    /// Joins captions into a source text for the title request and its check.
    /// A title made by rules when the model is unavailable or gives something unusable: what was clicked or
    /// tapped, in order. The app is named only when every step is in that one app.
    /// "Click General", "Click Appearance", "Click Displays" in System Settings → "General, Appearance and Displays
    /// in System Settings"; "Click Do Not Disturb" in System Settings, "Open Finder" → "Do Not Disturb, then Finder".
    public static func fallbackTitle(_ captions: [String], apps: [String]) -> String {
        var labels: [String] = []
        for caption in captions {
            let c = caption.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".!?")))
            guard let r = c.range(of: #"^(?:click|tap|press|select|choose|open|pick)\s+(?:on\s+|the\s+)?"#, options: [.regularExpression, .caseInsensitive]) else { continue }
            var label = String(c[r.upperBound...])
            // "Click in Finder", "Click here", "Click in the Dock": made up when nothing could be read; not a label.
            if label.range(of: #"^(?:in|here|there)\b"#, options: [.regularExpression, .caseInsensitive]) != nil { continue }
            if let cut = label.range(of: #"\s+(?:in|on|to|and|then)\s+.*$"#, options: .regularExpression) { label.removeSubrange(cut) }
            label = label.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ",;:\"“”")))
            guard !label.isEmpty, words(label).count <= 4, !labels.contains(where: { $0.caseInsensitiveCompare(label) == .orderedSame }) else { continue }
            labels.append(label)
        }
        var distinct: [String] = []
        for a in apps.map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }) where !a.isEmpty && !distinct.contains(a) { distinct.append(a) }
        let oneApp = distinct.count == 1 ? distinct[0] : nil
        guard !labels.isEmpty else { return oneApp.map { "Steps in \($0)" } ?? untitled }
        let shown = Array(labels.prefix(3))
        if distinct.count > 1 {
            // Steps in several apps: the order matters more than the app names.
            return shown.joined(separator: ", then ") + (labels.count > 3 ? ", and more" : "")
        }
        var list = shown.count == 1 ? shown[0] : shown.dropLast().joined(separator: ", ") + " and " + shown.last!
        if labels.count > 3 { list = shown.joined(separator: ", ") + " and more" }
        return oneApp.map { "\(list) in \($0)" } ?? list
    }

    /// A title to suggest when none was said: "How to …" from the first instruction that was spoken (not a
    /// click's own caption), else "<App> guide". Never a list of what was clicked.
    public static func suggestedTitle(spoken: [String], apps: [String], captions: [String] = []) -> String {
        let appNames = Set(apps.map { $0.lowercased() })
        // What the person said the guide is for: "I'm going to show you how to add plugins…". Not when its
        // object is only the app ("use Claude"): that says nothing about the guide.
        for said in spoken {
            if let goal = statedGoal(said), !goalIsOnlyTheApp(goal, apps: appNames) { return "How to " + goal }
        }
        // What the guide keeps coming back to: the thing clicked and named across steps ("Plugins").
        if let subject = subjectTitle(captions: captions, spoken: spoken, apps: apps) { return subject }
        for said in spoken {
            let first = SpokenStructure.structure(said).action
                .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".!?")))
            guard SpokenStructure.startsWithAction(first), !isBackOrForward(first), !isClickOnly(first) else { continue }
            let words = first.split(separator: " ")
            guard words.count >= 2, words.count <= 7 else { continue }
            return "How to " + first.prefix(1).lowercased() + first.dropFirst()
        }
        var distinct: [String] = []
        for a in apps.map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }) where !a.isEmpty && !distinct.contains(a) { distinct.append(a) }
        if distinct.count == 1 { return "\(distinct[0]) guide" }
        return untitled
    }

    /// "how to go ahead and use Claude and create some cla" → "use Claude": the goal said out loud, tidied,
    /// with a cut-off last word and a trailing "and …" left out.
    public static func statedGoal(_ said: String) -> String? {
        guard let r = said.range(of: #"\bhow (?:to|you)\s+(?:go ahead and\s+|actually\s+|quickly\s+)?([^.!?]+)"#, options: [.regularExpression, .caseInsensitive]) else { return nil }
        var phrase = String(said[r]).replacingOccurrences(of: #"^how (?:to|you)\s+(?:go ahead and\s+|actually\s+|quickly\s+)?"#, with: "", options: [.regularExpression, .caseInsensitive])
        var words = phrase.split(separator: " ").map(String.init)
        if let last = words.last, last.count <= 3, !ScreenWords.isKnown(last) { words.removeLast() }
        while let last = words.last, ["some", "the", "a", "an", "and", "of", "to", "with", "your", "my", "this", "that"].contains(last.lowercased()) { words.removeLast() }
        phrase = words.joined(separator: " ")
        // "use Claude and create": a second half that is cut short goes; a long phrase keeps its first half.
        if let and = phrase.range(of: " and ", options: .backwards) {
            let after = phrase[and.upperBound...].split(separator: " ").count
            if after < 2 || words.count > 6 { phrase = String(phrase[..<and.lowerBound]) }
        }
        let n = phrase.split(separator: " ").count
        guard n >= 2, n <= 7, !isClickOnly(phrase) else { return nil }
        return phrase.prefix(1).lowercased() + phrase.dropFirst()
    }

    /// "How to use Claude": a title that names only the app.
    public static func isOnlyAboutTheApp(_ title: String, apps: [String]) -> Bool {
        let t = title.replacingOccurrences(of: #"^how to\s+"#, with: "", options: [.regularExpression, .caseInsensitive])
        return goalIsOnlyTheApp(t, apps: Set(apps.map { $0.lowercased() }))
    }

    /// "use Claude", "open Chrome": a goal whose object is only the app.
    static func goalIsOnlyTheApp(_ goal: String, apps: Set<String>) -> Bool {
        let words = goal.lowercased().split(separator: " ").map(String.init)
        guard words.count >= 2 else { return true }
        let object = words.dropFirst().joined(separator: " ")
        return apps.contains(object) || apps.contains { $0.hasPrefix(object) || object.hasPrefix($0) }
    }

    /// Words that never make a guide's subject.
    static let notSubjects: Set<String> = ["click", "clicking", "button", "here", "there", "right", "going", "ahead", "want", "look", "looking",
        "would", "could", "should", "these", "those", "this", "that", "them", "they", "then", "what", "when", "where", "which", "with", "your",
        "kind", "shows", "show", "check", "really", "just", "good", "great", "another", "other", "thing", "things", "step", "steps", "page",
        "screen", "window", "open", "select", "tap", "press", "continue", "done", "next", "back", "okay", "alright", "terms", "related",
        "interested", "used", "using", "take", "shot", "add", "added", "create", "some", "about", "from", "into", "over", "also", "very",
        "today", "afternoon", "morning", "evening", "guide", "everyone", "pops", "etcetera", "etetera"]

    /// "Connect plugins in Claude": the word the guide keeps clicking and saying (counted once per step, a
    /// clicked name counting double), with the verb of the last thing done, in the app.
    public static func subjectTitle(captions: [String], spoken: [String], apps: [String]) -> String? {
        func norm(_ w: String) -> String {
            var t = w.lowercased().replacingOccurrences(of: "-", with: "")
            if t.count > 4, t.hasSuffix("s") { t.removeLast() }
            return t
        }
        let appWords = Set(apps.flatMap { $0.lowercased().split(separator: " ").map(String.init) })
        var score: [String: Int] = [:]
        var shown: [String: String] = [:]
        var saidIn: [String: Int] = [:]
        func count(_ text: String, weight: Int, said: Bool = false) {
            let words = text.replacingOccurrences(of: #"(\p{L})-(\p{L})"#, with: "$1$2", options: .regularExpression)
                .split(whereSeparator: { !$0.isLetter }).map(String.init)
            var seen = Set<String>()
            for w in words where w.count >= 4 {
                let k = norm(w)
                guard !notSubjects.contains(k), !notSubjects.contains(w.lowercased()), !appWords.contains(w.lowercased()), !seen.contains(k) else { continue }
                seen.insert(k)
                score[k, default: 0] += weight
                if said { saidIn[k, default: 0] += 1 }
                if shown[k] == nil || (w.first?.isUppercase ?? false) { shown[k] = w }
            }
        }
        let labels = captions.compactMap { c -> String? in
            guard let r = c.range(of: #"^(?:click|tap|select|open)\s+(?:the\s+)?"#, options: [.regularExpression, .caseInsensitive]) else { return nil }
            return String(c[r.upperBound...]).trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        }
        for l in labels { count(l, weight: 2) }
        for s in spoken { count(s, weight: 1, said: true) }
        // The subject is talked about in at least two steps, not only clicked.
        let talkedAbout = score.filter { (saidIn[$0.key] ?? 0) >= 2 }
        guard let best = talkedAbout.max(by: { ($0.value, $1.key) < ($1.value, $0.key) }), best.value >= 3, let word = shown[best.key] else { return nil }
        // The verb: the last clicked control that is an action, else "Use".
        let verbs: [String: String] = ["connect": "Connect", "install": "Install", "add": "Add", "create": "Create", "save": "Save",
                                       "send": "Send", "share": "Share", "enable": "Turn on", "turn": "Turn on", "upload": "Upload",
                                       "export": "Export", "delete": "Delete", "remove": "Remove", "invite": "Invite", "book": "Book"]
        let verb = labels.reversed().compactMap { verbs[$0.lowercased().split(separator: " ").first.map(String.init) ?? ""] }.first ?? "Use"
        var distinct: [String] = []
        for a in apps where !a.isEmpty && !distinct.contains(a) { distinct.append(a) }
        let object = word.first?.isUppercase == true && ScreenWords.isKnown(word) ? word.lowercased() : word
        return "\(verb) \(object)" + (distinct.count == 1 ? " in \(distinct[0])" : "")
    }

    /// "Click Plugins", "Tap Save": a click, not a goal. A title never starts "How to click …".
    public static func isClickOnly(_ s: String) -> Bool {
        s.trimmingCharacters(in: .whitespaces).range(of: #"^(?:how to\s+)?(?:click|tap|select|press|double-click)\b"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// A list of what was clicked ("Issues, New issue, Title and more in Google Chrome") is no title.
    public static func isClickList(_ title: String) -> Bool {
        let t = title.lowercased()
        return t.contains(" and more") || t.contains(", then ") || (t.filter { $0 == "," }.count >= 1 && t.contains(" and "))
    }

    public static func fallbackTitle(_ captions: [String], app: String?) -> String {
        fallbackTitle(captions, apps: app.map { [$0] } ?? [])
    }

    /// The model's bullets, tips and warnings that were really said: one whose words are mostly not in what was
    /// spoken is made up ("Click Star" → "Tip: This helps identify the correct item.") and is dropped.
    public static func groundedOnly(_ full: String, spoken: String) -> String {
        func words(_ s: String) -> Set<String> {
            Set(s.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted)
                .filter { $0.count > 2 && !["the", "and", "you", "your", "for", "with", "this", "that", "here", "can"].contains($0) })
        }
        let said = words(spoken)
        let kept = StepText.parse(full).filter { block in
            switch block {
            case .action: return true
            case .paragraph(let t), .bullet(let t), .note(_, let t):
                let w = words(t)
                guard !w.isEmpty else { return false }
                // Most of its meaningful words were said ("Tip: Save the new issue." for "Start a new issue" was not).
                return Double(w.intersection(said).count) / Double(w.count) >= 0.7
            }
        }
        return StepText.compose(kept)
    }

    /// A title that is only one step's caption ("Click General") says nothing about the whole guide.
    public static func isOnlyAStep(_ title: String, captions: [String]) -> Bool {
        let t = title.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".!?"))).lowercased()
        if t.range(of: #"^(click|tap|press)\b"#, options: .regularExpression) != nil { return true }
        if isBackOrForward(t) || isClickOnly(t) { return true }
        return captions.contains { $0.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".!?"))).lowercased() == t }
    }

    public static func titleSource(_ captions: [String]) -> String {
        forTitle(captions).joined(separator: " ")
    }

    /// The captions a title is made from: going back or forward ("Go back.", "Go back to Storage") names no
    /// destination of the guide, so it is left out.
    public static func forTitle(_ captions: [String]) -> [String] {
        captions.filter { !isBackOrForward($0) }
    }

    static func isBackOrForward(_ caption: String) -> Bool {
        caption.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            .range(of: #"^(?:now\s+|then\s+)?(?:go|click|tap|press)\s+(?:back|forward)\b|^(?:click|tap|press)\s+(?:the\s+)?(?:back|forward)(?:\s+button)?[.!]?$"#, options: .regularExpression) != nil
    }
}


extension String {
    /// nil when empty.
    var nonEmpty: String? { isEmpty ? nil : self }
}
