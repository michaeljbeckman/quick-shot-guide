import AppKit
import SwiftUI
import QuickShotGuideKit

/// The capture workbench: right after a capture, the screenshot sits in the middle of the screen with a
/// slim tool strip, so you can circle, highlight, blur, point and label things while you say the caption.
/// Everything you draw is saved on the step as you go.
@Observable
final class WorkbenchModel {
    let doc: GuideDocument
    let stepID: UUID
    let original: CGImage
    /// The copy made for the screen the card is on (see `DisplayImage`); the original when there isn't one.
    let display: CGImage
    /// How large, in pixels, and in which colours a picture for this card should be made.
    let displayPixels: CGSize
    let displaySpace: CGColorSpace?
    var tool: MarkKind?
    var blurMode = false
    var autoBlurred = 0
    /// The private details Quick Shot Guide found and blurred by itself, and whether they are blurred now.
    /// One click on the strip takes them all off, another puts them back.
    var autoBlurs: [CGRect] = []
    var autoBlursOn = true

    func toggleAutoBlurs() {
        guard !autoBlurs.isEmpty else { return }
        if autoBlursOn {
            for r in autoBlurs {
                if let i = step?.blurs.firstIndex(of: r) { doc.removeBlur(at: i, from: stepID) }
            }
            added.removeAll { if case .blur(let r) = $0 { autoBlurs.contains(r) } else { false } }
            autoBlursOn = false
        } else {
            var kept: [CGRect] = []
            for r in autoBlurs {
                doc.addBlur(r, to: stepID)
                if let last = step?.blurs.last { kept.append(last) }
            }
            autoBlurs = kept
            autoBlursOn = true
        }
        returnFocus()
    }
    /// True while the screenshot is being read for email addresses, phone numbers and card numbers.
    var scanning = false
    var editingText: UUID?
    /// What was added here, newest last, for the Undo button.
    @ObservationIgnored var added: [Added] = []
    enum Added { case mark(UUID), blur(CGRect) }
    /// Buttons, fields and lines of text found in the shot (unit space), for Snap.
    var snapTargets: [CGRect] = []
    /// Gives the keyboard back to the caption bar after a click here.
    var returnFocus: () -> Void = {}

    init(doc: GuideDocument, stepID: UUID, original: CGImage, display: CGImage? = nil,
         displayPixels: CGSize? = nil, displaySpace: CGColorSpace? = nil) {
        self.doc = doc
        self.stepID = stepID
        self.original = original
        self.display = display ?? original
        self.displayPixels = displayPixels ?? CGSize(width: original.width, height: original.height)
        self.displaySpace = displaySpace
    }

    var step: Step? { doc.guide.steps.first { $0.id == stepID } }

    func undo() {
        guard let last = added.popLast() else { return }
        switch last {
        case .mark(let id): doc.removeMark(id, from: stepID)
        case .blur(let r):
            if let i = step?.blurs.lastIndex(of: r) { doc.removeBlur(at: i, from: stepID) }
        }
    }
}

/// The tool strip above the shot.
struct WorkbenchStrip: View {
    @Bindable var model: WorkbenchModel
    static let height: CGFloat = 40

    /// The tools always on the strip; the others sit under More.
    static let mainTools: [MarkKind] = [.arrow, .box, .highlight]
    static let moreTools: [MarkKind] = [.circle, .click, .number, .text, .spotlight]

    var body: some View {
        HStack(spacing: 2) {
            toolButton(String(localized: "Blur Area"), "eye.slash", on: model.blurMode) {
                model.blurMode.toggle(); if model.blurMode { model.tool = nil }
            }
            ForEach(Self.mainTools, id: \.self) { kind in
                toolButton(kind.title, kind.symbol, on: model.tool == kind) {
                    model.tool = model.tool == kind ? nil : kind
                    model.blurMode = false
                }
            }
            colorDot
            Menu {
                ForEach(Self.moreTools, id: \.self) { kind in
                    Button {
                        model.tool = kind
                        model.blurMode = false
                    } label: {
                        Label(kind.title, systemImage: kind.symbol)
                    }
                }
                Divider()
                Picker(String(localized: "Blur"), selection: Binding(get: { AppModel.shared.settings.blurStyle }, set: { style in
                    AppModel.shared.settings.blurStyle = style
                    if !(model.step?.blurs.isEmpty ?? true) { model.doc.setBlurStyle(style, for: model.stepID) }
                })) {
                    ForEach(BlurStyle.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.inline)
                Divider()
                Toggle(String(localized: "Blur Private Details Automatically"),
                       isOn: Binding(get: { AppModel.shared.settings.autoBlur }, set: { AppModel.shared.settings.autoBlur = $0 }))
            } label: {
                Image(systemName: model.tool.flatMap { Self.moreTools.contains($0) ? $0.symbol : nil } ?? "ellipsis")
                    .frame(width: 26, height: 24)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(String(localized: "More tools"))
            .accessibilityLabel(String(localized: "More tools"))
            Divider().frame(height: 18).padding(.horizontal, 4)
            Button { model.undo() } label: { Image(systemName: "arrow.uturn.backward") }
                .buttonStyle(.borderless)
                .help(String(localized: "Undo the last mark or blur"))
                .disabled(model.added.isEmpty)
            if model.scanning {
                ProgressView().controlSize(.mini)
                    .padding(.leading, 6)
                    .accessibilityLabel(String(localized: "Checking for private details"))
            } else if model.autoBlurred > 0 {
                // What Quick Shot Guide blurred by itself, as a switch: one click shows it all again, another hides it.
                Button { model.toggleAutoBlurs() } label: {
                    Label("\(model.autoBlurred)", systemImage: model.autoBlursOn ? "eye.slash.fill" : "eye")
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(model.autoBlursOn ? Color.accentColor : Color.secondary)
                        .padding(.horizontal, 6)
                        .frame(height: 24)
                        .background(model.autoBlursOn ? Color.accentColor.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 5))
                }
                .buttonStyle(.borderless)
                .padding(.leading, 4)
                .accessibilityLabel(model.autoBlursOn
                    ? (model.autoBlurred == 1 ? String(localized: "1 private detail blurred. Click to show it.") : String(localized: "\(model.autoBlurred) private details blurred. Click to show them."))
                    : String(localized: "Private details showing. Click to blur them."))
                .help(model.autoBlursOn
                    ? String(localized: "Quick Shot Guide blurred the email addresses, phone numbers and card numbers it found. Click to show them.")
                    : String(localized: "Click to blur the private details again."))
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .frame(height: Self.height)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.12)))
    }

    /// The colour of the next mark. Click to step through the colours.
    private var colorDot: some View {
        let hex = AppModel.shared.settings.markColorHex
        return Button {
            AppModel.shared.settings.markColorHex = MarkPalette.next(after: hex)
        } label: {
            Circle()
                .fill(MarkPalette.color(hex))
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.35), lineWidth: 1))
                .frame(width: 15, height: 15)
                .frame(width: 26, height: 24)
        }
        .buttonStyle(.borderless)
        .help(String(localized: "Mark colour: \(MarkPalette.name(hex))"))
        .accessibilityLabel(String(localized: "Mark colour: \(MarkPalette.name(hex))"))
    }

    private func toolButton(_ title: String, _ symbol: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .frame(width: 26, height: 24)
                .background(on ? Color.accentColor.opacity(0.25) : .clear, in: RoundedRectangle(cornerRadius: 5))
        }
        .buttonStyle(.borderless)
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// The shot itself: what you draw on. With `tools` off it only shows the picture.
struct WorkbenchCanvas: View {
    @Bindable var model: WorkbenchModel
    let imageSize: CGSize
    var tools = true
    @State private var rendered: CGImage?
    @State private var dragStart: CGPoint?
    @State private var dragNow: CGPoint?
    static let corner: CGFloat = 8

    var body: some View {
        canvas
            .task(id: model.doc.guide.updatedAt) { await render() }
    }

    private var canvas: some View {
        let frame = CGRect(origin: .zero, size: imageSize)
        let drawing = tools && (model.blurMode || model.tool != nil)
        let shape = RoundedRectangle(cornerRadius: Self.corner)
        return ZStack(alignment: .topLeading) {
            if let rendered {
                Image(decorative: rendered, scale: CGFloat(rendered.width) / max(imageSize.width, 1))
                    .resizable()
                    .frame(width: imageSize.width, height: imageSize.height)
            } else {
                Image(decorative: model.display, scale: CGFloat(model.display.width) / max(imageSize.width, 1))
                    .resizable()
                    .frame(width: imageSize.width, height: imageSize.height)
            }
            if let a = dragStart, let b = dragNow {
                MarkDraft(tool: model.tool, blur: model.blurMode, a: a, b: b)
            }
            if let id = model.editingText, let m = model.step?.marks.first(where: { $0.id == id }) {
                MarkTextField(text: m.text ?? "") { words in
                    let t = words.trimmingCharacters(in: .whitespacesAndNewlines)
                    if t.isEmpty { model.doc.removeMark(id, from: model.stepID) }
                    else { model.doc.updateMark(id, in: model.stepID) { $0.text = t } }
                    model.editingText = nil
                    model.returnFocus()
                }
                .offset(x: min(m.start.x * imageSize.width, max(0, imageSize.width - 190)), y: m.start.y * imageSize.height - 12)
            }
        }
        .frame(width: imageSize.width, height: imageSize.height, alignment: .topLeading)
        .clipShape(shape)
        .overlay(shape.strokeBorder(.white.opacity(0.16)).allowsHitTesting(false))
        .shadow(color: .black.opacity(0.4), radius: 22, y: 10)
        .contentShape(Rectangle())
        .gesture(drawing ? DragGesture(minimumDistance: 0).onChanged { g in
            if dragStart == nil { dragStart = clamp(g.startLocation, frame) }
            dragNow = clamp(g.location, frame)
        }.onEnded { _ in
            defer { dragStart = nil; dragNow = nil }
            guard let a = dragStart, let b = dragNow, let step = model.step else { return }
            if model.blurMode {
                guard hypot(b.x - a.x, b.y - a.y) >= 6 else { return }
                let r = CGRect(x: min(a.x, b.x) / frame.width, y: min(a.y, b.y) / frame.height,
                               width: abs(b.x - a.x) / frame.width, height: abs(b.y - a.y) / frame.height)
                model.doc.addBlur(r, to: model.stepID)
                if let added = model.step?.blurs.last { model.added.append(.blur(added)) }
                model.returnFocus()
                return
            }
            guard let tool = model.tool,
                  let mark = snapped(tool, from: a, to: b, in: frame) ?? MarkEditing.make(tool, from: a, to: b, in: frame, step: step) else { return }
            model.doc.addMark(mark, to: model.stepID)
            model.added.append(.mark(mark.id))
            if mark.kind == .text { model.editingText = mark.id } else { model.returnFocus() }
        } : nil)
        // Set, not pushed: a card that closes with the pointer still over it leaves no crosshair behind.
        .onContinuousHover { phase in
            switch phase {
            case .active: if drawing { NSCursor.crosshair.set() }
            case .ended: NSCursor.arrow.set()
            }
        }
        .accessibilityLabel(String(localized: "Screenshot for this step"))
    }

    /// Snap: a box, circle or highlight drawn roughly round something found in the shot tightens to it,
    /// and a plain click takes the thing under the pointer. Hold Option to draw freely.
    private func snapped(_ tool: MarkKind, from a: CGPoint, to b: CGPoint, in frame: CGRect) -> Mark? {
        let snappable: [MarkKind] = [.box, .circle, .highlight]
        guard snappable.contains(tool), AppModel.shared.settings.snapMarks, !model.snapTargets.isEmpty,
              !NSEvent.modifierFlags.contains(.option), frame.width > 0, frame.height > 0 else { return nil }
        func unit(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x / frame.width, y: p.y / frame.height) }
        let ua = unit(a), ub = unit(b)
        let drawn = CGRect(x: min(ua.x, ub.x), y: min(ua.y, ub.y), width: abs(ub.x - ua.x), height: abs(ub.y - ua.y))
        let moved = hypot(b.x - a.x, b.y - a.y) >= 6
        guard let target = moved ? SnapGeometry.snap(drawn, to: model.snapTargets) : SnapGeometry.hit(ub, in: model.snapTargets) else { return nil }
        return MarkEditing.make(tool, unitRect: SnapGeometry.padded(target))
    }

    private func clamp(_ p: CGPoint, _ r: CGRect) -> CGPoint {
        CGPoint(x: min(max(p.x, r.minX), r.maxX), y: min(max(p.y, r.minY), r.maxY))
    }

    /// Draws the marks and blurs onto the shot, away from the main thread: a Retina screenshot is millions
    /// of pixels, and redrawing it after every mark is enough to make the card stutter.
    private func render() async {
        guard let step = model.step else { return }
        // Nothing drawn on it yet: the screenshot itself is the picture.
        guard !step.marks.isEmpty || !step.blurs.isEmpty else { rendered = nil; return }
        let style = Styles.definition(model.doc.guide.styleID, brand: AppModel.shared?.settings.brand ?? Brand())
        let original = model.original, pixels = model.displayPixels, space = model.displaySpace
        let image = await Task.detached(priority: .userInitiated) {
            DisplayImage.prepare(AnnotatedImage.render(original, step: step, style: style), pixels: pixels, space: space)
        }.value
        guard !Task.isCancelled else { return }
        rendered = image
    }
}
