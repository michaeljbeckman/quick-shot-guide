import Foundation
import CoreGraphics

/// An sRGB colour stored as hex. Used only in exported guides, never in the app's interface.
public struct RGBA: Codable, Sendable, Hashable {
    public var r: Double, g: Double, b: Double, a: Double

    public init(r: Double, g: Double, b: Double, a: Double = 1) {
        self.r = r; self.g = g; self.b = b; self.a = a
    }

    public init(hex: String) {
        let h = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        let v = UInt32(h, radix: 16) ?? 0
        self.init(r: Double((v >> 16) & 0xFF) / 255, g: Double((v >> 8) & 0xFF) / 255, b: Double(v & 0xFF) / 255)
    }

    /// Six hex digits, upper case, no "#" (the form OOXML wants).
    public var hex: String {
        func c(_ x: Double) -> Int { Int((min(max(x, 0), 1) * 255).rounded()) }
        return String(format: "%02X%02X%02X", c(r), c(g), c(b))
    }

    public var cgColor: CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: a) }

    /// WCAG relative luminance.
    public var luminance: Double {
        func lin(_ c: Double) -> Double { c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
    }

    /// This colour moved `t` of the way toward `other`.
    public func mixed(with other: RGBA, _ t: Double) -> RGBA {
        RGBA(r: r + (other.r - r) * t, g: g + (other.g - g) * t, b: b + (other.b - b) * t)
    }

    /// Black or white, whichever reads better on this colour.
    public var contrastingTextColor: RGBA {
        let white = (1.05) / (luminance + 0.05)
        let black = (luminance + 0.05) / 0.05
        return black >= white ? RGBA(hex: "000000") : RGBA(hex: "FFFFFF")
    }
}

public enum FontWeight: String, Codable, Sendable {
    case regular, semibold, bold
}

/// A font family for exported guides: one of the three bundled open-licence families, or any family
/// installed on this Mac, named by its family name ("Avenir Next").
public struct FontFamily: RawRepresentable, Codable, Sendable, Hashable, Identifiable {
    public var rawValue: String

    public init(rawValue: String) { self.rawValue = rawValue }

    public init(from decoder: Decoder) throws {
        rawValue = try decoder.singleValueContainer().decode(String.self)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    public static let inter = FontFamily(rawValue: "inter")
    public static let sourceSerif4 = FontFamily(rawValue: "sourceSerif4")
    public static let ibmPlexMono = FontFamily(rawValue: "ibmPlexMono")

    /// The bundled families.
    public static let allCases: [FontFamily] = [.inter, .sourceSerif4, .ibmPlexMono]

    /// Families that ship with every Mac and read well in a guide; the font menu offers these first.
    public static let curated: [FontFamily] = [
        "Avenir Next", "Helvetica Neue", "Gill Sans", "Futura", "Optima",
        "Georgia", "Palatino", "Baskerville", "Charter", "American Typewriter", "Menlo",
    ].map { FontFamily(rawValue: $0) }

    public var id: String { rawValue }

    public var isBundled: Bool { Self.allCases.contains(self) }

    public var displayName: String {
        switch rawValue {
        case "inter": "Inter"
        case "sourceSerif4": "Source Serif 4"
        case "ibmPlexMono": "IBM Plex Mono"
        default: rawValue
        }
    }

    /// The PostScript name of a bundled face; nil for a family installed on the Mac.
    public func postScriptName(_ weight: FontWeight) -> String? {
        switch (rawValue, weight) {
        case ("inter", .regular): "Inter-Regular"
        case ("inter", .semibold): "Inter-SemiBold"
        case ("inter", .bold): "Inter-Bold"
        case ("sourceSerif4", .regular): "SourceSerif4-Regular"
        case ("sourceSerif4", .semibold): "SourceSerif4-Semibold"
        case ("sourceSerif4", .bold): "SourceSerif4-Bold"
        case ("ibmPlexMono", .regular): "IBMPlexMono"
        case ("ibmPlexMono", .semibold): "IBMPlexMono-SmBld"
        case ("ibmPlexMono", .bold): "IBMPlexMono-Bold"
        default: nil
        }
    }

    /// The font PowerPoint files name. Bundled families map to one that exists on every Mac and
    /// Windows PC; a family from this Mac is named as it is, and PowerPoint substitutes if it is missing.
    public var pptxFace: String {
        switch rawValue {
        case "inter": "Arial"
        case "sourceSerif4": "Georgia"
        case "ibmPlexMono": "Courier New"
        default: rawValue
        }
    }
}

public enum BadgeKind: String, Codable, Sendable {
    case filled
    case outline
}

/// How steps are arranged on a PDF page (and, where it differs, on a slide).
public enum PageLayout: String, Sendable, Equatable {
    case stack          // badge, caption, screenshot, top to bottom
    case checklist      // tick boxes instead of numbers, sign-off lines at the end
    case cheatSheet     // two columns of small steps
    case handbook       // words left, picture right
    case bigType        // one step per page, large text
    case auto           // fitted per step: a tall shot sits beside its words, a wide one runs full width
}

/// The arrangement a guide asks for, chosen separately from its look.
public enum GuideLayout: String, Codable, Sendable, CaseIterable {
    case auto, stack, checklist, cheatSheet, handbook, bigType

    public var displayName: String {
        switch self {
        case .auto: "Auto"
        case .stack: "Standard"
        case .checklist: "Checklist"
        case .cheatSheet: "Compact"
        case .handbook: "Side by Side"
        case .bigType: "One a Page"
        }
    }

    /// The layout an old "layout style" stood for, or nil for a look.
    public static func legacy(styleID: String) -> GuideLayout? {
        switch styleID {
        case StyleID.checklist: .checklist
        case StyleID.cheatSheet: .cheatSheet
        case StyleID.handbook: .handbook
        case StyleID.bigType: .bigType
        default: nil
        }
    }

    /// The page layout for a guide. Auto reads the shots: a guide made mostly of small crops goes two up;
    /// otherwise each step is fitted by its own shape.
    public func pageLayout(for guide: Guide) -> PageLayout {
        switch self {
        case .stack: return .stack
        case .checklist: return .checklist
        case .cheatSheet: return .cheatSheet
        case .handbook: return .handbook
        case .bigType: return .bigType
        case .auto:
            let sizes = guide.steps.map(\.pointSize).filter { $0.width > 0 && $0.height > 0 }
            let small = sizes.filter { $0.width <= 420 && $0.height <= 260 }.count
            return sizes.count >= 4 && small * 3 >= sizes.count * 2 ? .cheatSheet : .auto
        }
    }
}

/// What sets one look apart from another beyond colour and type: how a step is numbered, how the title
/// is set, and how a screenshot is framed.
public enum LookCharacter: String, Sendable {
    /// Number discs, a hairline round each screenshot.
    case plain
    /// A written procedure: large two-digit numerals, a header strip, figures in a ruled frame with "FIG. 1" under them.
    case manual
    /// Black page, ringed numbers, a large title.
    case midnight
    /// Warm paper and serif type: numbers written as "1.", screenshots like prints on a white border.
    case notebook
    /// Loud: a black title band, a coloured block for each number, hard offset shadows.
    case poster
    /// A drawing sheet: blue grid, lettered steps, the title in a box, framed figures.
    case blueprint

    /// How wide the step marker is, which is also how far the words are indented.
    public var badgeWidth: CGFloat {
        switch self {
        case .plain: 22
        case .manual, .poster: 40
        case .midnight: 26
        case .notebook: 20
        case .blueprint: 24
        }
    }

    /// Space kept round a screenshot for its frame.
    public var frameInset: CGFloat {
        switch self {
        case .manual: 5
        case .notebook: 7
        case .blueprint: 6
        case .plain, .midnight, .poster: 0
        }
    }

    /// Space kept under a screenshot: the figure label, or the offset shadow.
    public var frameExtra: CGFloat {
        switch self {
        case .manual: 15
        case .poster: 7
        case .notebook: 2
        default: 0
        }
    }
}

/// One export style. Styles are data: a new style is a new definition, not new code.
public struct StyleDefinition: Sendable, Identifiable, Equatable {
    public var id: String
    public var name: String
    public var page: RGBA
    public var text: RGBA
    public var secondary: RGBA
    public var badgeKind: BadgeKind
    public var badgeFill: RGBA          // fill for .filled, outline colour for .outline
    public var badgeNumber: RGBA
    public var badgeLineWidth: CGFloat
    public var rule: RGBA
    public var border: RGBA
    public var borderWidth: CGFloat
    public var card: RGBA?              // panel behind each screenshot
    public var grid: RGBA?              // background grid lines
    public var gridSpacing: CGFloat
    public var headingFont: FontFamily
    public var bodyFont: FontFamily
    public var showsLogo: Bool
    public var layout: PageLayout = .stack
    public var character: LookCharacter = .plain
    /// Colour of arrows, boxes, click markers and number callouts: bright, so markup stands out on any screenshot.
    public var mark: RGBA = RGBA(hex: "FF3B30")

    public var pptxHeadingFace: String { headingFont.pptxFace }
    public var pptxBodyFace: String { bodyFont.pptxFace }
}

/// The user's own branding (Pro).
public struct Brand: Codable, Sendable, Equatable {
    public var accent: RGBA
    public var font: FontFamily
    public var footerText: String
    /// Logo PNG data, already copied into the app's container.
    public var logoPNG: Data?

    public init(accent: RGBA = RGBA(hex: "2F6FEB"), font: FontFamily = .inter, footerText: String = "", logoPNG: Data? = nil) {
        self.accent = accent
        self.font = font
        self.footerText = footerText
        self.logoPNG = logoPNG
    }
}

public enum Styles {
    public static let clean = StyleDefinition(
        id: StyleID.clean, name: "Clean",
        page: RGBA(hex: "FFFFFF"), text: RGBA(hex: "111114"), secondary: RGBA(hex: "5C5C62"),
        badgeKind: .filled, badgeFill: RGBA(hex: "111114"), badgeNumber: RGBA(hex: "FFFFFF"), badgeLineWidth: 0,
        rule: RGBA(hex: "D9D9DE"), border: RGBA(hex: "D9D9DE"), borderWidth: 0.75,
        card: nil, grid: nil, gridSpacing: 0,
        headingFont: .inter, bodyFont: .inter, showsLogo: false)

    /// Black page, ringed numbers, a large title.
    public static let midnight = StyleDefinition(
        id: StyleID.midnight, name: "Midnight",
        page: RGBA(hex: "0B0B0D"), text: RGBA(hex: "F2F2F4"), secondary: RGBA(hex: "A9A9B2"),
        badgeKind: .outline, badgeFill: RGBA(hex: "FFFFFF"), badgeNumber: RGBA(hex: "FFFFFF"), badgeLineWidth: 1.5,
        rule: RGBA(hex: "2C2C33"), border: RGBA(hex: "3A3A42"), borderWidth: 0.75,
        card: nil, grid: nil, gridSpacing: 0,
        headingFont: .inter, bodyFont: .inter, showsLogo: false, character: .midnight)

    /// A drawing sheet: blue grid, lettered steps, the title in a box.
    public static let blueprint = StyleDefinition(
        id: StyleID.blueprint, name: "Blueprint",
        page: RGBA(hex: "1D4ED8"), text: RGBA(hex: "FFFFFF"), secondary: RGBA(hex: "DBE6FF"),
        badgeKind: .outline, badgeFill: RGBA(hex: "FFFFFF"), badgeNumber: RGBA(hex: "FFFFFF"), badgeLineWidth: 1.25,
        rule: RGBA(hex: "FFFFFF"), border: RGBA(hex: "FFFFFF"), borderWidth: 1,
        card: nil, grid: RGBA(hex: "1D4ED8").mixed(with: RGBA(hex: "FFFFFF"), 0.16), gridSpacing: 18,
        headingFont: .ibmPlexMono, bodyFont: .ibmPlexMono, showsLogo: false, character: .blueprint, mark: RGBA(hex: "FFD60A"))

    /// Warm paper and serif type, screenshots like prints. (Kept under the id "paper", which older guides use.)
    public static let paper = StyleDefinition(
        id: StyleID.paper, name: "Notebook",
        page: RGBA(hex: "FBF6EA"), text: RGBA(hex: "33261A"), secondary: RGBA(hex: "6D5A48"),
        badgeKind: .filled, badgeFill: RGBA(hex: "8A3B12"), badgeNumber: RGBA(hex: "FFFFFF"), badgeLineWidth: 0,
        rule: RGBA(hex: "DCCDB4"), border: RGBA(hex: "DCCDB4"), borderWidth: 0.5,
        card: nil, grid: nil, gridSpacing: 0,
        headingFont: .sourceSerif4, bodyFont: .sourceSerif4, showsLogo: false, character: .notebook)

    /// A written procedure: big numerals, ruled figures. (Kept under the id "slate".)
    public static let slate = StyleDefinition(
        id: StyleID.slate, name: "Manual",
        page: RGBA(hex: "F4F2EC"), text: RGBA(hex: "1B1B1F"), secondary: RGBA(hex: "5C5A55"),
        badgeKind: .filled, badgeFill: RGBA(hex: "B5440F"), badgeNumber: RGBA(hex: "FFFFFF"), badgeLineWidth: 0,
        rule: RGBA(hex: "1B1B1F"), border: RGBA(hex: "1B1B1F"), borderWidth: 0.75,
        card: nil, grid: nil, gridSpacing: 0,
        headingFont: .ibmPlexMono, bodyFont: .inter, showsLogo: false, character: .manual)

    /// Dark and monospaced. No longer offered; guides that use it are still drawn.
    public static let terminal = StyleDefinition(
        id: StyleID.terminal, name: "Terminal",
        page: RGBA(hex: "0B0F0C"), text: RGBA(hex: "D5F5DC"), secondary: RGBA(hex: "7DB98B"),
        badgeKind: .outline, badgeFill: RGBA(hex: "39D353"), badgeNumber: RGBA(hex: "39D353"), badgeLineWidth: 1.25,
        rule: RGBA(hex: "1F3A27"), border: RGBA(hex: "2A4A33"), borderWidth: 0.75,
        card: nil, grid: nil, gridSpacing: 0,
        headingFont: .ibmPlexMono, bodyFont: .ibmPlexMono, showsLogo: false, mark: RGBA(hex: "FFB000"))

    /// Loud: a black title band, a coloured block per step, hard shadows. (Kept under the id "pop".)
    public static let pop = StyleDefinition(
        id: StyleID.pop, name: "Poster",
        page: RGBA(hex: "FFFFFF"), text: RGBA(hex: "101010"), secondary: RGBA(hex: "55555C"),
        badgeKind: .filled, badgeFill: RGBA(hex: "FFD43B"), badgeNumber: RGBA(hex: "101010"), badgeLineWidth: 0,
        rule: RGBA(hex: "101010"), border: RGBA(hex: "101010"), borderWidth: 2.25,
        card: nil, grid: nil, gridSpacing: 0,
        headingFont: FontFamily(rawValue: "Avenir Next"), bodyFont: FontFamily(rawValue: "Avenir Next"), showsLogo: false, character: .poster)

    // Layout themes: same clean palette family, different arrangement.

    /// Tick boxes and sign-off lines, for procedures someone works through.
    public static let checklist = StyleDefinition(
        id: StyleID.checklist, name: "Checklist",
        page: RGBA(hex: "FFFFFF"), text: RGBA(hex: "111114"), secondary: RGBA(hex: "5C5C62"),
        badgeKind: .outline, badgeFill: RGBA(hex: "111114"), badgeNumber: RGBA(hex: "111114"), badgeLineWidth: 1.25,
        rule: RGBA(hex: "D9D9DE"), border: RGBA(hex: "D9D9DE"), borderWidth: 0.75,
        card: nil, grid: nil, gridSpacing: 0,
        headingFont: .inter, bodyFont: .inter, showsLogo: false, layout: .checklist)

    /// Two columns of small steps: a whole task on a page or two, for printing.
    public static let cheatSheet = StyleDefinition(
        id: StyleID.cheatSheet, name: "Cheat Sheet",
        page: RGBA(hex: "FFFFFF"), text: RGBA(hex: "111114"), secondary: RGBA(hex: "5C5C62"),
        badgeKind: .filled, badgeFill: RGBA(hex: "2F6FEB"), badgeNumber: RGBA(hex: "FFFFFF"), badgeLineWidth: 0,
        rule: RGBA(hex: "D9D9DE"), border: RGBA(hex: "D9D9DE"), borderWidth: 0.75,
        card: nil, grid: nil, gridSpacing: 0,
        headingFont: .inter, bodyFont: .inter, showsLogo: false, layout: .cheatSheet)

    /// Words on the left, picture on the right, like a printed manual.
    public static let handbook = StyleDefinition(
        id: StyleID.handbook, name: "Handbook",
        page: RGBA(hex: "FFFFFF"), text: RGBA(hex: "1C1C1E"), secondary: RGBA(hex: "636366"),
        badgeKind: .filled, badgeFill: RGBA(hex: "1C1C1E"), badgeNumber: RGBA(hex: "FFFFFF"), badgeLineWidth: 0,
        rule: RGBA(hex: "D9D9DE"), border: RGBA(hex: "D9D9DE"), borderWidth: 0.75,
        card: RGBA(hex: "F2F2F5"), grid: nil, gridSpacing: 0,
        headingFont: .sourceSerif4, bodyFont: .inter, showsLogo: false, layout: .handbook)

    /// One step per page in large type, for screens, kiosks and people who don't want to squint.
    public static let bigType = StyleDefinition(
        id: StyleID.bigType, name: "Big Type",
        page: RGBA(hex: "FFFFFF"), text: RGBA(hex: "111114"), secondary: RGBA(hex: "5C5C62"),
        badgeKind: .filled, badgeFill: RGBA(hex: "111114"), badgeNumber: RGBA(hex: "FFFFFF"), badgeLineWidth: 0,
        rule: RGBA(hex: "D9D9DE"), border: RGBA(hex: "D9D9DE"), borderWidth: 1,
        card: nil, grid: nil, gridSpacing: 0,
        headingFont: .inter, bodyFont: .inter, showsLogo: false, layout: .bigType)

    public static func brand(_ brand: Brand) -> StyleDefinition {
        StyleDefinition(
            id: StyleID.brand, name: "Your Brand",
            page: RGBA(hex: "FFFFFF"), text: RGBA(hex: "111114"), secondary: RGBA(hex: "5C5C62"),
            badgeKind: .filled, badgeFill: brand.accent, badgeNumber: brand.accent.contrastingTextColor, badgeLineWidth: 0,
            rule: RGBA(hex: "D9D9DE"), border: RGBA(hex: "D9D9DE"), borderWidth: 0.75,
            card: nil, grid: nil, gridSpacing: 0,
            headingFont: brand.font, bodyFont: brand.font, showsLogo: true)
    }

    public static func definition(_ id: String, brand: Brand = Brand()) -> StyleDefinition {
        switch id {
        case StyleID.midnight: midnight
        case StyleID.blueprint: blueprint
        case StyleID.paper: paper
        case StyleID.slate: slate
        case StyleID.terminal: terminal
        case StyleID.pop: pop
        case StyleID.checklist: checklist
        case StyleID.cheatSheet: cheatSheet
        case StyleID.handbook: handbook
        case StyleID.bigType: bigType
        case StyleID.brand: Styles.brand(brand)
        default: clean
        }
    }

    public static func name(_ id: String) -> String {
        definition(id).name
    }

    /// The style a guide is drawn in: its look, arranged by its layout. Guides saved before look and
    /// layout were split have no layout and are drawn exactly as before.
    public static func resolved(for guide: Guide, brand: Brand = Brand()) -> StyleDefinition {
        var def: StyleDefinition
        if let raw = guide.layout, let layout = GuideLayout(rawValue: raw) {
            def = definition(lookID(for: guide), brand: brand)
            def.layout = layout.pageLayout(for: guide)
        } else {
            def = definition(guide.styleID, brand: brand)
        }
        // A font chosen for the guide replaces the look's own, everywhere at once.
        if let name = guide.font, !name.isEmpty {
            let family = FontFamily(rawValue: name)
            def.headingFont = family
            def.bodyFont = family
        }
        // So does a colour: step numbers take it, and so do the rules and borders that shared the look's accent.
        if let hex = guide.accent, !hex.isEmpty {
            let colour = RGBA(hex: hex), was = def.badgeFill
            if def.rule == was { def.rule = colour }
            if def.border == was { def.border = colour }
            def.badgeFill = colour
            def.badgeNumber = def.badgeKind == .filled ? colour.contrastingTextColor : colour
        }
        return def
    }

    /// The guide's look. An old layout style ("checklist") is not a look; such a guide shows as Clean.
    public static func lookID(for guide: Guide) -> String {
        GuideLayout.legacy(styleID: guide.styleID) == nil ? guide.styleID : StyleID.clean
    }

    /// The guide's layout, whether it was chosen separately or came with an old layout style.
    public static func layout(for guide: Guide) -> GuideLayout {
        if let raw = guide.layout, let l = GuideLayout(rawValue: raw) { return l }
        return GuideLayout.legacy(styleID: guide.styleID) ?? .stack
    }
}
