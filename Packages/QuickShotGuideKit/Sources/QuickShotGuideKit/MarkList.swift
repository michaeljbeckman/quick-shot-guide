import Foundation
import CoreGraphics

/// The colours offered for marks, on the Mac and on iPhone and iPad. An empty hex means the look's own mark colour.
public enum MarkColours {
    public static let choices: [(name: String, hex: String)] = [
        ("Red", ""), ("Yellow", "FFCC00"), ("Green", "34C759"), ("Blue", "0A84FF"),
        ("Orange", "FF9500"), ("Purple", "AF52DE"), ("Black", "111114"), ("White", "FFFFFF"),
    ]

    /// "Red" for nil or the red the spoken word gives, else the palette's name, else the hex itself.
    public static func name(_ hex: String?) -> String {
        let h = (hex ?? "").uppercased()
        if h.isEmpty || h == "FF3B30" { return "Red" }
        return choices.first { $0.hex == h }?.name ?? "#\(h)"
    }
}

/// One row in a step's list of marks: what it is, its colour and what it points at.
public struct MarkSummary: Equatable, Sendable {
    public var kind: String
    public var colour: String
    /// The words under or nearest the mark, when the screenshot's text says.
    public var target: String?
    /// "Circle · Red · Save"
    public var line: String { [kind, colour.isEmpty ? nil : colour, target].compactMap { $0 }.joined(separator: " · ") }
}

public enum MarkList {
    public static func kindName(_ k: MarkKind) -> String {
        switch k {
        case .box: "Box"
        case .circle: "Circle"
        case .highlight: "Highlight"
        case .arrow: "Arrow"
        case .spotlight: "Spotlight"
        case .click: "Click"
        case .number: "Number"
        case .text: "Label"
        }
    }

    /// Where a mark points: an arrow's head, a marker's spot, a shape's middle.
    public static func anchor(_ m: Mark) -> CGPoint {
        switch m.kind {
        case .arrow: m.end
        case .click, .number, .text: m.start
        default: CGPoint(x: (m.start.x + m.end.x) / 2, y: (m.start.y + m.end.y) / 2)
        }
    }

    public static func describe(_ m: Mark, text: ShotText) -> MarkSummary {
        var kind = kindName(m.kind)
        if m.kind == .number { kind += " \(m.number ?? 1)" }
        if m.kind == .text, let t = m.text, !t.isEmpty { kind += " “\(t)”" }
        let target = m.kind == .text ? nil : ClickCaption.hit(at: anchor(m), in: text, reach: 0.08)?.label
        return MarkSummary(kind: kind, colour: MarkColours.name(m.color), target: target)
    }

    /// A blur's row. Never names what it hides.
    public static func describeBlur(_ r: CGRect) -> MarkSummary { MarkSummary(kind: "Blur", colour: "", target: nil) }
}

extension Mark {
    /// The mark moved by a distance in unit space, kept on the picture.
    public func offset(dx: CGFloat, dy: CGFloat) -> Mark {
        var m = self
        let pts = [m.start, m.end]
        // Keep the whole mark on the picture: limit the move by its furthest corner.
        let minX = pts.map(\.x).min() ?? 0, maxX = pts.map(\.x).max() ?? 0
        let minY = pts.map(\.y).min() ?? 0, maxY = pts.map(\.y).max() ?? 0
        let ddx = min(max(dx, -minX), 1 - maxX), ddy = min(max(dy, -minY), 1 - maxY)
        m.start = CGPoint(x: m.start.x + ddx, y: m.start.y + ddy)
        m.end = CGPoint(x: m.end.x + ddx, y: m.end.y + ddy)
        return m
    }
}
