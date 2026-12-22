import Foundation
import CoreGraphics

/// Is a guide still right? Given what a step pointed at and the text read from a fresh screenshot of the
/// same window, says whether the control is still there, moved, renamed or gone. No network: the fresh
/// screenshot comes from the same Screen Recording permission Record uses.
public enum GuideCheck {
    public enum Verdict: Equatable, Sendable {
        case ok
        case moved(label: String)
        case renamed(from: String, to: String)
        case missing(label: String)
    }

    /// What a step is about: the label under its click (from its own screenshot's text), else the thing its
    /// caption names ("Click Export" → "Export"). Nil when neither says.
    public static func target(of step: Step, shotText: ShotText) -> (label: String, at: CGPoint?)? {
        let click = step.marks.first { $0.kind == .click }?.start
        if let click, let hit = ClickCaption.hit(at: click, in: shotText) {
            // The caption's own wording of the same thing, when the screenshot's reading adds a stray letter
            // ("Create PRI" from a split button's divider, captioned "Click Create PR").
            let named = SpokenMarkup.namedThings(in: StepText.action(step.caption(.short))).first?.first ?? ""
            let label = SpokenMarkup.trimmingStrayTail(hit.label, named: named) ?? hit.label
            return (label, CGPoint(x: hit.box.midX, y: hit.box.midY))
        }
        for wordings in SpokenMarkup.namedThings(in: StepText.action(step.caption(.short))) {
            if let w = wordings.first, !w.isEmpty {
                let hit = TargetFinder.find(w, in: shotText, fuzzy: false)
                return (w, hit.map { CGPoint(x: $0.box.midX, y: $0.box.midY) } ?? click)
            }
        }
        return nil
    }

    /// The control named `label`, last seen at `at` (unit space), in a fresh screenshot's text.
    /// Further than `moveTolerance` from where it was is "moved"; a near-match by spelling is "renamed".
    public static func check(label: String, at: CGPoint?, in fresh: ShotText, moveTolerance: CGFloat = 0.1) -> Verdict {
        // First, what is on the old spot: the same words there (a stray letter allowed) means nothing changed,
        // even when the same words also stand somewhere else.
        if let at, let here = ClickCaption.hit(at: at, in: fresh, reach: 0.03),
           TargetFinder.norm(SpokenMarkup.trimmingStrayTail(here.label, named: label) ?? here.label) == TargetFinder.norm(label) {
            return .ok
        }
        if let hit = TargetFinder.find(label, in: fresh, fuzzy: false, focus: at) {
            // Only part of a short label now ("Save" inside "Save All"): the button was renamed.
            let line = fresh.lines[hit.line]
            if !hit.whole, line.words.count <= 4, GuideSearch.words(line.text) != GuideSearch.words(label) {
                return .renamed(from: label, to: line.text)
            }
            guard let at else { return .ok }
            return hypot(hit.box.midX - at.x, hit.box.midY - at.y) <= moveTolerance ? .ok : .moved(label: label)
        }
        // Not by its old name: something near where it was, or anywhere, that reads almost the same.
        if let hit = TargetFinder.find(label, in: fresh, fuzzy: true, focus: at) {
            let now = fresh.lines[hit.line].words[hit.words].map(\.text).joined(separator: " ")
            return .renamed(from: label, to: now)
        }
        // A short label on the same spot that shares a word ("Export" → "Export…", "Save" → "Save All").
        if let at {
            let want = Set(GuideSearch.words(label))
            let nearby = fresh.lines.filter { hypot($0.box.midX - at.x, $0.box.midY - at.y) <= moveTolerance && $0.words.count <= 4 }
            if let line = nearby.first(where: { !want.isDisjoint(with: GuideSearch.words($0.text)) }) {
                return .renamed(from: label, to: line.text)
            }
        }
        return .missing(label: label)
    }

    /// The review a verdict leaves on a step, or nil when the step is fine.
    public static func review(for verdict: Verdict, date: Date = .now) -> StepReview? {
        switch verdict {
        case .ok: nil
        case .moved(let l): StepReview(status: .moved, note: "“\(l)” has moved on the screen.", source: "check", date: date)
        case .renamed(let a, let b): StepReview(status: .renamed, note: "“\(a)” is now called “\(b)”.", source: "check", date: date)
        case .missing(let l): StepReview(status: .missing, note: "Couldn’t find “\(l)” on the screen.", source: "check", date: date)
        }
    }

    /// For a skill: what an agent should look for before doing a step ("“Export” in Ledgerly, top right").
    public static func whatToVerify(_ step: Step, label: String?, app: String?) -> String? {
        guard let label, !label.isEmpty else { return nil }
        var s = "“\(label)”"
        if let app, !app.isEmpty { s += " in \(app)" }
        if let click = step.marks.first(where: { $0.kind == .click })?.start { s += ", \(placeName(click))" }
        return s
    }

    /// "top left", "middle", "bottom right"… for a unit point.
    public static func placeName(_ p: CGPoint) -> String {
        let v = p.y < 0.34 ? "top" : (p.y > 0.66 ? "bottom" : "middle")
        let h = p.x < 0.34 ? "left" : (p.x > 0.66 ? "right" : "")
        if v == "middle" && h.isEmpty { return "middle" }
        return h.isEmpty ? v : "\(v) \(h)"
    }
}

/// A note an agent leaves when a guide no longer matches the screen ("report_stale" in the Quick Shot Guide
/// connector): a small JSON file in the skills folder's `.quick-shot-guide-reviews`. The app reads them on sync and
/// marks the step "Needs review" with the note.
public struct AgentReview: Codable, Sendable, Equatable {
    /// The guide's skill folder name, as `list_guides` gives it.
    public var guide: String
    /// The step's number, from 1.
    public var step: Int
    public var note: String
    public var date: String?

    public static let folderName = ".quick-shot-guide-reviews"

    /// Reads one review file; nil when it isn't one (or the step number or note is unusable).
    public static func parse(_ data: Data) -> AgentReview? {
        guard let r = try? JSONDecoder().decode(AgentReview.self, from: data), r.step >= 1,
              !r.guide.isEmpty, !r.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        var out = r
        out.note = String(r.note.trimmingCharacters(in: .whitespacesAndNewlines).prefix(500))
        return out
    }

    /// The review it puts on the step.
    public var stepReview: StepReview {
        StepReview(status: .reported, note: note, source: "agent",
                   date: date.flatMap { ISO8601DateFormatter().date(from: $0) } ?? .now)
    }
}
