import Foundation
import FoundationModels
import QuickShotGuideKit

@Generable
nonisolated struct SmartCaption {
    @Guide(description: "The step's main instruction in the imperative, 14 words or fewer, for example: Click Export.")
    var action: String
    @Guide(description: "Further actions the speaker described, in order, each 12 words or fewer. Empty when there was only one action.")
    var bullets: [String]
    @Guide(description: "Something optional or helpful the speaker mentioned, or empty.")
    var tip: String
    @Guide(description: "Something the speaker said to be careful about, or empty.")
    var warning: String
}

@Generable
nonisolated struct GuideTitle {
    @Guide(description: "A title of 8 words or fewer that starts with a verb, for example: Send an Invoice.")
    var title: String
}

@Generable
nonisolated struct PolishedSteps {
    @Guide(description: "The rewritten steps in the same order, exactly one for each step given, without numbers.")
    var steps: [String]
}

/// How Polish rewrites a guide's steps.
nonisolated enum PolishTone: String, CaseIterable, Sendable {
    case tidy, shorter, friendlier, formal

    var title: String {
        switch self {
        case .tidy: String(localized: "Polish")
        case .shorter: String(localized: "Shorter")
        case .friendlier: String(localized: "Friendlier")
        case .formal: String(localized: "More Formal")
        }
    }

    var instruction: String {
        switch self {
        case .tidy:
            "Style: tidy. Fix grammar and word order and drop filler words. Change as little as you can."
        case .shorter:
            "Style: shorter. Cut every step to the fewest words that still say what to do and where. Drop asides and descriptions of how a control looks unless they are the only way to find it. For example, 'Go ahead and click on the blue Save button that is down at the bottom' becomes 'Click Save at the bottom.'"
        case .friendlier:
            "Style: friendlier. Write the way a helpful colleague talks: warm, plain, contractions welcome. For example, 'Click the Save button at the bottom' becomes 'Click Save at the bottom and you're set.'"
        case .formal:
            "Style: formal. Write as a written procedure: precise, complete sentences, 'Select' rather than 'Click', no contractions and no casual words. For example, 'Click the little Save button at the bottom' becomes 'Select the Save button at the bottom of the window.'"
        }
    }
}

/// Caption cleanup with Apple's on-device model, falling back to rules.
/// Never uses Private Cloud Compute: everything stays on the Mac.
nonisolated enum CaptionCleaner {
    enum Source: String { case model, rules }

    struct Result: Sendable {
        var short: String
        var full: String
        var source: Source
    }

    /// Why cleanup can't use Apple Intelligence on this Mac, or nil when it can.
    static var unavailableReason: String? {
        switch SystemLanguageModel.default.availability {
        case .available:
            return SystemLanguageModel.default.supportsLocale(Locale.current) || SystemLanguageModel.default.supportsLocale(Locale(identifier: "en_US"))
                ? nil : String(localized: "Apple Intelligence doesn’t support this language yet.")
        case .unavailable(.deviceNotEligible):
            return String(localized: "This Mac doesn’t support Apple Intelligence.")
        case .unavailable(.appleIntelligenceNotEnabled):
            return String(localized: "Apple Intelligence is turned off in System Settings.")
        case .unavailable(.modelNotReady):
            return String(localized: "Apple Intelligence is still getting ready.")
        case .unavailable:
            return String(localized: "Apple Intelligence isn’t available.")
        }
    }

    static var modelAvailable: Bool { unavailableReason == nil }

    /// Cleans one spoken caption into smart text: `short` is the action alone, `full` is the action with any
    /// bullets, tip and warning (see `StepText`). Uses the model when allowed and available and checks its answer;
    /// otherwise uses the rules. Never throws.
    static func clean(_ spoken: String, useModel: Bool) async -> Result {
        // "And.", "Now.", "We're done." carry nothing, for the model or the rules.
        let text = CaptionRules.withoutStutter(CaptionRules.withoutFiller(spoken.trimmingCharacters(in: .whitespacesAndNewlines)))
        guard !text.isEmpty else { return Result(short: "", full: "", source: .rules) }
        // A spoken list or an aside ("first …, then …", "by the way …", "make sure …"): the rules decide, so the
        // result is the same every time and holds only what was said.
        if useModel, modelAvailable, !SpokenStructure.hasCues(text) {
            do {
                let session = LanguageModelSession(model: SystemLanguageModel.default, instructions: CaptionRules.smartInstructions)
                let r = try await session.respond(to: "Spoken description: \(text)", generating: SmartCaption.self).content
                let composed = StepText.compose(action: r.action, bullets: r.bullets, tip: r.tip, warning: r.warning)
                let full = CaptionRules.keepingVerb(CaptionRules.groundedOnly(composed, spoken: text), spoken: text)
                if CaptionRules.isAcceptableSmart(full, spoken: text), CaptionRules.keepsSaidVerb(full, spoken: text) {
                    let named = StepText.tidyNotes(CaptionRules.properlyNamed(full))
                    return Result(short: StepText.action(named), full: named, source: .model)
                }
            } catch {
                // Guardrail, context or availability errors fall back to rules.
            }
        }
        // Thinking aloud and fragments stay in What you said; the step keeps its instruction and one useful note.
        let full = StepText.tidyNotes(CaptionRules.properlyNamed(StepText.structure(text)))
        // With bullets, tips or warnings in it, the one-line caption is the action alone.
        let short = StepText.parse(full).count > 1 ? StepText.action(full) : CaptionRules.properlyNamed(CaptionRules.clean(text))
        return Result(short: short, full: full, source: .rules)
    }

    static let polishInstructions = """
        You edit the steps of a how-to guide for using an app. Rewrite each step as one instruction in the imperative.
        Keep the meaning of every step. Keep the names of buttons, menus, fields, files and apps exactly as written.
        Keep every condition (if, when, unless, only, before, after) and every warning a step states.
        Use the same wording for the same kind of action in different steps. Never add, remove, merge or reorder steps.
        Never add a fact or an action the step did not state.
        """

    /// Rewrites the main instruction of every step in one pass so the guide reads as a set. Takes and returns
    /// one instruction per step. Returns nil when the model can't be used or its answer doesn't line up with
    /// the steps; a single step whose rewrite looks wrong keeps its old wording.
    static func polish(_ actions: [String], tone: PolishTone, useModel: Bool) async -> [String]? {
        guard useModel, modelAvailable, !actions.isEmpty else { return nil }
        var out: [String] = []
        // The on-device model has a small context window: twenty steps at a time.
        for start in stride(from: 0, to: actions.count, by: 20) {
            let chunk = Array(actions[start..<min(start + 20, actions.count)])
            let numbered = chunk.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
            do {
                let session = LanguageModelSession(model: SystemLanguageModel.default,
                                                   instructions: polishInstructions)
                let answer = try await session.respond(to: "\(tone.instruction)\n\nSteps:\n\(numbered)",
                                                       generating: PolishedSteps.self).content
                guard answer.steps.count == chunk.count else { return nil }
                for (i, raw) in answer.steps.enumerated() {
                    let new = CaptionRules.keepingVerb(unnumbered(raw), spoken: chunk[i])
                    out.append(acceptablePolish(new, old: chunk[i]) ? new : chunk[i])
                }
            } catch {
                return nil
            }
        }
        return out
    }

    /// "3. Click Save." → "Click Save."
    static func unnumbered(_ s: String) -> String {
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if let r = t.range(of: #"^\d+[\.\)]\s*"#, options: .regularExpression) { t.removeSubrange(r) }
        return t
    }

    /// A rewrite is kept only if it is one line, not empty, not much longer than what it replaces, and
    /// still carries any condition the old wording had.
    static func acceptablePolish(_ new: String, old: String) -> Bool {
        guard !new.isEmpty, !new.contains("\n"), new.count <= max(old.count * 2, old.count + 40) else { return false }
        // A rewrite must not drop a condition or a "don't": that changes what the step tells someone to do.
        func words(_ s: String) -> Set<String> {
            Set(s.lowercased().split { !$0.isLetter && $0 != "'" && $0 != "’" }.map { $0.replacingOccurrences(of: "’", with: "'") })
        }
        let had = words(old).intersection(guardWords)
        return had.isSubset(of: words(new))
    }

    static let guardWords: Set<String> = ["if", "when", "unless", "only", "not", "never", "don't", "before", "after", "until"]

    /// The caption with its first line (the instruction) replaced; anything under it stays.
    static func replacingAction(in caption: String, with new: String) -> String {
        var lines = caption.components(separatedBy: "\n")
        guard !lines.isEmpty else { return new }
        lines[0] = new
        return lines.joined(separator: "\n")
    }

    /// A title of 8 words or fewer that starts with a verb, or "Untitled Guide".
    /// A title for the guide: the on-device model's, when it is usable and is more than one step's caption,
    /// else one made by rules from what was clicked and the app.
    static func title(for captions: [String], apps: [String] = [], spoken: [String] = [], useModel: Bool) async -> String {
        // "Go back." and "Go forward." name no destination: never the title.
        let captions = CaptionRules.forTitle(captions.filter { !$0.isEmpty })
        let source = CaptionRules.titleSource(captions)
        // Without the model: "How to …" from what was said, else the app; never a list of what was clicked.
        let fallback = CaptionRules.suggestedTitle(spoken: spoken, apps: apps, captions: captions)
        guard !source.isEmpty, useModel, modelAvailable else { return fallback }
        do {
            let session = LanguageModelSession(model: SystemLanguageModel.default, instructions: CaptionRules.titleInstructions)
            let response = try await session.respond(to: "Step captions: \(source)", generating: GuideTitle.self)
            let title = response.content.title.trimmingCharacters(in: CharacterSet(charactersIn: " .\n"))
            if CaptionRules.isAcceptableTitle(title, source: source), !CaptionRules.isOnlyAStep(title, captions: captions),
               !CaptionRules.isClickList(title), !CaptionRules.isOnlyAboutTheApp(title, apps: apps) { return title }
        } catch {}
        return fallback
    }
}
