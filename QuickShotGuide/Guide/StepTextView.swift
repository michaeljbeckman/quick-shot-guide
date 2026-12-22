import SwiftUI
import AppKit
import QuickShotGuideKit

/// A step's smart text as it reads in the step list: the action, bullets, and tinted Tip and Warning boxes.
struct StepTextView: View {
    let text: String

    var body: some View {
        let blocks = StepText.parse(text)
        VStack(alignment: .leading, spacing: 3) {
            if blocks.isEmpty {
                Text("Caption").foregroundStyle(.tertiary)
            }
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, b in
                switch b {
                case .action(let t):
                    Text(t).fontWeight(.medium)
                case .paragraph(let t):
                    Text(t)
                case .bullet(let t):
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("•").fontWeight(.bold)
                        Text(t)
                    }
                    .padding(.leading, 4)
                case .note(let k, let t):
                    NoteBox(kind: k, text: t)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }
}

struct NoteBox: View {
    let kind: NoteKind
    let text: String

    var tint: Color { kind == .tip ? Color(red: 0.18, green: 0.44, blue: 0.92) : Color(red: 0.85, green: 0.28, blue: 0.06) }

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(kind == .tip ? String(localized: "TIP") : String(localized: "WARNING"))
                .font(.caption2.weight(.semibold))
                .foregroundStyle(tint)
            Text(text).font(.callout)
        }
        .padding(.vertical, 5)
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 5))
        .overlay(alignment: .leading) { Rectangle().fill(tint).frame(width: 3).clipShape(RoundedRectangle(cornerRadius: 1.5)) }
    }
}

/// Formatting buttons shown under a caption while it's being edited.
struct StepTextBar: View {
    @Binding var text: String

    var body: some View {
        HStack(spacing: 6) {
            button(String(localized: "Bullet"), "list.bullet", prefix: "- ")
            button(String(localized: "Tip"), "lightbulb", prefix: "Tip: ")
            button(String(localized: "Warning"), "exclamationmark.triangle", prefix: "Warning: ")
            Spacer()
        }
        .controlSize(.small)
    }

    private func button(_ title: String, _ symbol: String, prefix: String) -> some View {
        Button {
            StepTextEditing.appendLine(prefix, to: &text)
        } label: {
            Label(title, systemImage: symbol)
        }
        .buttonStyle(.glass)
        .focusable(false)   // keep the caption field focused while formatting
        .help(String(localized: "Add a \(title) line"))
    }
}

/// Smart editing rules for the caption field.
enum StepTextEditing {
    static func appendLine(_ prefix: String, to text: inout String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        text = trimmed.isEmpty ? prefix : trimmed + "\n" + prefix
        moveCaretToEnd()
    }

    /// Return in the caption field. Returns the new text when Return should continue or end a bullet,
    /// or nil to let Return commit the caption as usual. Only acts when the caret is at the end.
    static func handleReturn(_ text: String) -> String? {
        guard caretIsAtEnd(text) else { return nil }
        let lines = text.components(separatedBy: "\n")
        guard let last = lines.last else { return nil }
        let t = last.trimmingCharacters(in: .whitespaces)
        guard t.hasPrefix("- ") || t == "-" || t.hasPrefix("• ") else { return nil }
        if t == "-" || t == "•" || t.dropFirst(2).trimmingCharacters(in: .whitespaces).isEmpty {
            // An empty bullet ends the list.
            return lines.dropLast().joined(separator: "\n")
        }
        return text + "\n- "
    }

    static func caretIsAtEnd(_ text: String) -> Bool {
        guard let tv = NSApp.keyWindow?.firstResponder as? NSTextView else { return true }
        let r = tv.selectedRange()
        return r.length == 0 && r.location >= (tv.string as NSString).length
    }

    static func moveCaretToEnd() {
        DispatchQueue.main.async {
            guard let tv = NSApp.keyWindow?.firstResponder as? NSTextView else { return }
            tv.setSelectedRange(NSRange(location: (tv.string as NSString).length, length: 0))
        }
    }
}
