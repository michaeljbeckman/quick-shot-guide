import Foundation
import CoreGraphics

public enum TextRole: String, Sendable {
    case title, meta, caption, badgeNumber, stepLabel, footer, pageNumber, markNumber, markLabel, bulletGlyph, noteLabel
}

public struct TextBox: Sendable, Equatable {
    public var frame: CGRect
    public var string: String
    public var family: FontFamily
    public var weight: FontWeight
    public var size: CGFloat
    public var color: RGBA
    public var alignment: TextAlignment
    public var role: TextRole
    public var centeredVertically: Bool
}

public struct ImageBox: Sendable, Equatable {
    public var frame: CGRect
    public var stepIndex: Int
    public var cornerRadius: CGFloat
    public var borderColor: RGBA
    public var borderWidth: CGFloat
}

/// A positioned element, in points, top-left origin.
public enum LayoutElement: Sendable, Equatable {
    case rect(CGRect, fill: RGBA?, stroke: RGBA?, lineWidth: CGFloat, cornerRadius: CGFloat)
    case ellipse(CGRect, fill: RGBA?, stroke: RGBA?, lineWidth: CGFloat)
    case line(CGPoint, CGPoint, color: RGBA, width: CGFloat)
    /// A line with a filled arrowhead at the second point.
    case arrow(CGPoint, CGPoint, color: RGBA, width: CGFloat)
    case text(TextBox)
    case image(ImageBox)
    case logo(CGRect)
    case grid(CGRect, color: RGBA, spacing: CGFloat)

    public var frame: CGRect {
        switch self {
        case .rect(let r, _, _, _, _), .ellipse(let r, _, _, _), .logo(let r), .grid(let r, _, _): r
        case .line(let a, let b, _, _), .arrow(let a, let b, _, _): CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
        case .text(let t): t.frame
        case .image(let i): i.frame
        }
    }
}

/// One PDF page or one slide, ready to draw.
public struct LaidOutPage: Sendable, Equatable {
    public var size: CGSize
    public var background: RGBA
    public var elements: [LayoutElement]
    /// Steps shown on this page, by index into `guide.steps`.
    public var stepIndices: [Int]

    public var images: [ImageBox] {
        elements.compactMap { if case .image(let b) = $0 { b } else { nil } }
    }

    public var texts: [TextBox] {
        elements.compactMap { if case .text(let t) = $0 { t } else { nil } }
    }
}

/// What the layout engine needs besides the guide.
public struct LayoutOptions: Sendable {
    public var style: StyleDefinition
    public var footer: String
    /// Size of the brand logo image, if one is set and the style shows it.
    public var logoSize: CGSize?
    public var date: Date
    /// Wide pages: the paper turned sideways.
    public var landscape: Bool

    public init(style: StyleDefinition, footer: String, logoSize: CGSize? = nil, date: Date = .now, landscape: Bool = false) {
        self.style = style
        self.footer = footer
        self.logoSize = logoSize
        self.date = date
        self.landscape = landscape
    }
}

/// One layout engine for the preview, the PDF writer and the PPTX writer, so all three match.
public enum LayoutEngine {
    // PDF page tokens.
    public static let margin: CGFloat = 54
    public static let titleSize: CGFloat = 26
    public static let metaSize: CGFloat = 10.5
    public static let badgeSize: CGFloat = 22
    public static let badgeGap: CGFloat = 10
    public static let shortCaptionSize: CGFloat = 13
    public static let fullCaptionSize: CGFloat = 12
    public static let captionToImage: CGFloat = 10
    public static let imageMaxHeight: CGFloat = 300
    public static let imageCorner: CGFloat = 6
    public static let stepGap: CGFloat = 22
    public static let footerFromBottom: CGFloat = 30
    public static let footerSize: CGFloat = 9
    public static let cardPadding: CGFloat = 8
    public static let logoMax = CGSize(width: 120, height: 40)

    // Slide tokens.
    public static let slideSize = CGSize(width: 960, height: 540)
    public static let slideMargin: CGFloat = 48
    public static let slideTitleSize: CGFloat = 40
    public static let slideMetaSize: CGFloat = 16
    public static let slideCaptionSize: CGFloat = 24
    public static let slideCaptionMinSize: CGFloat = 18
    public static let slideBadge: CGFloat = 32

    public static func meta(stepCount: Int, date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US")
        f.dateStyle = .medium
        f.timeStyle = .none
        let steps = stepCount == 1 ? "1 step" : "\(stepCount) steps"
        return "\(steps) · \(f.string(from: date))"
    }

    /// The line under a guide's title: only the parts the guide asks for, or nothing.
    public static func meta(for guide: Guide, date: Date) -> String {
        var parts: [String] = []
        if guide.showsStepCount ?? true {
            parts.append(guide.steps.count == 1 ? "1 step" : "\(guide.steps.count) steps")
        }
        if guide.showsDate ?? true {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US")
            f.dateStyle = .medium
            f.timeStyle = .none
            parts.append(f.string(from: date))
        }
        return parts.joined(separator: " · ")
    }

    /// Fits `size` inside the box, keeping its shape. Never enlarges unless asked.
    public static func fit(_ size: CGSize, maxWidth: CGFloat, maxHeight: CGFloat, allowEnlarge: Bool = false) -> CGSize {
        guard size.width > 0, size.height > 0 else { return CGSize(width: min(maxWidth, 1), height: min(maxHeight, 1)) }
        var s = min(maxWidth / size.width, maxHeight / size.height)
        if !allowEnlarge { s = min(s, 1) }
        return CGSize(width: floor(size.width * s), height: floor(size.height * s))
    }

    // MARK: PDF pages

    /// The guide as pages. Screenshots under their words are at most 300 points high; when that leaves a page
    /// half empty because the next step just misses fitting, the whole guide is set a little smaller instead.
    public static func pages(for guide: Guide, paper: PaperSize, options: LayoutOptions) -> [LaidOutPage] {
        let size = paper.size(landscape: options.landscape)
        let usable = size.height - margin * 2
        /// Pages before the last whose bottom third or more is blank.
        func halfEmpty(_ pages: [LaidOutPage]) -> Int {
            pages.dropLast().filter { page in
                let bottom = (page.images.map(\.frame.maxY) + page.texts.filter { $0.role == .caption }.map(\.frame.maxY)).max() ?? margin
                return size.height - margin - bottom > usable * 0.32
            }.count
        }
        var best = pages(for: guide, paper: paper, options: options, imageMax: imageMaxHeight)
        var waste = halfEmpty(best)
        for smaller in [250, 215] as [CGFloat] where waste > 0 {
            let tried = pages(for: guide, paper: paper, options: options, imageMax: smaller)
            let w = halfEmpty(tried)
            if w < waste { best = tried; waste = w }
        }
        return best
    }

    static func pages(for guide: Guide, paper: PaperSize, options: LayoutOptions, imageMax: CGFloat) -> [LaidOutPage] {
        let style = options.style
        let size = paper.size(landscape: options.landscape)
        let contentWidth = size.width - margin * 2
        let contentBottom = size.height - margin
        var pages: [LaidOutPage] = []
        var current = LaidOutPage(size: size, background: style.page, elements: [], stepIndices: [])
        var y = margin

        func startPage() {
            current = LaidOutPage(size: size, background: style.page, elements: [], stepIndices: [])
            if let grid = style.grid {
                current.elements.append(.grid(CGRect(origin: .zero, size: size), color: grid, spacing: style.gridSpacing))
            }
            y = margin
        }
        func finishPage() {
            addFooter(to: &current, number: pages.count + 1, style: style, footer: options.footer, contentWidth: contentWidth)
            pages.append(current)
        }

        startPage()

        // Title block.
        var titleWidth = contentWidth
        if style.showsLogo, let logo = options.logoSize {
            let l = fit(logo, maxWidth: logoMax.width, maxHeight: logoMax.height, allowEnlarge: true)
            current.elements.append(.logo(CGRect(x: size.width - margin - l.width, y: margin, width: l.width, height: l.height)))
            titleWidth -= l.width + 12
        }
        let title = guide.displayTitle
        let metaString = meta(for: guide, date: options.date)
        func text(_ string: String, x: CGFloat, y: CGFloat, width: CGFloat, family: FontFamily, weight: FontWeight, size: CGFloat,
                  color: RGBA, role: TextRole, alignment: TextAlignment = .left) -> CGFloat {
            let h = Typography.measure(string, family: family, weight: weight, size: size, width: width).height
            current.elements.append(.text(TextBox(frame: CGRect(x: x, y: y, width: width, height: h), string: string, family: family,
                                                  weight: weight, size: size, color: color, alignment: alignment, role: role,
                                                  centeredVertically: false)))
            return h
        }
        func metaLine() {
            guard !metaString.isEmpty else { return }
            y += text(metaString, x: margin, y: y, width: contentWidth, family: style.bodyFont, weight: .regular, size: metaSize,
                      color: style.secondary, role: .meta) + 4
        }
        // Each look sets its title its own way.
        switch style.character {
        case .plain:
            y += text(title, x: margin, y: y, width: titleWidth, family: style.headingFont, weight: .bold, size: titleSize,
                      color: style.text, role: .title) + 6
            if metaString.isEmpty { y += 4 } else { metaLine(); y += 6 }
            current.elements.append(.line(CGPoint(x: margin, y: y), CGPoint(x: margin + contentWidth, y: y), color: style.rule, width: 0.5))
            y += 18
        case .manual:
            // A header strip, a heavy rule, then the title.
            let strip = String(localized: "PROCEDURE")
            let count = guide.steps.count == 1 ? String(localized: "1 STEP") : String(localized: "\(guide.steps.count) STEPS")
            _ = text(count, x: margin, y: y, width: contentWidth, family: style.headingFont, weight: .semibold, size: 8,
                     color: style.badgeFill, role: .meta, alignment: .right)
            y += text(strip, x: margin, y: y, width: contentWidth / 2, family: style.headingFont, weight: .semibold, size: 8,
                      color: style.badgeFill, role: .meta) + 6
            current.elements.append(.line(CGPoint(x: margin, y: y), CGPoint(x: margin + contentWidth, y: y), color: style.text, width: 1.5))
            y += 12
            y += text(title, x: margin, y: y, width: titleWidth, family: style.bodyFont, weight: .bold, size: 23,
                      color: style.text, role: .title) + 6
            metaLine()
            y += 14
        case .midnight:
            y += text(title, x: margin, y: y, width: titleWidth, family: style.headingFont, weight: .bold, size: 30,
                      color: style.text, role: .title) + 8
            metaLine()
            y += 16
        case .notebook:
            y += text(title, x: margin, y: y, width: titleWidth, family: style.headingFont, weight: .bold, size: 28,
                      color: style.text, role: .title) + 6
            metaLine()
            current.elements.append(.line(CGPoint(x: margin, y: y + 4), CGPoint(x: margin + 46, y: y + 4), color: style.badgeFill, width: 2))
            y += 24
        case .poster:
            // The title in a black band across the top of the page.
            let big: CGFloat = 32
            let h = Typography.measure(title, family: style.headingFont, weight: .bold, size: big, width: contentWidth).height
            let band = margin * 0.7 + h + 26
            current.elements.append(.rect(CGRect(x: 0, y: 0, width: size.width, height: band),
                                          fill: style.text, stroke: nil, lineWidth: 0, cornerRadius: 0))
            _ = text(title, x: margin, y: margin * 0.7, width: contentWidth, family: style.headingFont, weight: .bold, size: big,
                     color: style.page, role: .title)
            y = band + 16
            metaLine()
            y += 10
        case .blueprint:
            // The title in a drawing sheet's title box.
            let big: CGFloat = 18, padX: CGFloat = 14, padY: CGFloat = 11
            let h = Typography.measure(title, family: style.headingFont, weight: .bold, size: big, width: contentWidth - padX * 2).height
            current.elements.append(.rect(CGRect(x: margin, y: y, width: contentWidth, height: h + padY * 2), fill: style.page,
                                          stroke: style.text, lineWidth: 1.5, cornerRadius: 0))
            _ = text(title, x: margin + padX, y: y + padY, width: contentWidth - padX * 2, family: style.headingFont, weight: .bold,
                     size: big, color: style.text, role: .title)
            y += h + padY * 2 + 8
            metaLine()
            y += 14
        }

        let shortMode = guide.captionMode == .short
        let pad = style.card == nil ? 0 : cardPadding
        // Every screenshot gets the same space. One that fills it is drawn edge to edge; a smaller one sits
        // centred on a panel (the look's own card, or a faint tint of the page), so shots of different
        // sizes still line up down the page.
        let matInset: CGFloat = 10
        let mat = style.card ?? style.page.mixed(with: style.text, 0.05)
        struct Placed {
            var size: CGSize
            var inset: CGFloat
            /// Room under the picture for a figure label or an offset shadow.
            var extra: CGFloat = 0
            var blockHeight: CGFloat { size.height + inset * 2 + extra }
        }
        /// The size a step's screenshot is drawn at in a space `width` wide, with room for the look's frame.
        /// It is never set on a panel wider than itself: a shot that has to be smaller is simply smaller.
        /// A Retina shot may grow, never past one pixel per point or half as big again.
        func place(_ step: Step, width: CGFloat, maxHeight: CGFloat) -> Placed {
            let fi = style.character.frameInset, extra = style.character.frameExtra
            let p = step.pointSize
            let inner = width - fi * 2 - (style.character == .poster ? 7 : 0)
            guard p.width > 0, p.height > 0 else {
                return Placed(size: fit(p, maxWidth: inner, maxHeight: maxHeight), inset: fi, extra: extra)
            }
            let grow = max(1, min(step.scale, 1.5))
            let s = min(inner / p.width, maxHeight / p.height, grow)
            return Placed(size: CGSize(width: floor(p.width * s), height: floor(p.height * s)), inset: fi, extra: extra)
        }
        /// The same for a cell of the two-column grid, where every picture gets the same space and a
        /// smaller one sits centred on a panel so the grid stays square.
        func placeCell(_ step: Step, width: CGFloat, maxHeight: CGFloat) -> Placed {
            let p = step.pointSize
            let inner = width - pad * 2
            guard p.width > 0, p.height > 0 else {
                return Placed(size: fit(p, maxWidth: inner, maxHeight: maxHeight), inset: pad)
            }
            let grow = max(1, min(step.scale, 1.5))
            var s = min(inner / p.width, maxHeight / p.height, grow)
            if p.width * s >= inner - 1 {
                return Placed(size: CGSize(width: floor(p.width * s), height: floor(p.height * s)), inset: pad)
            }
            s = min(s, (width - matInset * 2) / p.width)
            return Placed(size: CGSize(width: floor(p.width * s), height: floor(p.height * s)), inset: matInset)
        }

        func newPage() {
            finishPage()
            startPage()
        }
        func addText(_ s: String, _ frame: CGRect, size: CGFloat, weight: FontWeight, role: TextRole = .caption) {
            current.elements.append(.text(TextBox(frame: frame, string: s, family: style.bodyFont, weight: weight, size: size,
                                                  color: style.text, alignment: .left, role: role, centeredVertically: false)))
        }
        func addImage(_ index: Int, at origin: CGPoint, _ p: Placed, width: CGFloat, height: CGFloat? = nil) {
            if let h = height {
                // A grid cell: centred on its panel.
                if p.inset > 0 || h > p.blockHeight + 1 {
                    current.elements.append(.rect(CGRect(x: origin.x, y: origin.y, width: width, height: h),
                                                  fill: mat, stroke: nil, lineWidth: 0, cornerRadius: imageCorner + 2))
                }
                let frame = CGRect(x: origin.x + ((width - p.size.width) / 2).rounded(), y: origin.y + ((h - p.size.height) / 2).rounded(),
                                   width: p.size.width, height: p.size.height)
                current.elements.append(.image(ImageBox(frame: frame, stepIndex: index, cornerRadius: imageCorner,
                                                        borderColor: style.border, borderWidth: style.borderWidth)))
                return
            }
            // Everywhere else the picture sits at the left of its column in the look's own frame.
            let frame = CGRect(x: origin.x + p.inset, y: origin.y + p.inset, width: p.size.width, height: p.size.height)
            let outer = frame.insetBy(dx: -p.inset, dy: -p.inset)
            var corner = imageCorner, borderWidth = style.borderWidth
            switch style.character {
            case .plain:
                break
            case .midnight:
                corner = 8
            case .manual:
                // A ruled frame standing off the figure, and its number under it.
                current.elements.append(.rect(outer, fill: nil, stroke: style.border, lineWidth: 0.75, cornerRadius: 0))
                let label = String(localized: "FIG. \(index + 1)")
                current.elements.append(.text(TextBox(frame: CGRect(x: outer.minX, y: outer.maxY + 4, width: outer.width, height: 10),
                                                      string: label, family: style.headingFont, weight: .regular, size: 7,
                                                      color: style.secondary, alignment: .left, role: .meta, centeredVertically: false)))
                corner = 0; borderWidth = 0
            case .notebook:
                // A print: white border, a soft edge under it.
                current.elements.append(.rect(outer.offsetBy(dx: 0, dy: 1.5), fill: style.page.mixed(with: style.text, 0.22), stroke: nil,
                                              lineWidth: 0, cornerRadius: 1))
                current.elements.append(.rect(outer, fill: RGBA(hex: "FFFFFF"), stroke: style.border, lineWidth: 0.5, cornerRadius: 1))
                corner = 0; borderWidth = 0
            case .poster:
                // A hard shadow in the step's colour.
                current.elements.append(.rect(frame.offsetBy(dx: 6, dy: 6), fill: posterColour(index, style: style), stroke: nil,
                                              lineWidth: 0, cornerRadius: 0))
                corner = 0
            case .blueprint:
                current.elements.append(.rect(outer, fill: style.page, stroke: style.border, lineWidth: 1, cornerRadius: 0))
                corner = 0; borderWidth = 0
            }
            current.elements.append(.image(ImageBox(frame: frame, stepIndex: index, cornerRadius: corner,
                                                    borderColor: style.border, borderWidth: borderWidth)))
        }
        // A guide that moves between apps says so where the app changes.
        let namesApps = Set(guide.steps.compactMap(\.app)).count > 1
        func appLabel(_ index: Int) {
            guard namesApps, let app = guide.steps[index].app, index == 0 || guide.steps[index - 1].app != app else { return }
            let label = String(localized: "In \(app)")
            let h = Typography.measure(label, family: style.bodyFont, weight: .semibold, size: metaSize + 1, width: contentWidth).height
            if y + h + 170 > contentBottom && !current.stepIndices.isEmpty { newPage() }
            current.elements.append(.text(TextBox(frame: CGRect(x: margin, y: y, width: contentWidth, height: h), string: label,
                                                  family: style.bodyFont, weight: .semibold, size: metaSize + 1, color: style.secondary,
                                                  alignment: .left, role: .meta, centeredVertically: false)))
            y += h + 8
        }
        func mark(_ index: Int) {
            if !current.stepIndices.contains(index) { current.stepIndices.append(index) }
        }

        /// Badge (or tick box), caption, then screenshot, top to bottom. A caption taller than the room left
        /// carries on to the next page; the screenshot follows it.
        struct Flow {
            var badge: CGFloat
            var numberSize: CGFloat
            var captionSize: CGFloat
            var imageMaxHeight: CGFloat
            var onePerPage = false
        }
        func placeFlow(_ index: Int, _ step: Step, _ f: Flow) {
            let checklist = style.layout == .checklist
            let captionX = margin + f.badge + badgeGap
            let spec = TextSpec(family: style.bodyFont, size: f.captionSize, actionWeight: .semibold,
                                width: contentWidth - f.badge - badgeGap, color: style.text)
            var ps = pieces(step.caption(guide.captionMode), prefix: checklist ? "\(index + 1)." : nil)
            let textH = height(ps, spec)
            // Midnight keeps a rail down the left for its numbers and the line that joins them; the picture sits under the words.
            let rail = style.character == .midnight && !checklist
            let imageX = rail ? captionX : margin
            let imageW = rail ? contentWidth - f.badge - badgeGap : contentWidth
            var img = place(step, width: imageW, maxHeight: f.imageMaxHeight)
            // A step that would leave a big gap by moving to the next page stays here with a smaller screenshot,
            // down to half its size. Keeps pages full instead of half empty.
            let textOnlyH = max(f.badge, textH) + captionToImage
            if !f.onePerPage && !current.stepIndices.isEmpty && y + textOnlyH + img.blockHeight > contentBottom {
                // Only a little smaller: a wide shot squeezed to half its size looks lost on the page.
                let room = contentBottom - y - textOnlyH - img.inset * 2 - img.extra
                if room >= 120 && room >= img.size.height * 0.65 {
                    img = place(step, width: imageW, maxHeight: room)
                }
            }
            let imageBlockH = img.blockHeight
            let blockH = max(f.badge, textH) + captionToImage + imageBlockH

            if f.onePerPage {
                if !current.stepIndices.isEmpty { newPage() }
            } else {
                // Keep a step together when it can fit on one page; one longer than a page starts here if there's room.
                let fitsOnAPage = blockH <= contentBottom - margin
                if y + blockH > contentBottom && !current.stepIndices.isEmpty && (fitsOnAPage || contentBottom - y < f.badge + 80) {
                    newPage()
                }
            }

            let markerFrame = CGRect(x: margin, y: y, width: f.badge, height: f.badge)
            if checklist {
                let box = markerFrame.insetBy(dx: f.badge * 0.12, dy: f.badge * 0.12)
                current.elements.append(.rect(box, fill: nil, stroke: style.badgeFill, lineWidth: 1.5, cornerRadius: 3))
            } else {
                appendBadge(to: &current, number: index + 1, frame: markerFrame, style: style, numberSize: f.numberSize)
            }
            mark(index)

            // A one-line caption sits level with the badge; longer text starts at the badge's top.
            var cy = y + (ps.count == 1 && textH < f.badge ? (f.badge - textH) / 2 : 0)
            var bottom = y + f.badge
            var first = true
            while !ps.isEmpty {
                var p = ps.removeFirst()
                var g = first ? 0 : gap(before: p, spec)
                // Text taller than the room left carries on to the next page; the screenshot follows it.
                while cy + g + height(p, spec) > contentBottom {
                    let freshPage = cy == y
                    if let (head, tail) = split(p, room: contentBottom - cy - g, spec) {
                        current.elements += elements(head, x: captionX, y: cy + g, spec)
                        p = tail
                    } else if freshPage {
                        break   // can't fit even one line on an empty page: draw it anyway rather than loop
                    }
                    newPage(); mark(index)
                    cy = y; bottom = y; g = 0
                }
                current.elements += elements(p, x: captionX, y: cy + g, spec)
                cy += g + height(p, spec)
                bottom = max(bottom, cy)
                first = false
            }
            var iy = bottom + captionToImage
            if iy + imageBlockH > contentBottom {
                newPage(); mark(index)
                iy = y
            }
            addImage(index, at: CGPoint(x: imageX, y: iy), img, width: imageW)
            // Midnight joins one number to the next with a line down the margin, where the step stayed on its page.
            if rail, iy > markerFrame.maxY, index < guide.steps.count - 1,
               current.elements.contains(where: { if case .text(let t) = $0 { t.role == .badgeNumber && t.frame == markerFrame } else { false } }) {
                let x = markerFrame.midX
                current.elements.append(.line(CGPoint(x: x, y: markerFrame.maxY + 5), CGPoint(x: x, y: min(iy + imageBlockH + stepGap - 5, contentBottom)),
                                              color: style.rule, width: 1))
            }
            y = iy + imageBlockH + stepGap
        }

        let badgeSize = style.character.badgeWidth
        let stack = Flow(badge: badgeSize, numberSize: 11, captionSize: shortMode ? shortCaptionSize : fullCaptionSize,
                         imageMaxHeight: imageMax)

        /// Words on the left, picture on the right. False when the row is too tall for a page; the caller
        /// then stacks the step instead.
        func placeBeside(_ index: Int, _ step: Step) -> Bool {
            let leftW = (contentWidth * 0.38).rounded(), gap: CGFloat = 20
            let rightW = contentWidth - leftW - gap
            let capX = margin + badgeSize + badgeGap
            let spec = TextSpec(family: style.bodyFont, size: shortMode ? shortCaptionSize : fullCaptionSize, actionWeight: .semibold,
                                width: leftW - badgeSize - badgeGap, color: style.text)
            let ps = pieces(step.caption(guide.captionMode))
            let textH = height(ps, spec)
            // A phone screenshot is about twice as tall as it is wide: give it most of a page's height, so its
            // words can still be read, instead of the 260 points a short, wide shot gets.
            let tall = step.pointSize.height >= step.pointSize.width * 1.6
            // When the whole guide is set smaller to fill its pages, these shrink in step.
            let img = place(step, width: rightW, maxHeight: ((tall ? 430 : 260) * imageMax / imageMaxHeight).rounded())
            let rowH = max(badgeSize, textH, img.blockHeight)
            if rowH > contentBottom - margin - 60 { return false }
            if y + rowH > contentBottom && !current.stepIndices.isEmpty { newPage() }
            appendBadge(to: &current, number: index + 1, frame: CGRect(x: margin, y: y, width: badgeSize, height: badgeSize),
                        style: style, numberSize: 11)
            let top = y + (ps.count == 1 ? max(0, (badgeSize - textH) / 2) : 0)
            current.elements += column(ps, x: capX, y: top, spec).elements
            addImage(index, at: CGPoint(x: margin + leftW + gap, y: y), img, width: rightW)
            mark(index)
            y += rowH + stepGap + 6
            return true
        }

        /// Two phone-shaped screenshots side by side, each under its own number and words, as tall as the
        /// page allows. One phone screenshot beside its words leaves most of a page empty; two fill it.
        /// False when the two steps don't suit it (not both phone-shaped, an app label between them, long text).
        func placePair(_ index: Int) -> Bool {
            let pair = [index, index + 1]
            func phoneShaped(_ s: Step) -> Bool { s.pointSize.width > 0 && s.pointSize.height >= s.pointSize.width * 1.6 }
            guard pair.allSatisfy({ phoneShaped(guide.steps[$0]) }) else { return false }
            if namesApps, guide.steps[index + 1].app != guide.steps[index].app { return false }
            let gapX: CGFloat = 24
            let colW = ((contentWidth - gapX) / 2).rounded(.down)
            let spec = TextSpec(family: style.bodyFont, size: shortMode ? shortCaptionSize : fullCaptionSize, actionWeight: .semibold,
                                width: colW - badgeSize - badgeGap, color: style.text)
            let texts = pair.map { pieces(guide.steps[$0].caption(guide.captionMode)) }
            let heights = texts.map { height($0, spec) }
            let topH = max(badgeSize, heights.max() ?? 0)
            guard topH <= 150 else { return false }
            var room = contentBottom - y - topH - captionToImage
            if room < 320 {
                guard !current.stepIndices.isEmpty else { return false }
                newPage()
                room = contentBottom - y - topH - captionToImage
            }
            let images = pair.map { i -> Placed in
                let first = place(guide.steps[i], width: colW, maxHeight: room)
                let frame = first.blockHeight - first.size.height
                return frame > 0 ? place(guide.steps[i], width: colW, maxHeight: room - frame) : first
            }
            for (col, i) in pair.enumerated() {
                let x = margin + CGFloat(col) * (colW + gapX)
                appendBadge(to: &current, number: i + 1, frame: CGRect(x: x, y: y, width: badgeSize, height: badgeSize),
                            style: style, numberSize: 11)
                let top = y + (texts[col].count == 1 ? max(0, (badgeSize - heights[col]) / 2) : 0)
                current.elements += column(texts[col], x: x + badgeSize + badgeGap, y: top, spec).elements
                addImage(i, at: CGPoint(x: x, y: y + topH + captionToImage), images[col], width: colW)
                mark(i)
            }
            y += topH + captionToImage + (images.map(\.blockHeight).max() ?? 0) + stepGap + 6
            return true
        }

        switch style.layout {
        case .stack, .checklist:
            for (index, step) in guide.steps.enumerated() {
                appLabel(index)
                // Standard: a tall shot that would fill less than half the width under its words sits beside them
                // instead, so the page isn't half empty.
                if style.layout == .stack, step.pointSize.height > step.pointSize.width * 1.1,
                   place(step, width: contentWidth, maxHeight: imageMax).size.width < contentWidth * 0.5,
                   placeBeside(index, step) {
                    continue
                }
                placeFlow(index, step, stack)
            }
            if style.layout == .checklist && !guide.steps.isEmpty {
                // Sign-off lines for procedures someone ticks through.
                let lineY: CGFloat = 34
                if y + lineY + 20 > contentBottom { newPage() }
                y += 12
                let half = (contentWidth - 24) / 2
                for (i, label) in [String(localized: "Completed by"), String(localized: "Date")].enumerated() {
                    let x = margin + CGFloat(i) * (half + 24)
                    current.elements.append(.line(CGPoint(x: x, y: y + lineY), CGPoint(x: x + half, y: y + lineY), color: style.secondary, width: 0.75))
                    let h = Typography.measure(label, family: style.bodyFont, weight: .regular, size: metaSize, width: half).height
                    current.elements.append(.text(TextBox(frame: CGRect(x: x, y: y + lineY + 4, width: half, height: h), string: label,
                                                          family: style.bodyFont, weight: .regular, size: metaSize, color: style.secondary,
                                                          alignment: .left, role: .meta, centeredVertically: false)))
                }
                y += lineY + 20
            }

        case .bigType:
            let big = Flow(badge: 40, numberSize: 20, captionSize: shortMode ? 22 : 18,
                           imageMaxHeight: min(460, contentBottom - margin - 130 - matInset * 2), onePerPage: true)   // room for the text in landscape
            for (index, step) in guide.steps.enumerated() { placeFlow(index, step, big) }

        case .cheatSheet:
            // Two columns of small steps; long text is cut after about eight lines with an ellipsis.
            let gapX: CGFloat = 18, cellBadge: CGFloat = 18, cellCaption: CGFloat = 10.5
            let colW = (contentWidth - gapX) / 2
            let capX = cellBadge + 8
            let spec = TextSpec(family: style.bodyFont, size: cellCaption, actionWeight: .semibold, width: colW - cellBadge - 8, color: style.text)
            let maxTextH = cellCaption * 1.3 * 8
            var row = 0
            while row < guide.steps.count {
                let indices = Array(row..<min(row + 2, guide.steps.count))
                var cells: [(index: Int, ps: [Piece], textH: CGFloat, top: CGFloat, img: Placed)] = []
                for i in indices {
                    let ps = pieces(guide.steps[i].caption(guide.captionMode))
                    let textH = min(height(ps, spec), maxTextH)
                    let img = placeCell(guide.steps[i], width: colW, maxHeight: 150)
                    cells.append((i, ps, textH, max(cellBadge, textH), img))
                }
                // One line for every picture in the row, and one height: the grid stays square.
                let topH = cells.map(\.top).max() ?? 0
                let imgH = cells.map(\.img.blockHeight).max() ?? 0
                let rowH = topH + 8 + imgH
                if y + rowH > contentBottom && !current.stepIndices.isEmpty { newPage() }
                for (col, cell) in cells.enumerated() {
                    let x = margin + CGFloat(col) * (colW + gapX)
                    appendBadge(to: &current, number: cell.index + 1, frame: CGRect(x: x, y: y, width: cellBadge, height: cellBadge),
                                style: style, numberSize: 9)
                    let top = y + (cell.ps.count == 1 ? max(0, (cellBadge - cell.textH) / 2) : 0)
                    current.elements += column(cell.ps, x: x + capX, y: top, spec, maxHeight: maxTextH).elements
                    addImage(cell.index, at: CGPoint(x: x, y: y + topH + 8), cell.img, width: colW, height: imgH)
                    mark(cell.index)
                }
                y += rowH + 18
                row += 2
            }

        case .handbook, .auto:
            var index = 0
            while index < guide.steps.count {
                let step = guide.steps[index]
                appLabel(index)
                // Auto: two phone screenshots in a row share the page, side by side.
                if style.layout == .auto, index + 1 < guide.steps.count, placePair(index) {
                    index += 2
                    continue
                }
                // Auto: only a shot taller than it is wide sits beside its words; a wide one runs full width.
                if style.layout == .auto && step.pointSize.height <= step.pointSize.width * 1.1 {
                    placeFlow(index, step, stack)
                } else if !placeBeside(index, step) {
                    placeFlow(index, step, stack)
                }
                index += 1
            }
        }
        finishPage()
        return addMarks(pages, guide: guide, style: style)
    }

    /// Poster's three colours, taken in turn. A colour chosen for the guide replaces all three.
    static let posterColours = [RGBA(hex: "FFD43B"), RGBA(hex: "4C6EF5"), RGBA(hex: "FF6B4A")]

    static func posterColour(_ index: Int, style: StyleDefinition) -> RGBA {
        style.badgeFill == posterColours[0] ? posterColours[index % posterColours.count] : style.badgeFill
    }

    /// The step marker, drawn the look's own way.
    static func appendBadge(to page: inout LaidOutPage, number: Int, frame: CGRect, style: StyleDefinition, numberSize: CGFloat) {
        func label(_ string: String, family: FontFamily, size: CGFloat, color: RGBA, alignment: TextAlignment = .center, centred: Bool = true) {
            page.elements.append(.text(TextBox(frame: frame, string: string, family: family, weight: .bold, size: size, color: color,
                                               alignment: alignment, role: .badgeNumber, centeredVertically: centred)))
        }
        let side = frame.height
        switch style.character {
        case .manual:
            // "01", "02": big numerals, no disc.
            label(String(format: "%02d", number), family: style.headingFont, size: (side * 0.6).rounded(), color: style.badgeFill,
                  alignment: .left, centred: side < 30)
            return
        case .notebook:
            label("\(number).", family: style.headingFont, size: max(numberSize + 2, side * 0.62), color: style.badgeFill, alignment: .left)
            return
        case .poster:
            page.elements.append(.rect(frame, fill: posterColour(number - 1, style: style), stroke: nil, lineWidth: 0, cornerRadius: 0))
            label("\(number)", family: style.headingFont, size: (side * 0.62).rounded(), color: style.badgeNumber)
            return
        case .blueprint:
            // Lettered like the callouts on a drawing; past Z, numbers.
            let inset = frame.insetBy(dx: 0.75, dy: 0.75)
            page.elements.append(.rect(inset, fill: style.page, stroke: style.badgeFill, lineWidth: 1.25, cornerRadius: 0))
            let letter = number <= 26 ? String(UnicodeScalar(UInt8(64 + number))) : "\(number)"
            label(letter, family: style.headingFont, size: max(numberSize, side * 0.5), color: style.badgeNumber)
            return
        case .plain, .midnight:
            break
        }
        switch style.badgeKind {
        case .filled:
            page.elements.append(.ellipse(frame, fill: style.badgeFill, stroke: nil, lineWidth: 0))
        case .outline:
            let inset = frame.insetBy(dx: style.badgeLineWidth / 2, dy: style.badgeLineWidth / 2)
            page.elements.append(.ellipse(inset, fill: nil, stroke: style.badgeFill, lineWidth: style.badgeLineWidth))
        }
        label("\(number)", family: style.headingFont, size: side > 23 ? numberSize + 2 : numberSize, color: style.badgeNumber)
    }

    static func addFooter(to page: inout LaidOutPage, number: Int, style: StyleDefinition, footer: String, contentWidth: CGFloat) {
        let h = Typography.measure("0", family: style.bodyFont, weight: .regular, size: footerSize, width: 100).height
        let y = page.size.height - footerFromBottom - h
        if !footer.isEmpty {
            page.elements.append(.text(TextBox(frame: CGRect(x: margin, y: y, width: contentWidth * 0.7, height: h), string: footer,
                                               family: style.bodyFont, weight: .regular, size: footerSize, color: style.secondary,
                                               alignment: .left, role: .footer, centeredVertically: false)))
        }
        page.elements.append(.text(TextBox(frame: CGRect(x: margin + contentWidth * 0.7, y: y, width: contentWidth * 0.3, height: h),
                                           string: "\(number)", family: style.bodyFont, weight: .regular, size: footerSize,
                                           color: style.secondary, alignment: .right, role: .pageNumber, centeredVertically: false)))
    }

    // MARK: Slides

    public static func slides(for guide: Guide, options: LayoutOptions) -> [LaidOutPage] {
        let style = options.style
        let size = slideSize
        let m = slideMargin
        var slides: [LaidOutPage] = []

        func blank() -> LaidOutPage {
            var s = LaidOutPage(size: size, background: style.page, elements: [], stepIndices: [])
            if let grid = style.grid {
                s.elements.append(.grid(CGRect(origin: .zero, size: size), color: grid, spacing: style.gridSpacing))
            }
            return s
        }
        func footer(_ s: inout LaidOutPage) {
            guard !options.footer.isEmpty else { return }
            let h = Typography.measure(options.footer, family: style.bodyFont, weight: .regular, size: 11, width: 600).height
            s.elements.append(.text(TextBox(frame: CGRect(x: m, y: size.height - 28 - h, width: 600, height: h), string: options.footer,
                                            family: style.bodyFont, weight: .regular, size: 11, color: style.secondary,
                                            alignment: .left, role: .footer, centeredVertically: false)))
        }

        // Title slide.
        var titleSlide = blank()
        var titleWidth = size.width - m * 2 - 16
        if style.showsLogo, let logo = options.logoSize {
            let l = fit(logo, maxWidth: logoMax.width, maxHeight: logoMax.height, allowEnlarge: true)
            titleSlide.elements.append(.logo(CGRect(x: size.width - m - l.width, y: 40, width: l.width, height: l.height)))
            titleWidth = min(titleWidth, size.width - m * 2 - l.width)
        }
        let title = guide.displayTitle
        let tH = Typography.measure(title, family: style.headingFont, weight: .bold, size: slideTitleSize, width: titleWidth).height
        let metaString = meta(for: guide, date: options.date)
        let mH = metaString.isEmpty ? 0 : Typography.measure(metaString, family: style.bodyFont, weight: .regular, size: slideMetaSize, width: titleWidth).height
        let top = max(m, (size.height - (tH + 14 + mH)) / 2)
        titleSlide.elements.append(.text(TextBox(frame: CGRect(x: m + 16, y: top, width: titleWidth, height: tH), string: title,
                                                 family: style.headingFont, weight: .bold, size: slideTitleSize, color: style.text,
                                                 alignment: .left, role: .title, centeredVertically: false)))
        if !metaString.isEmpty {
            titleSlide.elements.append(.text(TextBox(frame: CGRect(x: m + 16, y: top + tH + 14, width: titleWidth, height: mH),
                                                     string: metaString, family: style.bodyFont, weight: .regular,
                                                     size: slideMetaSize, color: style.secondary, alignment: .left, role: .meta,
                                                     centeredVertically: false)))
        }
        footer(&titleSlide)
        slides.append(titleSlide)

        let total = guide.steps.count
        let pad = style.card == nil ? 0 : cardPadding
        func addSlideImage(_ s: inout LaidOutPage, _ index: Int, _ frame: CGRect) {
            if let card = style.card {
                s.elements.append(.rect(frame.insetBy(dx: -pad, dy: -pad), fill: card, stroke: nil, lineWidth: 0, cornerRadius: imageCorner + 2))
            }
            s.elements.append(.image(ImageBox(frame: frame, stepIndex: index, cornerRadius: imageCorner,
                                              borderColor: style.border, borderWidth: style.borderWidth)))
        }

        if style.layout == .cheatSheet {
            // Four steps to a slide, two by two.
            let gap: CGFloat = 24, top: CGFloat = 40
            let bottom = size.height - (options.footer.isEmpty ? m : 56)
            let cellW = (size.width - m * 2 - gap) / 2, cellH = (bottom - top - gap) / 2
            var start = 0
            while start < total {
                var s = blank()
                for (k, index) in (start..<min(start + 4, total)).enumerated() {
                    let step = guide.steps[index]
                    let x = m + CGFloat(k % 2) * (cellW + gap), y = top + CGFloat(k / 2) * (cellH + gap)
                    appendBadge(to: &s, number: index + 1, frame: CGRect(x: x, y: y, width: 24, height: 24), style: style, numberSize: 11)
                    var capBottom = y + 24
                    let caption = StepText.action(step.caption(guide.captionMode))   // four to a slide: the action only
                    if !caption.isEmpty {
                        let text = truncate(caption, family: style.bodyFont, weight: .semibold, size: 14, width: cellW - 34, maxLines: 2)
                        let h = Typography.measure(text, family: style.bodyFont, weight: .semibold, size: 14, width: cellW - 34).height
                        s.elements.append(.text(TextBox(frame: CGRect(x: x + 34, y: y + max(0, (24 - h) / 2), width: cellW - 34, height: h),
                                                        string: text, family: style.bodyFont, weight: .semibold, size: 14,
                                                        color: style.text, alignment: .left, role: .caption, centeredVertically: false)))
                        capBottom = max(capBottom, y + h)
                    }
                    let areaTop = capBottom + 8
                    let img = fit(step.pointSize, maxWidth: cellW - pad * 2, maxHeight: max(y + cellH - areaTop - pad * 2, 30))
                    addSlideImage(&s, index, CGRect(x: x + pad + (cellW - pad * 2 - img.width) / 2, y: areaTop + pad, width: img.width, height: img.height))
                    s.stepIndices.append(index)
                }
                footer(&s)
                slides.append(s)
                start += 4
            }
            return addMarks(slides, guide: guide, style: style)
        }

        for (index, step) in guide.steps.enumerated() {
            var s = blank()
            let badge = CGRect(x: m, y: 40, width: slideBadge, height: slideBadge)
            if style.layout == .checklist {
                s.elements.append(.rect(badge.insetBy(dx: 4, dy: 4), fill: nil, stroke: style.badgeFill, lineWidth: 2, cornerRadius: 4))
            } else {
                appendBadge(to: &s, number: index + 1, frame: badge, style: style, numberSize: 14)
            }
            let label = "Step \(index + 1) of \(total)"
            let lH = Typography.measure(label, family: style.bodyFont, weight: .regular, size: 14, width: 300).height
            s.elements.append(.text(TextBox(frame: CGRect(x: badge.maxX + 12, y: badge.midY - lH / 2, width: 300, height: lH),
                                            string: label, family: style.bodyFont, weight: .regular, size: 14,
                                            color: style.secondary, alignment: .left, role: .stepLabel, centeredVertically: false)))

            let caption = step.caption(guide.captionMode)
            let ps = pieces(caption)
            // Bullets and notes need room: such a step puts its text on the left and its picture on the right.
            let tall = style.layout == .handbook || step.pointSize.height > step.pointSize.width * 1.1 || ps.count > 1
            let bottom = size.height - (options.footer.isEmpty ? m : 56)
            let pad = style.card == nil ? 0 : cardPadding
            let captionTop = badge.maxY + 18
            let captionArea: CGRect
            let imageArea: CGRect
            if tall {
                captionArea = CGRect(x: m, y: captionTop, width: 360, height: bottom - captionTop)
                imageArea = CGRect(x: m + 360 + 32, y: 40, width: size.width - m - (m + 360 + 32), height: bottom - 40)
            } else {
                captionArea = CGRect(x: m, y: captionTop, width: size.width - m * 2, height: 0)
                imageArea = .zero
            }
            var captionBottom = captionTop
            if ps.count > 1 || (tall && !caption.isEmpty) {
                // Largest size from 24 pt down to 16 pt at which all the text fits; at 16 pt it's cut to fit.
                var spec = TextSpec(family: style.bodyFont, size: slideCaptionSize, actionWeight: .semibold, width: captionArea.width, color: style.text)
                while spec.size > 16 && height(ps, spec) > captionArea.height { spec.size -= 1 }
                let laid = column(ps, x: captionArea.minX, y: captionTop, spec, maxHeight: captionArea.height)
                s.elements += laid.elements
                captionBottom = captionTop + laid.height
            } else if !caption.isEmpty {
                let maxLines = tall ? 8 : 2
                let fitted = fitCaption(StepText.action(caption), family: style.bodyFont, weight: .semibold, width: captionArea.width, maxLines: maxLines)
                let h = Typography.measure(fitted.text, family: style.bodyFont, weight: .semibold, size: fitted.size,
                                           width: captionArea.width).height
                s.elements.append(.text(TextBox(frame: CGRect(x: captionArea.minX, y: captionTop, width: captionArea.width, height: h),
                                                string: fitted.text, family: style.bodyFont, weight: .semibold, size: fitted.size,
                                                color: style.text, alignment: .left, role: .caption, centeredVertically: false)))
                captionBottom = captionTop + h
            }
            let area = tall ? imageArea : CGRect(x: m, y: captionBottom + 20, width: size.width - m * 2, height: bottom - captionBottom - 20)
            let img = fit(step.pointSize, maxWidth: area.width - pad * 2, maxHeight: max(area.height - pad * 2, 40))
            let ix = area.minX + (area.width - img.width) / 2
            let iy = area.minY + (tall ? (area.height - img.height) / 2 : 0)
            if let card = style.card {
                s.elements.append(.rect(CGRect(x: ix - pad, y: iy - pad, width: img.width + pad * 2, height: img.height + pad * 2),
                                        fill: card, stroke: nil, lineWidth: 0, cornerRadius: imageCorner + 2))
            }
            s.elements.append(.image(ImageBox(frame: CGRect(x: ix, y: iy, width: img.width, height: img.height), stepIndex: index,
                                              cornerRadius: imageCorner, borderColor: style.border, borderWidth: style.borderWidth)))
            s.stepIndices = [index]
            footer(&s)
            slides.append(s)
        }
        return addMarks(slides, guide: guide, style: style)
    }

    // MARK: Step text (action, bullets, tip and warning boxes)

    /// One piece of a step's text as laid out in a column. Long pieces can be split across pages;
    /// the continuation of a bullet or note keeps its indent but not its bullet or label.
    struct Piece {
        enum Kind: Equatable { case action, paragraph, bullet, bulletMore, note(NoteKind), noteMore(NoteKind) }
        var kind: Kind
        var text: String
    }

    /// Text settings for one column of step text.
    struct TextSpec {
        var family: FontFamily
        var size: CGFloat
        var actionWeight: FontWeight
        var width: CGFloat
        var color: RGBA
        var indent: CGFloat { (size * 1.25).rounded() }
        var notePad: CGFloat { (size * 0.6).rounded() }
        var noteBar: CGFloat { 3 }
        var labelSize: CGFloat { (size * 0.8).rounded(.down) }
    }

    static func noteColors(_ kind: NoteKind) -> (accent: RGBA, fill: RGBA) {
        let accent = kind == .tip ? RGBA(hex: "2F6FEB") : RGBA(hex: "D9480F")
        var fill = accent; fill.a = 0.12
        return (accent, fill)
    }

    static func pieces(_ text: String, prefix: String? = nil) -> [Piece] {
        var out: [Piece] = StepText.parse(text).map { b in
            switch b {
            case .action(let t): Piece(kind: .action, text: t)
            case .paragraph(let t): Piece(kind: .paragraph, text: t)
            case .bullet(let t): Piece(kind: .bullet, text: t)
            case .note(let k, let t): Piece(kind: .note(k), text: t)
            }
        }
        if let prefix {
            if let i = out.firstIndex(where: { $0.kind == .action }) { out[i].text = prefix + "  " + out[i].text }
            else { out.insert(Piece(kind: .action, text: prefix), at: 0) }
        }
        return out
    }

    private static func textWidth(_ p: Piece, _ s: TextSpec) -> CGFloat {
        switch p.kind {
        case .action, .paragraph: s.width
        case .bullet, .bulletMore: s.width - s.indent
        case .note, .noteMore: s.width - s.notePad * 2 - s.noteBar
        }
    }

    private static func weight(_ p: Piece, _ s: TextSpec) -> FontWeight { p.kind == .action ? s.actionWeight : .regular }

    static func gap(before p: Piece, _ s: TextSpec) -> CGFloat {
        switch p.kind {
        case .note: (s.size * 0.7).rounded()
        case .bulletMore, .noteMore: 0
        default: (s.size * 0.35).rounded()
        }
    }

    static func height(_ p: Piece, _ s: TextSpec) -> CGFloat {
        let body = p.text.isEmpty ? 0 : Typography.measure(p.text, family: s.family, weight: weight(p, s), size: s.size, width: textWidth(p, s)).height
        switch p.kind {
        case .note:
            let label = Typography.measure("Tip", family: s.family, weight: .semibold, size: s.labelSize, width: 200).height
            return s.notePad + label + 2 + body + s.notePad
        case .noteMore:
            return s.notePad + body + s.notePad
        default:
            return body
        }
    }

    static func height(_ ps: [Piece], _ s: TextSpec) -> CGFloat {
        ps.enumerated().reduce(0) { $0 + ($1.offset == 0 ? 0 : gap(before: $1.element, s)) + height($1.element, s) }
    }

    /// Splits a piece so the first part fits in `room`; nil when not even one line fits.
    static func split(_ p: Piece, room: CGFloat, _ s: TextSpec) -> (Piece, Piece)? {
        let chrome: CGFloat
        switch p.kind {
        case .note: chrome = s.notePad * 2 + 2 + Typography.measure("Tip", family: s.family, weight: .semibold, size: s.labelSize, width: 200).height
        case .noteMore: chrome = s.notePad * 2
        default: chrome = 0
        }
        let (head, tail) = Typography.split(p.text, family: s.family, weight: weight(p, s), size: s.size, width: textWidth(p, s), maxHeight: room - chrome)
        guard !head.isEmpty, !tail.isEmpty else { return nil }
        let more: Piece.Kind = switch p.kind {
        case .bullet, .bulletMore: .bulletMore
        case .note(let k), .noteMore(let k): .noteMore(k)
        case .action: .paragraph
        default: p.kind
        }
        var first = p; first.text = head
        return (first, Piece(kind: more, text: tail))
    }

    /// Cuts a piece to fit `room`, ending with an ellipsis; nil when nothing fits.
    static func truncate(_ p: Piece, room: CGFloat, _ s: TextSpec) -> Piece? {
        guard let (head, _) = split(p, room: room, s) else { return nil }
        var out = head
        let lines = Typography.lineCount(head.text, family: s.family, weight: weight(p, s), size: s.size, width: textWidth(p, s))
        out.text = truncate(head.text + " …", family: s.family, weight: weight(p, s), size: s.size, width: textWidth(p, s), maxLines: max(1, lines))
        return out
    }

    static func elements(_ p: Piece, x: CGFloat, y: CGFloat, _ s: TextSpec) -> [LayoutElement] {
        let h = height(p, s)
        func text(_ t: String, _ frame: CGRect, weight: FontWeight, size: CGFloat, color: RGBA, role: TextRole = .caption) -> LayoutElement {
            .text(TextBox(frame: frame, string: t, family: s.family, weight: weight, size: size, color: color,
                          alignment: .left, role: role, centeredVertically: false))
        }
        let bodyH = p.text.isEmpty ? 0 : Typography.measure(p.text, family: s.family, weight: weight(p, s), size: s.size, width: textWidth(p, s)).height
        switch p.kind {
        case .action, .paragraph:
            return [text(p.text, CGRect(x: x, y: y, width: s.width, height: h), weight: weight(p, s), size: s.size, color: s.color)]
        case .bullet, .bulletMore:
            var out: [LayoutElement] = []
            if p.kind == .bullet {
                let lineH = Typography.measure("•", family: s.family, weight: .regular, size: s.size, width: s.indent).height
                out.append(text("•", CGRect(x: x + 2, y: y, width: s.indent, height: lineH), weight: .bold, size: s.size, color: s.color, role: .bulletGlyph))
            }
            out.append(text(p.text, CGRect(x: x + s.indent, y: y, width: s.width - s.indent, height: bodyH), weight: .regular, size: s.size, color: s.color))
            return out
        case .note(let k), .noteMore(let k):
            let c = noteColors(k)
            var out: [LayoutElement] = [
                .rect(CGRect(x: x, y: y, width: s.width, height: h), fill: c.fill, stroke: nil, lineWidth: 0, cornerRadius: 5),
                .rect(CGRect(x: x, y: y, width: s.noteBar, height: h), fill: c.accent, stroke: nil, lineWidth: 0, cornerRadius: 1.5),
            ]
            var ty = y + s.notePad
            let tx = x + s.noteBar + s.notePad
            if case .note = p.kind {
                let lh = Typography.measure(k.label, family: s.family, weight: .semibold, size: s.labelSize, width: 200).height
                out.append(text(k.label.uppercased(), CGRect(x: tx, y: ty, width: textWidth(p, s), height: lh), weight: .semibold,
                                size: s.labelSize, color: c.accent, role: .noteLabel))
                ty += lh + 2
            }
            out.append(text(p.text, CGRect(x: tx, y: ty, width: textWidth(p, s), height: bodyH), weight: .regular, size: s.size, color: s.color))
            return out
        }
    }

    /// Lays pieces out top to bottom in one box. With `maxHeight`, stops where the box is full and
    /// cuts the last piece with an ellipsis. Returns the elements and the height used.
    static func column(_ ps: [Piece], x: CGFloat, y: CGFloat, _ s: TextSpec, maxHeight: CGFloat? = nil) -> (elements: [LayoutElement], height: CGFloat) {
        var out: [LayoutElement] = []
        var cy = y
        for (i, p) in ps.enumerated() {
            let g = i == 0 ? 0 : gap(before: p, s)
            let h = height(p, s)
            if let maxHeight, cy + g + h > y + maxHeight {
                if let cut = truncate(p, room: y + maxHeight - cy - g, s) {
                    out += elements(cut, x: x, y: cy + g, s)
                    cy += g + height(cut, s)
                }
                break
            }
            out += elements(p, x: x, y: cy + g, s)
            cy += g + h
        }
        return (out, cy - y)
    }

    // MARK: Markup

    /// Puts each step's markup on top of its screenshot, wherever the layout placed it.
    static func addMarks(_ pages: [LaidOutPage], guide: Guide, style: StyleDefinition) -> [LaidOutPage] {
        guard guide.steps.contains(where: { !$0.marks.isEmpty }) else { return pages }
        return pages.map { page in
            var out = page
            out.elements = []
            for e in page.elements {
                out.elements.append(e)
                if case .image(let box) = e, guide.steps.indices.contains(box.stepIndex) {
                    out.elements += markElements(guide.steps[box.stepIndex].marks, in: box.frame, color: style.mark, font: style.headingFont)
                }
            }
            return out
        }
    }

    /// Markup as page elements over a screenshot drawn at `frame`. Sizes scale with the screenshot,
    /// within limits, so a mark reads the same on a small cheat-sheet cell and a full slide.
    public static func markElements(_ marks: [Mark], in frame: CGRect, color base: RGBA, font: FontFamily) -> [LayoutElement] {
        guard frame.width > 4, frame.height > 4 else { return [] }
        let w = min(4, max(1.5, frame.width * 0.0065))
        func p(_ u: CGPoint) -> CGPoint { CGPoint(x: frame.minX + u.x * frame.width, y: frame.minY + u.y * frame.height) }
        var out: [LayoutElement] = []
        // Spotlights and highlights go underneath the other marks.
        let ordered = marks.filter { $0.kind == .spotlight } + marks.filter { $0.kind == .highlight }
            + marks.filter { $0.kind != .spotlight && $0.kind != .highlight }
        for raw in ordered {
            let m = raw.clamped
            let color = m.color.map { RGBA(hex: $0) } ?? base
            let a = p(m.start), b = p(m.end)
            let box = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
            switch m.kind {
            case .circle:
                guard box.width >= 4, box.height >= 4 else { continue }
                out.append(.ellipse(box, fill: nil, stroke: color, lineWidth: w))
            case .highlight:
                guard box.width >= 2, box.height >= 2 else { continue }
                // Highlighter yellow unless the mark has a colour of its own.
                let ink = m.color == nil ? RGBA(r: 1, g: 0.86, b: 0.1, a: 0.38) : RGBA(r: color.r, g: color.g, b: color.b, a: 0.38)
                out.append(.rect(box, fill: ink, stroke: nil, lineWidth: 0, cornerRadius: 2))
            case .spotlight:
                guard box.width >= 4, box.height >= 4 else { continue }
                let dim = RGBA(r: 0, g: 0, b: 0, a: 0.5)
                for r in [CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: box.minY - frame.minY),
                          CGRect(x: frame.minX, y: box.maxY, width: frame.width, height: frame.maxY - box.maxY),
                          CGRect(x: frame.minX, y: box.minY, width: box.minX - frame.minX, height: box.height),
                          CGRect(x: box.maxX, y: box.minY, width: frame.maxX - box.maxX, height: box.height)] where r.width > 0.5 && r.height > 0.5 {
                    out.append(.rect(r, fill: dim, stroke: nil, lineWidth: 0, cornerRadius: 0))
                }
            case .text:
                let words = (m.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !words.isEmpty else { continue }
                let size = min(16, max(8, frame.width * 0.028))
                let padX = size * 0.5, padY = size * 0.25
                let maxW = frame.width - padX * 2
                guard maxW >= size * 2 else { continue }
                // At most two lines (one on a short screenshot), cut with an ellipsis if longer.
                let lines = frame.height >= size * 4 ? 2 : 1
                let label = truncate(words, family: font, weight: .semibold, size: size, width: maxW, maxLines: lines)
                let t = Typography.measure(label, family: font, weight: .semibold, size: size, width: maxW)
                guard t.height + padY * 2 <= frame.height else { continue }
                let r = CGRect(x: min(max(a.x, frame.minX), frame.maxX - t.width - padX * 2),
                               y: min(max(a.y - (t.height + padY * 2) / 2, frame.minY), frame.maxY - t.height - padY * 2),
                               width: t.width + padX * 2, height: t.height + padY * 2)
                out.append(.rect(r, fill: color, stroke: nil, lineWidth: 0, cornerRadius: min(6, r.height / 2)))
                out.append(.text(TextBox(frame: r.insetBy(dx: padX, dy: padY), string: label, family: font, weight: .semibold, size: size,
                                         color: color.contrastingTextColor, alignment: .left, role: .markLabel, centeredVertically: true)))
            case .arrow:
                guard hypot(b.x - a.x, b.y - a.y) >= w * 4 else { continue }
                out.append(.arrow(a, b, color: color, width: w))
            case .box:
                let r = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
                guard r.width >= 2, r.height >= 2 else { continue }
                out.append(.rect(r, fill: nil, stroke: color, lineWidth: w, cornerRadius: min(4, r.height / 4)))
            case .click:
                let r = min(18, max(7, frame.width * 0.022))
                let c = CGPoint(x: min(max(a.x, frame.minX + r), frame.maxX - r), y: min(max(a.y, frame.minY + r), frame.maxY - r))
                var halo = color; halo.a = 0.22
                out.append(.ellipse(CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2), fill: halo, stroke: color, lineWidth: w))
                let d = r * 0.42
                out.append(.ellipse(CGRect(x: c.x - d, y: c.y - d, width: d * 2, height: d * 2), fill: color, stroke: nil, lineWidth: 0))
            case .number:
                let d = min(30, max(14, frame.width * 0.05))
                let c = CGPoint(x: min(max(a.x, frame.minX + d / 2), frame.maxX - d / 2), y: min(max(a.y, frame.minY + d / 2), frame.maxY - d / 2))
                let r = CGRect(x: c.x - d / 2, y: c.y - d / 2, width: d, height: d)
                out.append(.ellipse(r, fill: color, stroke: RGBA(hex: "FFFFFF"), lineWidth: max(1, w * 0.6)))
                out.append(.text(TextBox(frame: r, string: "\(m.number ?? 1)", family: font, weight: .bold, size: d * 0.55,
                                         color: color.contrastingTextColor, alignment: .center, role: .markNumber, centeredVertically: true)))
            }
        }
        return out
    }

    /// Shrinks a slide caption from 24 pt to 18 pt before truncating it with an ellipsis.
    public static func fitCaption(_ text: String, family: FontFamily, weight: FontWeight, width: CGFloat, maxLines: Int) -> (text: String, size: CGFloat) {
        var size = slideCaptionSize
        while size > slideCaptionMinSize {
            if Typography.lineCount(text, family: family, weight: weight, size: size, width: width) <= maxLines { return (text, size) }
            size -= 1
        }
        size = slideCaptionMinSize
        return (truncate(text, family: family, weight: weight, size: size, width: width, maxLines: maxLines), size)
    }

    /// Cuts text to `maxLines` at `width`, by words and then by characters, ending with an ellipsis.
    public static func truncate(_ text: String, family: FontFamily, weight: FontWeight, size: CGFloat, width: CGFloat, maxLines: Int) -> String {
        if Typography.lineCount(text, family: family, weight: weight, size: size, width: width) <= maxLines { return text }
        var words = text.split(separator: " ").map(String.init)
        while words.count > 1 {
            words.removeLast()
            let candidate = words.joined(separator: " ") + "…"
            if Typography.lineCount(candidate, family: family, weight: weight, size: size, width: width) <= maxLines {
                return candidate
            }
        }
        // One word too long for the box: cut it by characters.
        var chars = Array(text)
        while chars.count > 1 {
            chars.removeLast(max(1, chars.count / 20))
            let candidate = String(chars) + "…"
            if Typography.lineCount(candidate, family: family, weight: weight, size: size, width: width) <= maxLines {
                return candidate
            }
        }
        return text
    }
}
