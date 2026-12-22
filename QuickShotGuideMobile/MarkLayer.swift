import SwiftUI
import QuickShotGuideKit

/// The colours offered for marks. An empty hex means the look's own mark colour (red).
enum MarkInk {
    static let choices: [(name: String, hex: String)] = [
        (String(localized: "Red"), ""), (String(localized: "Yellow"), "FFCC00"), (String(localized: "Green"), "34C759"),
        (String(localized: "Blue"), "0A84FF"), (String(localized: "Black"), "111114"), (String(localized: "White"), "FFFFFF"),
    ]

    static func color(_ hex: String?) -> Color {
        let c = RGBA(hex: (hex ?? "").isEmpty ? "FF3B30" : (hex ?? ""))
        return Color(red: c.r, green: c.g, blue: c.b)
    }

    static func name(_ hex: String) -> String { choices.first { $0.hex == hex }?.name ?? choices[0].name }
}

/// The marks you can put on a screenshot with a tap, and that Quick Shot Guide adds for what a step names.
enum MarkTool: String, CaseIterable {
    case box, circle, highlight, click, number

    var kind: MarkKind {
        switch self {
        case .box: .box
        case .circle: .circle
        case .highlight: .highlight
        case .click: .click
        case .number: .number
        }
    }

    var auto: AutoMark { AutoMark(rawValue: rawValue) ?? .box }

    var title: String {
        switch self {
        case .box: String(localized: "Box")
        case .circle: String(localized: "Circle")
        case .highlight: String(localized: "Highlight")
        case .click: String(localized: "Tap Marker")
        case .number: String(localized: "Number")
        }
    }

    var symbol: String {
        switch self {
        case .box: "rectangle"
        case .circle: "circle"
        case .highlight: "highlighter"
        case .click: "hand.tap"
        case .number: "1.circle"
        }
    }
}

/// A step's marks and blurs drawn over its screenshot, at whatever size the screenshot is shown.
/// The same shapes the exported page draws (`GuideLayout.markElements`), so what you see here is what is sent.
struct MarkLayer: View {
    let marks: [Mark]
    let blurs: [CGRect]

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                ForEach(Array(blurs.enumerated()), id: \.offset) { _, r in
                    Rectangle()
                        .fill(.ultraThinMaterial)
                        .frame(width: r.width * geo.size.width, height: r.height * geo.size.height)
                        .offset(x: r.minX * geo.size.width, y: r.minY * geo.size.height)
                }
                Canvas { ctx, size in Self.draw(marks, in: &ctx, size: size) }
            }
        }
    }

    static func draw(_ marks: [Mark], in ctx: inout GraphicsContext, size: CGSize) {
        // The same sizes the exported page uses (`GuideLayout.markElements`).
        let w = min(4, max(1.5, size.width * 0.0065))
        func p(_ u: CGPoint) -> CGPoint { CGPoint(x: u.x * size.width, y: u.y * size.height) }
        // Spotlights and highlights go underneath the other marks.
        let ordered = marks.filter { $0.kind == .spotlight } + marks.filter { $0.kind == .highlight }
            + marks.filter { $0.kind != .spotlight && $0.kind != .highlight }
        for raw in ordered {
            let m = raw.clamped
            let color = MarkInk.color(m.color)
            let a = p(m.start), b = p(m.end)
            let box = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
            switch m.kind {
            case .box:
                ctx.stroke(Path(roundedRect: box, cornerRadius: 4), with: .color(color), lineWidth: w)
            case .circle:
                ctx.stroke(Path(ellipseIn: box), with: .color(color), lineWidth: w)
            case .highlight:
                let ink = m.color == nil ? Color(red: 1, green: 0.86, blue: 0.1) : color
                ctx.fill(Path(roundedRect: box, cornerRadius: 2), with: .color(ink.opacity(0.38)))
            case .spotlight:
                let all = CGRect(origin: .zero, size: size)
                for r in [CGRect(x: 0, y: 0, width: all.width, height: box.minY),
                          CGRect(x: 0, y: box.maxY, width: all.width, height: all.height - box.maxY),
                          CGRect(x: 0, y: box.minY, width: box.minX, height: box.height),
                          CGRect(x: box.maxX, y: box.minY, width: all.width - box.maxX, height: box.height)] where r.width > 0.5 && r.height > 0.5 {
                    ctx.fill(Path(r), with: .color(.black.opacity(0.5)))
                }
            case .arrow:
                let angle = atan2(b.y - a.y, b.x - a.x)
                let head = max(10, w * 4.5)
                var line = Path()
                line.move(to: a)
                line.addLine(to: CGPoint(x: b.x - cos(angle) * head * 0.6, y: b.y - sin(angle) * head * 0.6))
                ctx.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: w, lineCap: .round))
                var tip = Path()
                tip.move(to: b)
                tip.addLine(to: CGPoint(x: b.x - cos(angle - 0.45) * head, y: b.y - sin(angle - 0.45) * head))
                tip.addLine(to: CGPoint(x: b.x - cos(angle + 0.45) * head, y: b.y - sin(angle + 0.45) * head))
                tip.closeSubpath()
                ctx.fill(tip, with: .color(color))
            case .click:
                let r = min(18, max(7, size.width * 0.022))
                let ring = Path(ellipseIn: CGRect(x: a.x - r, y: a.y - r, width: r * 2, height: r * 2))
                ctx.fill(ring, with: .color(color.opacity(0.22)))
                ctx.stroke(ring, with: .color(color), lineWidth: w)
                ctx.fill(Path(ellipseIn: CGRect(x: a.x - r * 0.42, y: a.y - r * 0.42, width: r * 0.84, height: r * 0.84)), with: .color(color))
            case .number:
                let r = min(30, max(14, size.width * 0.05)) / 2
                let c = CGPoint(x: min(max(a.x, r), size.width - r), y: min(max(a.y, r), size.height - r))
                let disc = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
                ctx.fill(disc, with: .color(color))
                ctx.stroke(disc, with: .color(.white), lineWidth: max(1, w * 0.6))
                let light = m.color == "FFFFFF" || m.color == "FFCC00"
                ctx.draw(Text("\(m.number ?? 1)").font(.system(size: r * 1.1, weight: .bold))
                    .foregroundStyle(light ? Color.black : Color.white), at: c)
            case .text:
                let words = (m.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !words.isEmpty else { continue }
                let label = ctx.resolve(Text(words).font(.system(size: max(11, size.width * 0.03), weight: .semibold)).foregroundStyle(.white))
                let s = label.measure(in: size)
                let r = CGRect(x: min(a.x, size.width - s.width - 14), y: a.y - s.height / 2 - 4, width: s.width + 14, height: s.height + 8)
                ctx.fill(Path(roundedRect: r, cornerRadius: 6), with: .color(color))
                ctx.draw(label, at: CGPoint(x: r.midX, y: r.midY))
            }
        }
    }

    /// Whether a touch at this unit point is on the mark.
    static func contains(_ m: Mark, _ u: CGPoint) -> Bool {
        switch m.kind {
        case .click, .number, .text:
            return abs(m.start.x - u.x) < 0.07 && abs(m.start.y - u.y) < 0.04
        case .arrow, .box, .circle, .highlight, .spotlight:
            let r = CGRect(x: min(m.start.x, m.end.x), y: min(m.start.y, m.end.y),
                           width: abs(m.end.x - m.start.x), height: abs(m.end.y - m.start.y)).insetBy(dx: -0.02, dy: -0.012)
            return r.contains(u)
        }
    }
}
