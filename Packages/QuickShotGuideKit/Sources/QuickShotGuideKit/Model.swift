import Foundation
import CoreGraphics

/// How captions are written in the guide.
public enum CaptionMode: String, Codable, Sendable, CaseIterable {
    case short
    case full
}

/// One how-to guide. Stored as `Guides/<id>/guide.json` with one PNG per step beside it.
public struct Guide: Codable, Identifiable, Sendable, Equatable {
    public var id: UUID
    public var title: String
    public var createdAt: Date
    public var updatedAt: Date
    public var steps: [Step]
    public var styleID: String          // "clean", "midnight", "blueprint", "brand"
    public var captionMode: CaptionMode
    /// The app that was in front when the guide was started ("Mail"); the library files guides by it.
    /// Guides saved before this existed have none.
    public var appName: String?
    /// How the steps are arranged, as a `GuideLayout` raw value ("auto", "checklist", ...), chosen
    /// separately from the look. Nil in guides saved before the two were split: the style decides both.
    public var layout: String?
    /// A font family chosen for this guide ("Avenir Next", or a bundled family's name); nil means the look's own.
    public var font: String? = nil
    /// A colour chosen for this guide's step numbers and accents, as six hex digits; nil means the look's own.
    public var accent: String? = nil
    /// Whether the line under the title shows how many steps there are, and the date. Nil means shown
    /// (guides saved before these existed); the app turns both off for new guides.
    public var showsStepCount: Bool? = nil
    public var showsDate: Bool? = nil
    /// Tags, lower case ("finance", "onboarding"). Nil in guides saved before tags existed.
    public var tags: [String]? = nil
    /// Guides this one points to on purpose (besides "[[Title]]" links in its steps). Nil in older guides.
    public var links: [UUID]? = nil
    /// Clicks Record left out (a silent click before a spoken step, a burst): kept, pictures and all, so
    /// "Show Skipped Clicks" can put them back.
    public var skipped: [SkippedStep]? = nil

    public init(id: UUID = UUID(), title: String = "", createdAt: Date = .now, updatedAt: Date = .now,
                steps: [Step] = [], styleID: String = StyleID.clean, captionMode: CaptionMode = .short,
                appName: String? = nil, layout: String? = nil) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.steps = steps
        self.styleID = styleID
        self.captionMode = captionMode
        self.appName = appName
        self.layout = layout
    }

    /// Steps a check or an agent flagged as out of date.
    public var stepsNeedingReview: [Int] { steps.indices.filter { steps[$0].review != nil } }

    /// The title to show: the guide's own, or "Untitled Guide".
    public var displayTitle: String {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? CaptionRules.untitled : t
    }
}

/// A step Record left out, and the step it was folded into (it goes back in front of it).
public struct SkippedStep: Codable, Sendable, Equatable {
    public var step: Step
    public var before: UUID?
    public init(step: Step, before: UUID?) { self.step = step; self.before = before }
}

/// The kinds of markup a step's screenshot can carry.
/// Declared in toolbar order; stored by name, so the order can change freely.
public enum MarkKind: String, Codable, Sendable, CaseIterable {
    case arrow      // from start to end, head at end
    case box        // rectangle with start and end as opposite corners
    case circle     // ellipse inside the box from start to end
    case highlight  // see-through yellow over the box, like a highlighter
    case click      // ring and dot at start: "click here"
    case number     // numbered circle at start
    case text       // a short label at start
    case spotlight  // dims everything outside the box
}

/// How a blurred area is hidden.
public enum BlurStyle: String, Codable, Sendable, CaseIterable {
    case soft      // frosted
    case pixels    // large squares
    case bar       // solid black
}

/// One piece of markup, in unit coordinates of the screenshot (0...1, top-left origin),
/// so it stays put whatever size the screenshot is drawn at.
public struct Mark: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var kind: MarkKind
    public var start: CGPoint
    public var end: CGPoint
    public var number: Int?
    /// The words of a text label.
    public var text: String?
    /// The mark's own colour as six hex digits; nil means the look's mark colour.
    public var color: String?

    public init(id: UUID = UUID(), kind: MarkKind, start: CGPoint, end: CGPoint? = nil, number: Int? = nil, text: String? = nil,
                color: String? = nil) {
        self.id = id
        self.kind = kind
        self.start = start
        self.end = end ?? start
        self.number = number
        self.text = text
        self.color = color
    }

    /// Kinds drawn by dragging a box or line; the others are placed with a click.
    public var isDragged: Bool {
        switch kind {
        case .arrow, .box, .circle, .highlight, .spotlight: true
        case .click, .number, .text: false
        }
    }

    /// Start and end kept inside the screenshot.
    public var clamped: Mark {
        func c(_ p: CGPoint) -> CGPoint { CGPoint(x: min(max(p.x, 0), 1), y: min(max(p.y, 0), 1)) }
        var m = self
        m.start = c(start); m.end = c(end)
        return m
    }
}

/// Why a step needs looking at again.
public struct StepReview: Codable, Sendable, Equatable {
    public enum Status: String, Codable, Sendable { case moved, renamed, missing, reported }
    public var status: Status
    /// What was found ("Now called “Export…”"), or the agent's words.
    public var note: String
    /// "check" (Check This Guide) or "agent" (an agent's report).
    public var source: String
    public var date: Date

    public init(status: Status, note: String, source: String, date: Date = .now) {
        self.status = status; self.note = note; self.source = source; self.date = date
    }
}

/// One step: a screenshot and its caption.
public struct Step: Codable, Identifiable, Sendable, Equatable {
    public var id: UUID
    public var imageFile: String        // PNG beside guide.json
    public var pixelSize: CGSize
    public var scale: CGFloat           // display scale at capture
    public var spoken: String           // what was said or typed; never changed by the app
    public var short: String?           // cleaned, one instruction
    public var full: String?            // cleaned, one or two sentences
    public var edited: String?          // the user's own wording; wins over both
    public var blurs: [CGRect]          // unit rectangles, 0...1, top-left origin
    public var marks: [Mark]            // arrows, boxes, click markers, numbers; drawn as vectors on export
    public var blurStyle: BlurStyle?    // how this step's blurs are hidden; nil means soft
    /// The app the shot was taken in ("Harbor Mail"). A guide that moves between apps says so at each change.
    public var app: String? = nil
    /// Set when a check found the step out of date (its button moved, renamed or gone) or an agent reported it.
    public var review: StepReview? = nil
    /// The part of the capture the step shows (unit space, top-left origin); nil for the whole capture. The full
    /// capture is always kept. See `Framing`.
    public var framing: CGRect? = nil
    /// "Show More": the whole capture for this step, though it has a framing.
    public var framingOff: Bool? = nil
    /// The click circle isn't drawn (the framing already shows what was clicked). Show/Hide Click Circle.
    public var clickHidden: Bool? = nil

    public init(id: UUID = UUID(), imageFile: String, pixelSize: CGSize, scale: CGFloat,
                spoken: String = "", short: String? = nil, full: String? = nil,
                edited: String? = nil, blurs: [CGRect] = [], marks: [Mark] = [], blurStyle: BlurStyle? = nil) {
        self.id = id
        self.imageFile = imageFile
        self.pixelSize = pixelSize
        self.scale = scale
        self.spoken = spoken
        self.short = short
        self.full = full
        self.edited = edited
        self.blurs = blurs
        self.marks = marks
        self.blurStyle = blurStyle
    }

    enum CodingKeys: String, CodingKey {
        case id, imageFile, pixelSize, scale, spoken, short, full, edited, blurs, marks, blurStyle, review, app, framing, framingOff, clickHidden
    }

    /// Guides saved before markup existed have no `marks` key; they load with none.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        imageFile = try c.decode(String.self, forKey: .imageFile)
        pixelSize = try c.decode(CGSize.self, forKey: .pixelSize)
        scale = try c.decode(CGFloat.self, forKey: .scale)
        spoken = try c.decode(String.self, forKey: .spoken)
        short = try c.decodeIfPresent(String.self, forKey: .short)
        full = try c.decodeIfPresent(String.self, forKey: .full)
        edited = try c.decodeIfPresent(String.self, forKey: .edited)
        blurs = try c.decodeIfPresent([CGRect].self, forKey: .blurs) ?? []
        marks = try c.decodeIfPresent([Mark].self, forKey: .marks) ?? []
        blurStyle = try c.decodeIfPresent(BlurStyle.self, forKey: .blurStyle)
        review = try c.decodeIfPresent(StepReview.self, forKey: .review)
        app = try c.decodeIfPresent(String.self, forKey: .app)
        framing = try c.decodeIfPresent(CGRect.self, forKey: .framing)
        framingOff = try c.decodeIfPresent(Bool.self, forKey: .framingOff)
        clickHidden = try c.decodeIfPresent(Bool.self, forKey: .clickHidden)
    }

    /// The next number for a number callout on this step.
    public var nextMarkNumber: Int {
        (marks.compactMap(\.number).max() ?? 0) + 1
    }

    /// Caption shown = edited, else short or full by mode, else spoken.
    public func caption(_ mode: CaptionMode) -> String {
        if let e = edited, !e.isEmpty { return e }
        switch mode {
        case .short: if let s = short, !s.isEmpty { return s }
        case .full: if let f = full, !f.isEmpty { return f }
        }
        return spoken
    }

    /// The screenshot's real size in points.
    public var pointSize: CGSize {
        let s = scale > 0 ? scale : 1
        return CGSize(width: pixelSize.width / s, height: pixelSize.height / s)
    }
}

public enum StyleID {
    public static let clean = "clean"
    public static let midnight = "midnight"
    public static let blueprint = "blueprint"
    public static let paper = "paper"
    public static let slate = "slate"
    public static let terminal = "terminal"
    public static let pop = "pop"
    public static let checklist = "checklist"
    public static let cheatSheet = "cheatSheet"
    public static let handbook = "handbook"
    public static let bigType = "bigType"
    public static let brand = "brand"
    /// The looks: colour and type only. Layout is chosen separately (`GuideLayout`).
    public static let looks = [clean, slate, midnight, paper, pop, blueprint, brand]
    /// Menu and picker order: colour styles, then layout styles, then Your Brand.
    public static let all = [clean, midnight, blueprint, paper, slate, terminal, pop,
                             checklist, cheatSheet, handbook, bigType, brand]
}

public enum PaperSize: String, Codable, Sendable, CaseIterable {
    case usLetter
    case a4

    public var size: CGSize {
        switch self {
        case .usLetter: CGSize(width: 612, height: 792)
        case .a4: CGSize(width: 595, height: 842)
        }
    }

    /// The page size, turned sideways for landscape.
    public func size(landscape: Bool) -> CGSize {
        landscape ? CGSize(width: size.height, height: size.width) : size
    }

    public var displayName: String {
        switch self {
        case .usLetter: "US Letter"
        case .a4: "A4"
        }
    }
}

public enum ExportFormat: String, Codable, Sendable, CaseIterable {
    case pdf
    case powerPoint

    public var fileExtension: String { self == .pdf ? "pdf" : "pptx" }
    public var displayName: String { self == .pdf ? "PDF" : "PowerPoint" }
}
