import Foundation
import CoreGraphics

/// Smart framing: each step's picture shaped around what the step points at, so a guide page isn't a sheet of
/// mostly empty window. The full capture is always kept; a framing is a unit rectangle (top-left origin) on it,
/// and "Show more" turns it off for a step. Marks, the click and blurred areas are never cut out.
public enum Framing {
    /// What was said about the picture: "the whole page", "zoom in on this".
    public enum Spoken: Equatable, Sendable { case whole, tight }

    // MARK: Choosing a framing

    /// The framing for a step, or nil for the whole capture.
    /// - Parameters:
    ///   - click: where the step's click was, if it had one.
    ///   - wholeView: the whole capture is wanted anyway (first step in an app, going back, nothing confident).
    ///   - spoken: what was said about framing, which wins.
    public static func suggest(text: ShotText, click: CGPoint?, marks: [Mark], blurs: [CGRect], pixelSize: CGSize,
                               wholeView: Bool = false, spoken: Spoken? = nil) -> CGRect? {
        if spoken == .whole { return nil }
        guard let click, !(wholeView && spoken != .tight), pixelSize.width > 0, pixelSize.height > 0 else { return nil }
        let tight = spoken == .tight
        guard let hit = ClickCaption.hit(at: click, in: text) else { return nil }
        // Low confidence (the click landed in running text, not on a label): the whole window.
        if !tight, let line = text.lines.first(where: { $0.box == hit.box }), line.words.count > 6 { return nil }
        // What was clicked, then the words around it (its group, form row, toolbar or section).
        var region = hit.control?.union(hit.box) ?? hit.box
        let reachX: CGFloat = tight ? 0.02 : 0.045, reachY: CGFloat = tight ? 0.025 : 0.05
        let capW: CGFloat = tight ? 0.4 : 0.62, capH: CGFloat = tight ? 0.3 : 0.5
        var grew = true
        while grew {
            grew = false
            for line in text.lines where !region.contains(line.box) {
                // Near it, or on the same row (a form label and its control sit far apart).
                let near = line.box.insetBy(dx: -reachX, dy: -reachY).intersects(region)
                let sameRow = line.box.insetBy(dx: tight ? -0.12 : -0.22, dy: -0.004).intersects(region)
                guard near || sameRow else { continue }
                let next = region.union(line.box)
                guard next.width <= capW, next.height <= capH else { continue }
                region = next
                grew = true
            }
        }
        // A landmark, so the picture can be placed: the nearest heading above (a line in bigger type than most,
        // or a short line), up to a third of the window away ("Plugins", "Choose your seats", "Storage").
        if !tight, let landmark = landmark(above: region, in: text) { region = region.union(landmark) }
        region = region.insetBy(dx: tight ? -0.03 : -0.06, dy: tight ? -0.035 : -0.07)
        return finish(region, click: click, marks: marks, blurs: blurs, pixelSize: pixelSize, minimum: tight ? 0.26 : 0.5,
                      minimumHeight: tight ? 0.2 : 0.38, wholeAbove: tight ? 0.62 : 0.55)
    }

    /// The heading a region sits under: the nearest line above it, in bigger type than most lines or short, that
    /// overlaps it sideways, no more than a third of the picture above.
    static func landmark(above region: CGRect, in text: ShotText) -> CGRect? {
        let heights = text.lines.map(\.box.height).sorted()
        let typical = heights.isEmpty ? 0 : heights[heights.count / 2]
        return text.lines
            .filter { $0.box.maxY <= region.minY + 0.005 && region.minY - $0.box.maxY < 0.33
                && $0.box.maxX > region.minX - 0.1 && $0.box.minX < region.maxX + 0.1
                && ($0.box.height >= typical * 1.25 || $0.words.count <= 3) }
            .max { $0.box.maxY < $1.box.maxY }?.box
    }

    /// Grows a region to hold the click, every mark and blur, to a sensible size and shape, inside the picture.
    /// Nil when it would be most of the picture anyway.
    static func finish(_ start: CGRect, click: CGPoint?, marks: [Mark], blurs: [CGRect], pixelSize: CGSize, minimum: CGFloat,
                       minimumHeight: CGFloat? = nil, wholeAbove: CGFloat = 0.62) -> CGRect? {
        var r = start
        if let click { r = r.union(CGRect(x: click.x - 0.03, y: click.y - 0.03, width: 0.06, height: 0.06)) }
        for m in marks where m.kind != .click { r = r.union(bounds(of: m).insetBy(dx: -0.02, dy: -0.02)) }
        for b in blurs { r = r.union(b.insetBy(dx: -0.01, dy: -0.01)) }
        // At least `minimum` of the width, and wide rather than a sliver: 1.2 to 2.6 wide for each 1 tall, in pixels.
        let W = pixelSize.width, H = pixelSize.height
        r = grow(r, width: max(r.width, minimum))
        r = grow(r, height: max(r.height, minimumHeight ?? minimum * 0.6))
        let aspect = (r.width * W) / max(r.height * H, 1)
        if aspect < 1.2 { r = grow(r, width: r.height * H * 1.2 / W) }
        if aspect > 2.6 { r = grow(r, height: r.width * W / 2.6 / H) }
        r = clampInside(r)
        return r.width * r.height > wholeAbove ? nil : r
    }

    static func bounds(of m: Mark) -> CGRect {
        CGRect(x: min(m.start.x, m.end.x), y: min(m.start.y, m.end.y), width: abs(m.end.x - m.start.x), height: abs(m.end.y - m.start.y))
    }

    static func grow(_ r: CGRect, width w: CGFloat) -> CGRect {
        guard w > r.width else { return r }
        return r.insetBy(dx: -(min(w, 1) - r.width) / 2, dy: 0)
    }

    static func grow(_ r: CGRect, height h: CGFloat) -> CGRect {
        guard h > r.height else { return r }
        return r.insetBy(dx: 0, dy: -(min(h, 1) - r.height) / 2)
    }

    /// Moved (not shrunk) back inside 0…1 where it can be, then cut to it.
    static func clampInside(_ r: CGRect) -> CGRect {
        var r = r
        r.size.width = min(r.width, 1); r.size.height = min(r.height, 1)
        if r.minX < 0 { r.origin.x = 0 }
        if r.minY < 0 { r.origin.y = 0 }
        if r.maxX > 1 { r.origin.x = 1 - r.width }
        if r.maxY > 1 { r.origin.y = 1 - r.height }
        return r.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    // MARK: Using a framing

    /// The part of the capture a step shows: its framing (unless Show More is on), grown to keep every mark,
    /// the click and blurred area. Nil for the whole capture.
    public static func visible(_ step: Step) -> CGRect? {
        guard step.framingOff != true, let f = step.framing, f.width < 0.995 || f.height < 0.995 else { return nil }
        var r = f
        for m in step.marks { r = r.union(bounds(of: m).insetBy(dx: -0.02, dy: -0.02)) }
        for b in step.blurs { r = r.union(b) }
        r = clampInside(r)
        return r.width * r.height > 0.97 ? nil : r
    }

    /// The guide and its pictures as drawn: each framed step's picture cut to its framing, and its marks, blurs
    /// and size moved into that picture.
    public static func applied(_ guide: Guide, images: [Int: CGImage]) -> (Guide, [Int: CGImage]) {
        var g = guide
        var out = images
        for i in g.steps.indices {
            // A hidden click circle isn't drawn.
            if g.steps[i].clickHidden == true { g.steps[i].marks.removeAll { $0.kind == .click } }
            guard let f = visible(g.steps[i]) else { continue }
            var step = g.steps[i]
            func map(_ p: CGPoint) -> CGPoint { CGPoint(x: (p.x - f.minX) / f.width, y: (p.y - f.minY) / f.height) }
            step.marks = step.marks.map { m in var m = m; m.start = map(m.start); m.end = map(m.end); return m }
            step.blurs = step.blurs.map { b in
                CGRect(x: (b.minX - f.minX) / f.width, y: (b.minY - f.minY) / f.height, width: b.width / f.width, height: b.height / f.height)
            }
            step.pixelSize = CGSize(width: (step.pixelSize.width * f.width).rounded(), height: (step.pixelSize.height * f.height).rounded())
            if let image = images[i] {
                let px = CGRect(x: f.minX * CGFloat(image.width), y: f.minY * CGFloat(image.height),
                                width: f.width * CGFloat(image.width), height: f.height * CGFloat(image.height)).integral
                if let cut = image.cropping(to: px) { out[i] = cut }
            }
            step.framing = nil
            g.steps[i] = step
        }
        return (g, out)
    }

    /// Where the whole capture would sit when its framed part is drawn in `box`: editing on a framed picture
    /// keeps working in the capture's own unit space.
    public static func wholeFrame(_ box: CGRect, visible f: CGRect?) -> CGRect {
        guard let f, f.width > 0, f.height > 0 else { return box }
        let w = box.width / f.width, h = box.height / f.height
        return CGRect(x: box.minX - f.minX * w, y: box.minY - f.minY * h, width: w, height: h)
    }

    // MARK: Words

    /// "Show the whole page", "show everything", "zoom in on this", "just this part": the framing for this step,
    /// and the words without them.
    public static func spoken(_ said: String) -> (rest: String, choice: Spoken?) {
        let whole = #"(?:^|(?<=[.!?,;])\s*|\band\s+)(?:show\s+|keep\s+)?(?:the\s+)?(?:whole|entire|full)\s+(?:page|screen|window|view|thing)\b[.!?,;]?|(?:^|(?<=[.!?,;])\s*|\band\s+)show\s+(?:everything|it all)\b[.!?,;]?"#
        let tight = #"(?:^|(?<=[.!?,;])\s*|\band\s+)(?:zoom\s+in(?:\s+on\s+(?:this|that|here|it))?|just\s+(?:this|that)\s+(?:part|bit|section|area)|(?:only\s+)?this\s+section|close\s+up(?:\s+on\s+(?:this|that))?)\b[.!?,;]?"#
        for (pattern, choice) in [(whole, Spoken.whole), (tight, Spoken.tight)] {
            if let r = said.range(of: pattern, options: [.regularExpression, .caseInsensitive]) {
                var rest = said
                rest.removeSubrange(r)
                rest = rest.replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
                    .trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ",;")))
                return (rest, choice)
            }
        }
        return (said, nil)
    }
}
