import SwiftUI
import QuickShotGuideKit

/// What the preview depends on; a change re-renders the pages.
struct PreviewKey: Hashable {
    var updated: Date
    var styleID: String
    var captionMode: CaptionMode
    var paper: PaperSize
    var landscape: Bool
    var footer: String
    var brand: String
    var logoVersion: Int
    var imageVersion: Int
}

/// The live preview of the exported pages, in the current style. Uses the same layout
/// and drawing code as the PDF writer, so what you see is what you export.
struct PreviewView: View {
    @Bindable var doc: GuideDocument
    @Bindable var ui: GuideUIState
    let app: AppModel
    @State private var pages: [LaidOutPage] = []
    @State private var images: [CGImage?] = []

    private var key: PreviewKey {
        PreviewKey(updated: doc.guide.updatedAt, styleID: doc.guide.styleID, captionMode: doc.guide.captionMode,
                   paper: app.settings.paperSize, landscape: app.landscape(for: doc.guide), footer: app.footer(),
                   brand: "\(app.settings.brandAccentHex)|\(app.settings.brandFont.rawValue)|\(app.settings.brandFooter)",
                   logoVersion: app.settings.logoVersion, imageVersion: doc.imageVersion)
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView([.vertical, .horizontal]) {
                LazyVStack(spacing: 20) {
                    ForEach(pages.indices, id: \.self) { i in
                        PageView(page: pages[i], image: images.indices.contains(i) ? images[i] : nil,
                                 index: i, doc: doc, ui: ui)
                            .id(i)
                    }
                }
                .padding(24)
                .frame(maxWidth: .infinity)
            }
            .onChange(of: doc.selectedStepID) { _, _ in
                guard let s = doc.selectedIndex, let page = pages.firstIndex(where: { $0.stepIndices.contains(s) }) else { return }
                if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                    proxy.scrollTo(page, anchor: .top)
                } else {
                    withAnimation(.default) { proxy.scrollTo(page, anchor: .top) }
                }
            }
        }
        .onDeleteCommand {
            guard let id = doc.selectedStepID else { return }
            if let m = ui.selectedMark {
                doc.removeMark(m, from: id)
                ui.selectedMark = nil
            } else if let b = ui.selectedBlur {
                doc.removeBlur(at: b, from: id)
                ui.selectedBlur = nil
            }
        }
        .onExitCommand { ui.markTool = nil; ui.blurMode = false }
        .background(GeometryReader { geo in
            // Fit the page to the pane's width; Zoom In and Zoom Out scale from there.
            Color.clear
                .onAppear { fit(geo.size.width) }
                .onChange(of: geo.size.width) { _, w in fit(w) }
                .onChange(of: app.settings.paperSize) { _, _ in fit(geo.size.width) }
                .onChange(of: app.settings.orientation) { _, _ in fit(geo.size.width) }
        })
        .task(id: key) { await render() }
        .accessibilityLabel(String(localized: "Page preview"))
    }

    private func fit(_ width: CGFloat) {
        let page = app.settings.paperSize.size(landscape: app.landscape(for: doc.guide)).width
        ui.fitScale = max(0.3, min(1.5, (width - 48) / page))
    }

    private func render() async {
        let input = app.exportInput(for: doc)
        let laid = PDFExporter.pages(input, paper: app.settings.paperSize)
        pages = laid
        if images.count != laid.count { images = Array(repeating: nil, count: laid.count) }
        let rendered = await Task.detached(priority: .userInitiated) {
            laid.map { PageImage.render($0, scale: 2, image: { input.exportImage($0) }, logo: input.logo) }
        }.value
        guard !Task.isCancelled else { return }
        images = rendered
    }
}

struct PageView: View {
    let page: LaidOutPage
    let image: CGImage?
    let index: Int
    @Bindable var doc: GuideDocument
    @Bindable var ui: GuideUIState
    @State private var dragStart: CGPoint?
    @State private var dragNow: CGPoint?
    @State private var target: ImageBox?
    @State private var moving: (id: UUID, rect: CGRect, delta: CGSize)?
    @State private var reshaping: (kind: MarkKind, a: CGPoint, b: CGPoint)?
    @State private var editingText: UUID?

    var body: some View {
        let width = page.size.width * ui.scale
        let height = page.size.height * ui.scale
        ZStack(alignment: .topLeading) {
            if let image {
                Image(decorative: image, scale: 2)
                    .resizable()
                    .interpolation(.high)
            } else {
                Rectangle().fill(.background)
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            editLayer
        }
        .frame(width: width, height: height)
        .overlay(Rectangle().stroke(.separator, lineWidth: 1))
        .contextMenu {
            Button(String(localized: "Copy Page")) { copyPage() }
            Button(String(localized: "Export as PDF…")) {
                NSApp.sendAction(#selector(QuickShotGuideActions.exportPDF(_:)), to: nil, from: nil)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(String(localized: "Page \(index + 1)"))
    }

    /// Editing on top of the page: blur boxes and markup handles for the selected step, and dragging or
    /// clicking on any screenshot to add a blur or a mark with the active tool. Drawing on another step's
    /// screenshot selects that step first.
    @ViewBuilder private var editLayer: some View {
        let z = ui.scale
        let tool = ui.markTool
        let drawing = ui.blurMode || tool != nil
        ZStack(alignment: .topLeading) {
            if let stepIndex = doc.selectedIndex, let box = page.images.first(where: { $0.stepIndex == stepIndex }) {
                let frame = scaled(wholeFrame(box))
                let step = doc.guide.steps[stepIndex]
                ForEach(step.blurs.indices, id: \.self) { b in
                    let u = step.blurs[b]
                    Rectangle()
                        .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: ui.selectedBlur == b ? 2.5 : 1.5, dash: [5, 3]))
                        .contentShape(Rectangle())
                        .frame(width: u.width * frame.width, height: u.height * frame.height)
                        .offset(x: frame.minX + u.minX * frame.width, y: frame.minY + u.minY * frame.height)
                        .onTapGesture { ui.selectedBlur = b; ui.selectedMark = nil }
                        .allowsHitTesting(!drawing)
                        .accessibilityLabel(String(localized: "Blurred area \(b + 1)"))
                }
            }
            // Every mark on the page can be clicked: that selects it and its step. A selected mark can be
            // dragged to move it; its ends can be dragged to resize or re-aim it.
            if !drawing {
                ForEach(page.images, id: \.stepIndex) { box in
                    if doc.guide.steps.indices.contains(box.stepIndex) {
                        let frame = scaled(wholeFrame(box))
                        let step = doc.guide.steps[box.stepIndex]
                        // Biggest first, so a small mark drawn inside a big one (a highlight inside a spotlight) stays grabbable.
                        ForEach(step.marks.sorted { MarkEditing.handleRect($0, in: frame).area > MarkEditing.handleRect($1, in: frame).area }) { m in
                            markHandle(m, step: step, frame: frame, stepNumber: box.stepIndex + 1)
                        }
                    }
                }
            }
            if let move = moving {
                let r = move.rect.offsetBy(dx: move.delta.width, dy: move.delta.height)
                Rectangle()
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [4, 3]))
                    .frame(width: r.width, height: r.height)
                    .offset(x: r.minX, y: r.minY)
                    .allowsHitTesting(false)
            }
            if let a = dragStart, let b = dragNow {
                MarkDraft(tool: tool, blur: ui.blurMode, a: a, b: b)
            }
            if let r = reshaping {
                MarkDraft(tool: r.kind == .arrow ? .arrow : (r.kind == .circle ? .circle : .box), blur: false, a: r.a, b: r.b)
                    .allowsHitTesting(false)
            }
            if let id = editingText, let (m, frame) = markAndFrame(id) {
                let at = CGPoint(x: frame.minX + m.start.x * frame.width, y: frame.minY + m.start.y * frame.height)
                MarkTextField(text: m.text ?? "") { newText in
                    let t = newText.trimmingCharacters(in: .whitespacesAndNewlines)
                    if let stepID = stepID(of: id) {
                        if t.isEmpty { doc.removeMark(id, from: stepID) } else { doc.updateMark(id, in: stepID) { $0.text = t } }
                    }
                    editingText = nil
                }
                .offset(x: min(at.x, page.size.width * z - 190), y: at.y - 12)
            }
        }
        .frame(width: page.size.width * z, height: page.size.height * z, alignment: .topLeading)
        .contentShape(Rectangle())
        .gesture(drawing ? DragGesture(minimumDistance: 0).onChanged { g in
            if dragStart == nil {
                // Pick the screenshot under the pointer; drawing there selects its step.
                guard let hit = page.images.first(where: { scaled($0.frame).contains(g.startLocation) }) else { return }
                if doc.selectedIndex != hit.stepIndex { doc.selectedStepID = doc.guide.steps[hit.stepIndex].id }
                target = hit
                dragStart = g.startLocation
            }
            if let t = target { dragNow = clamp(g.location, to: scaled(t.frame)) }
        }.onEnded { g in
            defer { dragStart = nil; dragNow = nil; target = nil }
            guard let t = target, let a = dragStart, let b = dragNow, doc.guide.steps.indices.contains(t.stepIndex) else { return }
            let frame = scaled(wholeFrame(t))
            guard frame.width > 0, frame.height > 0 else { return }
            let step = doc.guide.steps[t.stepIndex]
            func unit(_ p: CGPoint) -> CGPoint { CGPoint(x: (p.x - frame.minX) / frame.width, y: (p.y - frame.minY) / frame.height) }
            let moved = hypot(b.x - a.x, b.y - a.y) >= 6
            if ui.blurMode {
                guard moved else { return }
                let r = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
                doc.addBlur(CGRect(x: (r.minX - frame.minX) / frame.width, y: (r.minY - frame.minY) / frame.height,
                                   width: r.width / frame.width, height: r.height / frame.height), to: step.id)
                return
            }
            guard let tool, let mark = MarkEditing.make(tool, from: a, to: b, in: frame, step: step) else { return }
            doc.addMark(mark, to: step.id)
            ui.selectedMark = mark.id
            if mark.kind == .text { editingText = mark.id }
        } : nil)
        .onHover { inside in if drawing { inside ? NSCursor.crosshair.push() : NSCursor.pop() } }
    }

    /// Where the step's whole capture sits for a picture drawn framed (see `Framing`), so blurs and marks
    /// are placed and edited in the capture's own unit space.
    private func wholeFrame(_ box: ImageBox) -> CGRect {
        guard doc.guide.steps.indices.contains(box.stepIndex) else { return box.frame }
        return Framing.wholeFrame(box.frame, visible: Framing.visible(doc.guide.steps[box.stepIndex]))
    }

    private func scaled(_ r: CGRect) -> CGRect {
        let z = ui.scale
        return CGRect(x: r.minX * z, y: r.minY * z, width: r.width * z, height: r.height * z)
    }

    private func clamp(_ p: CGPoint, to r: CGRect) -> CGPoint {
        CGPoint(x: min(max(p.x, r.minX), r.maxX), y: min(max(p.y, r.minY), r.maxY))
    }

    /// One mark's click target: selects it; dragged when selected, it moves; a selected line or box also
    /// shows its two ends, which can be dragged. Double-clicking a text label edits its words.
    @ViewBuilder private func markHandle(_ m: Mark, step: Step, frame: CGRect, stepNumber: Int) -> some View {
        let r = MarkEditing.handleRect(m, in: frame)
        let selected = ui.selectedMark == m.id
        Button {
            if doc.selectedStepID != step.id { doc.selectedStepID = step.id }
            ui.selectedMark = m.id
            ui.selectedBlur = nil
        } label: {
            Rectangle()
                .fill(Color.clear)
                .contentShape(Rectangle())
                .overlay(selected && moving == nil
                         ? Rectangle().strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [4, 3])) : nil)
                .frame(width: r.width, height: r.height)
        }
        .buttonStyle(.plain)
        .focusable(false)
        .offset(x: r.minX, y: r.minY)
        .simultaneousGesture(TapGesture(count: 2).onEnded { if m.kind == .text { ui.selectedMark = m.id; editingText = m.id } })
        .simultaneousGesture(DragGesture(minimumDistance: 4).onChanged { g in
            if doc.selectedStepID != step.id { doc.selectedStepID = step.id }
            ui.selectedMark = m.id
            moving = (m.id, r, g.translation)
        }.onEnded { g in
            moving = nil
            let dx = g.translation.width / frame.width, dy = g.translation.height / frame.height
            doc.updateMark(m.id, in: step.id, actionName: String(localized: "Move Markup")) { mark in
                mark.start.x += dx; mark.start.y += dy
                mark.end.x += dx; mark.end.y += dy
                mark = mark.clamped
            }
        })
        .accessibilityLabel(String(localized: "Step \(stepNumber): \(MarkEditing.accessibilityName(m))"))
        if selected && m.isDragged {
            endHandle(m, step: step, frame: frame, start: true)
            endHandle(m, step: step, frame: frame, start: false)
        }
    }

    /// A round grip on one end of a selected line or box.
    @ViewBuilder private func endHandle(_ m: Mark, step: Step, frame: CGRect, start: Bool) -> some View {
        let u = start ? m.clamped.start : m.clamped.end
        let p = CGPoint(x: frame.minX + u.x * frame.width, y: frame.minY + u.y * frame.height)
        let other = start ? m.clamped.end : m.clamped.start
        let q = CGPoint(x: frame.minX + other.x * frame.width, y: frame.minY + other.y * frame.height)
        Circle()
            .fill(Color.white)
            .overlay(Circle().strokeBorder(Color.accentColor, lineWidth: 2))
            .frame(width: 12, height: 12)
            .contentShape(Circle().inset(by: -6))
            .offset(x: p.x - 6, y: p.y - 6)
            .gesture(DragGesture(minimumDistance: 1).onChanged { g in
                let now = clamp(CGPoint(x: p.x + g.translation.width, y: p.y + g.translation.height), to: frame)
                reshaping = (m.kind, start ? now : q, start ? q : now)
            }.onEnded { g in
                reshaping = nil
                let now = clamp(CGPoint(x: p.x + g.translation.width, y: p.y + g.translation.height), to: frame)
                let unit = CGPoint(x: (now.x - frame.minX) / frame.width, y: (now.y - frame.minY) / frame.height)
                doc.updateMark(m.id, in: step.id, actionName: String(localized: "Resize Markup")) { mark in
                    if start { mark.start = unit } else { mark.end = unit }
                }
            })
            .accessibilityHidden(true)
    }

    private func markAndFrame(_ id: UUID) -> (Mark, CGRect)? {
        for box in page.images where doc.guide.steps.indices.contains(box.stepIndex) {
            if let m = doc.guide.steps[box.stepIndex].marks.first(where: { $0.id == id }) { return (m, scaled(wholeFrame(box))) }
        }
        return nil
    }

    private func stepID(of markID: UUID) -> UUID? {
        doc.guide.steps.first { $0.marks.contains { $0.id == markID } }?.id
    }

    private func copyPage() {
        guard let image else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects([NSImage(cgImage: image, size: page.size)])
    }
}
