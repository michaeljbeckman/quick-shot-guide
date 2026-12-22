import SwiftUI
import QuickShotGuideKit

/// Names, icons and gesture rules for the markup tools, shared by the guide window's preview
/// and the capture workbench.
extension MarkKind {
    var title: String {
        switch self {
        case .arrow: String(localized: "Arrow")
        case .box: String(localized: "Box")
        case .circle: String(localized: "Circle")
        case .highlight: String(localized: "Highlight")
        case .click: String(localized: "Click Marker")
        case .number: String(localized: "Number")
        case .text: String(localized: "Text")
        case .spotlight: String(localized: "Spotlight")
        }
    }

    var symbol: String {
        switch self {
        case .arrow: "arrow.up.right"
        case .box: "rectangle"
        case .circle: "circle"
        case .highlight: "highlighter"
        case .click: "cursorarrow.click"
        case .number: "1.circle"
        case .text: "textformat"
        case .spotlight: "flashlight.on.fill"
        }
    }

    /// Drawn by dragging (true) or placed with a click (false).
    var dragged: Bool { Mark(kind: self, start: .zero).isDragged }
}

enum MarkEditing {
    /// The mark a finished drag or click makes, in the screenshot's unit space; nil when too small.
    static func make(_ tool: MarkKind, from a: CGPoint, to b: CGPoint, in frame: CGRect, step: Step) -> Mark? {
        guard var mark = plain(tool, from: a, to: b, in: frame, step: step) else { return nil }
        let hex = AppModel.shared?.settings.markColorHex ?? ""
        mark.color = hex.isEmpty ? nil : hex
        return mark
    }

    /// A box, circle or highlight over a rectangle already in the screenshot's unit space (a snapped target).
    static func make(_ tool: MarkKind, unitRect r: CGRect) -> Mark {
        let hex = AppModel.shared?.settings.markColorHex ?? ""
        return Mark(kind: tool, start: r.origin, end: CGPoint(x: r.maxX, y: r.maxY), color: hex.isEmpty ? nil : hex)
    }

    private static func plain(_ tool: MarkKind, from a: CGPoint, to b: CGPoint, in frame: CGRect, step: Step) -> Mark? {
        guard frame.width > 0, frame.height > 0 else { return nil }
        func unit(_ p: CGPoint) -> CGPoint { CGPoint(x: (p.x - frame.minX) / frame.width, y: (p.y - frame.minY) / frame.height) }
        let moved = hypot(b.x - a.x, b.y - a.y) >= 6
        switch tool {
        case .highlight:
            guard moved else { return nil }
            // A highlighter works like a marker: a flat swipe across a line of text gives a band one line tall.
            let band: CGFloat = 18
            var a = a, b = b
            if abs(b.y - a.y) < band {
                let mid = (a.y + b.y) / 2
                a.y = max(frame.minY, mid - band / 2); b.y = min(frame.maxY, mid + band / 2)
            }
            return Mark(kind: .highlight, start: unit(a), end: unit(b))
        case .arrow, .box, .circle, .spotlight:
            guard moved else { return nil }
            return Mark(kind: tool, start: unit(a), end: unit(b))
        case .click:
            return Mark(kind: .click, start: unit(b))
        case .number:
            return Mark(kind: .number, start: unit(b), number: step.nextMarkNumber)
        case .text:
            return Mark(kind: .text, start: unit(b), text: String(localized: "Text"))
        }
    }

    /// The area that selects a mark, a little larger than the mark.
    static func handleRect(_ m: Mark, in frame: CGRect) -> CGRect {
        func p(_ u: CGPoint) -> CGPoint { CGPoint(x: frame.minX + u.x * frame.width, y: frame.minY + u.y * frame.height) }
        let a = p(m.clamped.start), b = p(m.clamped.end)
        switch m.kind {
        case .arrow, .box, .circle, .highlight, .spotlight:
            return CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y)).insetBy(dx: -8, dy: -8)
        case .text:
            let w = CGFloat(max(4, (m.text ?? "").count)) * 8 + 20
            return CGRect(x: a.x - 6, y: a.y - 14, width: min(w, frame.maxX - a.x + 6), height: 28)
        case .click, .number:
            return CGRect(x: a.x - 16, y: a.y - 16, width: 32, height: 32)
        }
    }

    static func accessibilityName(_ m: Mark) -> String {
        switch m.kind {
        case .number: String(localized: "Number \(m.number ?? 1)")
        case .text: String(localized: "Label: \(m.text ?? "")")
        default: m.kind.title
        }
    }
}

/// What's drawn while a drag is in progress.
struct MarkDraft: View {
    let tool: MarkKind?
    let blur: Bool
    let a: CGPoint
    let b: CGPoint

    var body: some View {
        let r = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
        if blur || tool == .box || tool == .highlight || tool == .spotlight {
            Rectangle()
                .strokeBorder(Color.accentColor, lineWidth: 1.5)
                .frame(width: r.width, height: r.height)
                .offset(x: r.minX, y: r.minY)
        } else if tool == .circle {
            Ellipse()
                .strokeBorder(Color.accentColor, lineWidth: 1.5)
                .frame(width: r.width, height: r.height)
                .offset(x: r.minX, y: r.minY)
        } else if tool == .arrow {
            Path { p in p.move(to: a); p.addLine(to: b) }
                .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2, lineCap: .round))
        }
    }
}

/// A small field for typing a text label's words, shown where the label is.
struct MarkTextField: View {
    @State var text: String
    let commit: (String) -> Void
    @FocusState private var focused: Bool

    var body: some View {
        TextField(String(localized: "Label"), text: $text)
            .textFieldStyle(.roundedBorder)
            .frame(width: 180)
            .focused($focused)
            .onSubmit { commit(text) }
            .onExitCommand { commit(text) }
            .onAppear { DispatchQueue.main.async { focused = true } }
    }
}

/// The colours offered for marks. An empty hex means the look's own mark colour (red).
enum MarkPalette {
    static let choices: [(name: String, hex: String)] = [
        (String(localized: "Red"), ""), (String(localized: "Yellow"), "FFCC00"), (String(localized: "Green"), "34C759"),
        (String(localized: "Blue"), "0A84FF"), (String(localized: "Black"), "111114"), (String(localized: "White"), "FFFFFF"),
    ]

    static func color(_ hex: String) -> Color {
        let c = RGBA(hex: hex.isEmpty ? "FF3B30" : hex)
        return Color(red: c.r, green: c.g, blue: c.b)
    }

    static func name(_ hex: String) -> String {
        choices.first { $0.hex == hex }?.name ?? choices[0].name
    }

    /// The choice after `hex`, wrapping round.
    static func next(after hex: String) -> String {
        let i = choices.firstIndex { $0.hex == hex } ?? 0
        return choices[(i + 1) % choices.count].hex
    }
}

extension BlurStyle {
    var title: String {
        switch self {
        case .soft: String(localized: "Soft Blur")
        case .pixels: String(localized: "Pixels")
        case .bar: String(localized: "Black Bar")
        }
    }
}

extension CGRect {
    var area: CGFloat { width * height }
}
