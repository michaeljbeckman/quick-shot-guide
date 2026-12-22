import Foundation

/// Finds personal details and secrets in text read off a screenshot, so they can be blurred before anything is
/// saved: email addresses, phone numbers, payment card numbers (checked with the Luhn sum), US Social Security
/// numbers, password fields (dots), API keys and tokens, one-time codes, and IBANs (checked with mod 97).
/// Only what is on the screen is read; no keystrokes are watched.
public enum SensitiveText {
    public enum Kind: String, Sendable { case email, phone, card, ssn, password, apiKey, oneTimeCode, iban }

    public struct Match: Sendable, Equatable {
        public var kind: Kind
        public var range: Range<String.Index>
    }

    /// Kinds never written into a step's words, even when said or typed: an access key, a card number, a social
    /// security number or an IBAN. (An email or phone number in an instruction, "Type dana@example.com", stays:
    /// it is what to type. The picture is blurred either way.)
    public static let neverInText: Set<Kind> = [.apiKey, .card, .ssn, .iban]

    /// The text with every `neverInText` secret replaced by "••••" (build 43 stress test: a key said aloud while
    /// recording was written into the caption, and so into the PDF).
    public static func redacted(_ text: String) -> String {
        guard !text.isEmpty else { return text }
        var out = text
        for m in matches(in: text).filter({ neverInText.contains($0.kind) }).sorted(by: { $0.range.lowerBound > $1.range.lowerBound }) {
            out.replaceSubrange(m.range, with: "••••")
        }
        return out
    }

    public static func matches(in text: String) -> [Match] {
        var out: [Match] = []
        let ns = text as NSString
        func add(_ kind: Kind, _ r: NSRange) {
            guard let range = Range(r, in: text) else { return }
            if !out.contains(where: { $0.range.overlaps(range) }) { out.append(Match(kind: kind, range: range)) }
        }
        let all = NSRange(location: 0, length: ns.length)
        func each(_ pattern: String, options: NSRegularExpression.Options = [], group: Int = 0, _ body: (NSRange) -> Void) {
            guard let re = try? NSRegularExpression(pattern: pattern, options: options) else { return }
            for m in re.matches(in: text, range: all) where m.range(at: group).location != NSNotFound { body(m.range(at: group)) }
        }
        // Secrets first: a key can look like a phone number or a card to the checks below.
        // A password field: bullet dots in a run, or a line that is nothing but dots or asterisks.
        each(#"^\s*[•●∙·*.]{6,}\s*$"#) { add(.password, $0) }
        each(#"[•●∙]{4,}"#) { add(.password, $0) }
        // API keys and tokens by their prefixes.
        each(#"\b(?:sk|pk|rk)[-_](?:live[-_]|test[-_]|proj[-_])?[A-Za-z0-9_-]{16,}"#) { add(.apiKey, $0) }
        each(#"\bgh[pousr]_[A-Za-z0-9]{20,}"#) { add(.apiKey, $0) }
        each(#"\bgithub_pat_[A-Za-z0-9_]{20,}"#) { add(.apiKey, $0) }
        each(#"\bxox[abposr]-[A-Za-z0-9-]{10,}"#) { add(.apiKey, $0) }
        each(#"\b(?:AKIA|ASIA)[0-9A-Z]{16}\b"#) { add(.apiKey, $0) }
        each(#"\bAIza[0-9A-Za-z_-]{30,}"#) { add(.apiKey, $0) }
        // Long hex (24+), and long base64-like runs (24+) with upper case, lower case and digits.
        each(#"\b[0-9a-fA-F]{24,}\b"#) { add(.apiKey, $0) }
        each(#"(?<![A-Za-z0-9+_-])[A-Za-z0-9+_-]{24,}={0,2}(?![A-Za-z0-9+_-])"#) { r in
            let run = ns.substring(with: r)
            if run.contains(where: \.isUppercase), run.contains(where: \.isLowercase), run.contains(where: \.isNumber) { add(.apiKey, r) }
        }
        // A one-time code: 4 to 8 digits within a few words after "code" or "OTP".
        each(#"\b(?:code|otp|passcode|pin)\b[^0-9\n]{0,24}?\b(\d{3}[ -]?\d{3}|\d{4,8})\b"#, options: .caseInsensitive, group: 1) { add(.oneTimeCode, $0) }
        // An IBAN: two letters, two check digits, then up to 30 letters and digits, in groups or not.
        each(#"\b[A-Z]{2}\d{2}(?: ?[A-Z0-9]{4}){2,7}(?: ?[A-Z0-9]{1,4})?\b"#) { r in
            if iban(ns.substring(with: r)) { add(.iban, r) }
        }
        if let email = try? NSRegularExpression(pattern: #"[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}"#, options: .caseInsensitive) {
            for m in email.matches(in: text, range: all) { add(.email, m.range) }
        }
        if let ssn = try? NSRegularExpression(pattern: #"\b\d{3}-\d{2}-\d{4}\b"#) {
            for m in ssn.matches(in: text, range: all) { add(.ssn, m.range) }
        }
        if let card = try? NSRegularExpression(pattern: #"\b(?:\d[ -]?){12,18}\d\b"#) {
            for m in card.matches(in: text, range: all) where luhn(ns.substring(with: m.range)) { add(.card, m.range) }
        }
        if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.phoneNumber.rawValue) {
            for m in detector.matches(in: text, range: all) {
                let digits = ns.substring(with: m.range).filter(\.isNumber)
                if digits.count >= 7 { add(.phone, m.range) }
            }
        }
        return out.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }

    /// The IBAN check: move the first four characters to the end, letters to numbers, mod 97 is 1.
    public static func iban(_ s: String) -> Bool {
        let chars = s.uppercased().filter { $0.isLetter || $0.isNumber }
        guard (15...34).contains(chars.count) else { return false }
        let moved = chars.dropFirst(4) + chars.prefix(4)
        var rest = 0
        for c in moved {
            if let d = c.wholeNumberValue { rest = (rest * 10 + d) % 97 }
            else if let a = c.asciiValue, (65...90).contains(a) { rest = (rest * 100 + Int(a) - 55) % 97 }
            else { return false }
        }
        return rest == 1
    }

    /// The Luhn checksum used by payment cards.
    public static func luhn(_ s: String) -> Bool {
        let digits = s.compactMap(\.wholeNumberValue)
        guard (13...19).contains(digits.count) else { return false }
        var sum = 0
        for (i, d) in digits.reversed().enumerated() {
            if i % 2 == 1 { let x = d * 2; sum += x > 9 ? x - 9 : x } else { sum += d }
        }
        return sum % 10 == 0
    }
}
