import SwiftUI
import QuickShotGuideKit

/// What Quick Shot Guide understood so far, shown instead of the raw words: the step's instruction, then a quiet row of
/// what was taken as a bullet, tip, warning, mark or blur. Each one has a menu to undo it or keep it as words.
/// The newest thing understood shows as a short line that fades. A Quick Shot Guide window, so never in a capture.
struct UnderstoodView: View {
    let said: String
    @Bindable var edits: SpokenEdits
    var placeholder = String(localized: "Listening…")
    @State private var lastFeedback: String?
    @State private var showFeedback = false

    private var result: SpokenResult {
        SpokenPipeline.process(said, markupOnly: edits.markupOnly, asWords: edits.asWords, dropped: edits.dropped)
    }

    var body: some View {
        let r = result
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                if edits.markupOnly {
                    Text(String(localized: "Markup Only")).font(.caption.weight(.semibold)).foregroundStyle(.orange)
                }
                Text(r.caption.isEmpty ? (said.isEmpty ? placeholder : (edits.markupOnly ? "" : "…")) : r.caption)
                    .font(.callout)
                    .foregroundStyle(r.caption.isEmpty ? .secondary : .primary)
                    .lineLimit(1)
                    .truncationMode(.head)
                Spacer(minLength: 0)
                if showFeedback, let lastFeedback {
                    Text(lastFeedback).font(.caption).foregroundStyle(.secondary).transition(.opacity)
                }
            }
            if !r.understood.isEmpty {
                HStack(spacing: 10) {
                    ForEach(r.understood.filter { $0.kind != .undo && $0.kind != .ignored }.suffix(4)) { u in
                        Menu {
                            Button(String(localized: "Undo")) { edits.dropped.insert(u.source) }
                            Button(String(localized: "Keep as Words")) { edits.asWords.insert(u.source) }
                        } label: {
                            Text(Self.label(u)).font(.caption).lineLimit(1)
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .help(String(localized: "Undo, or keep these words as said"))
                    }
                    Spacer(minLength: 0)
                }
                .foregroundStyle(.secondary)
            }
        }
        .onChange(of: r.feedback) { _, new in
            guard let new else { return }
            lastFeedback = new
            withAnimation(.easeOut(duration: 0.2)) { showFeedback = true }
            Task {
                try? await Task.sleep(for: .seconds(1.6))
                withAnimation(.easeIn(duration: 0.4)) { showFeedback = false }
            }
        }
    }

    static func label(_ u: Understood) -> String {
        switch u.kind {
        case .bullet: "• " + u.text
        case .tip: String(localized: "Tip: \(u.text)")
        case .warning: String(localized: "Warning: \(u.text)")
        case .title: String(localized: "Title: \(u.text)")
        case .tag: String(localized: "Tag: \(u.text)")
        case .mark, .blur: u.text
        case .undo, .ignored: ""
        }
    }
}

/// The small Markup Only switch: everything said is an instruction while it is on.
struct MarkupOnlyToggle: View {
    @Bindable var edits: SpokenEdits
    var body: some View {
        Toggle(isOn: $edits.markupOnly) {
            Image(systemName: "pencil.tip.crop.circle")
        }
        .toggleStyle(.button)
        .buttonStyle(.borderless)
        .help(edits.markupOnly ? String(localized: "Markup Only is on: what you say only marks the screenshot (\(Shortcut.markupOnly.displayString))")
                               : String(localized: "Markup Only: what you say only marks the screenshot (\(Shortcut.markupOnly.displayString))"))
        .accessibilityLabel(String(localized: "Markup Only"))
    }
}


/// The Record panel's one line: the understood step and what was understood, newest last, cut off at the front
/// when it is long, and one small menu to undo any of it, keep it as words, or remove words that were not meant
/// for the guide (someone else talking, a TV).
struct UnderstoodLine: View {
    let said: String
    @Bindable var edits: SpokenEdits
    var placeholder = ""
    @State private var feedback: String?

    var body: some View {
        let r = SpokenPipeline.process(said, markupOnly: edits.markupOnly, asWords: edits.asWords, dropped: edits.dropped)
        let items = r.understood.filter { $0.kind != .undo && $0.kind != .ignored }
        HStack(spacing: 6) {
            if edits.markupOnly {
                Text(String(localized: "Markup Only")).font(.caption.weight(.semibold)).foregroundStyle(.orange).fixedSize()
            }
            Text(Self.line(r, items: items, empty: said.isEmpty ? placeholder : ""))
                .font(.callout)
                .lineLimit(1)
                .truncationMode(.head)
                .foregroundStyle(r.caption.isEmpty && items.isEmpty ? .secondary : .primary)
            if let feedback {
                Text(feedback).font(.caption).foregroundStyle(.secondary).lineLimit(1).fixedSize().transition(.opacity)
            }
            if !said.isEmpty {
                Menu {
                    ForEach(items) { u in
                        Menu(UnderstoodView.label(u)) {
                            Button(String(localized: "Undo")) { edits.dropped.insert(u.source) }
                            Button(String(localized: "Keep as Words")) { edits.asWords.insert(u.source) }
                        }
                    }
                    if !items.isEmpty { Divider() }
                    Button(String(localized: "Remove What I Said")) { edits.dropped.insert(said) }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(String(localized: "Undo something, keep it as words, or remove words not meant for the guide"))
                .accessibilityLabel(String(localized: "What was understood"))
            }
        }
        .onChange(of: r.feedback) { _, new in
            guard let new else { return }
            withAnimation(.easeOut(duration: 0.2)) { feedback = new }
            Task {
                try? await Task.sleep(for: .seconds(1.6))
                withAnimation(.easeIn(duration: 0.4)) { if feedback == new { feedback = nil } }
            }
        }
    }

    /// "Click Save. • Wait for the tick · red circle · Save"
    static func line(_ r: SpokenResult, items: [Understood], empty: String) -> String {
        let parts = [r.caption] + items.map(UnderstoodView.label)
        let text = parts.filter { !$0.isEmpty }.joined(separator: "  ")
        return text.isEmpty ? empty : text
    }
}
