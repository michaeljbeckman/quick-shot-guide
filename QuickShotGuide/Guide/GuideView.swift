import SwiftUI
import QuickLook
import QuickShotGuideKit

/// Per-window view state.
@Observable
final class GuideUIState {
    var showPreview = true
    var zoom: CGFloat = 1
    /// Scale that fits a page to the preview pane's width.
    var fitScale: CGFloat = 1
    var scale: CGFloat { zoom * fitScale }
    /// Blur Area is on: dragging on a screenshot adds a blur box.
    var blurMode = false { didSet { if blurMode { markTool = nil } } }
    var selectedBlur: Int?
    /// The markup tool in use, if any. Turning one on turns Blur Area off.
    var markTool: MarkKind? { didSet { if markTool != nil { blurMode = false } } }
    var selectedMark: UUID?
    var focusTitle = false
    var quickLookURL: URL?
    var dictateStepID: UUID?
}

/// Steps on the left, live page preview on the right.
struct GuideView: View {
    @Bindable var doc: GuideDocument
    @Bindable var ui: GuideUIState
    let app: AppModel
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        HSplitView {
            StepsList(doc: doc, ui: ui, app: app)
                .frame(minWidth: 320, idealWidth: 420, maxWidth: .infinity)
            if ui.showPreview {
                PreviewView(doc: doc, ui: ui, app: app)
                    .frame(minWidth: 360, idealWidth: 640, maxWidth: .infinity)
            }
        }
        // Register edits with the undo manager the window's Edit menu actually uses.
        .onAppear { if let undoManager { doc.undoManager = undoManager } }
        .onChange(of: undoManager) { _, m in if let m { doc.undoManager = m } }
        .quickLookPreview($ui.quickLookURL)
        .sheet(item: Binding(get: { ui.dictateStepID.map(IdentifiedUUID.init) }, set: { ui.dictateStepID = $0?.id })) { item in
            DictateAgainSheet(doc: doc, stepID: item.id, app: app) { ui.dictateStepID = nil }
        }
    }
}

struct IdentifiedUUID: Identifiable { let id: UUID }

// MARK: Steps list

struct StepsList: View {
    @Bindable var doc: GuideDocument
    @Bindable var ui: GuideUIState
    let app: AppModel
    @FocusState private var titleFocused: Bool
    @State private var titleText = ""

    var body: some View {
        List(selection: $doc.selectedStepID) {
            TextField(String(localized: "Title"), text: $titleText)
                .font(.title3.weight(.semibold))
                .textFieldStyle(.plain)
                .focused($titleFocused)
                .onSubmit { commitTitle() }
                .onChange(of: titleFocused) { _, focused in if !focused { commitTitle() } }
                .accessibilityLabel(String(localized: "Guide title"))
                .selectionDisabled()
                .padding(.vertical, 4)
            if doc.guide.steps.isEmpty {
                EmptyStepsView(app: app, guideID: doc.id)
                    .selectionDisabled()
            }
            ForEach(Array(doc.guide.steps.enumerated()), id: \.element.id) { index, step in
                StepRow(doc: doc, ui: ui, app: app, step: step, number: index + 1)
                    .tag(Optional(step.id))
            }
            .onMove { doc.moveSteps(from: $0, to: $1) }
            if let skipped = doc.guide.skipped, !skipped.isEmpty {
                Button {
                    doc.restoreSkipped()
                } label: {
                    Label(skipped.count == 1 ? String(localized: "Show 1 skipped click") : String(localized: "Show \(skipped.count) skipped clicks"),
                          systemImage: "arrow.uturn.backward")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .selectionDisabled()
                .help(String(localized: "Put back the clicks Record left out because nothing was said about them"))
            }
            if !doc.guide.steps.isEmpty {
                GuideTagsSection(doc: doc)
                    .selectionDisabled()
                RelatedSection(doc: doc, app: app)
                    .selectionDisabled()
            }
        }
        .listStyle(.inset)
        .onDeleteCommand { doc.deleteSelectedStep() }
        .onKeyPress(.space) {
            // Space is Quick Look only when no caption or title is being edited.
            if NSApp.keyWindow?.firstResponder is NSTextView { return .ignored }
            guard let step = doc.selectedStep else { return .ignored }
            ui.quickLookURL = doc.imageURL(for: step)
            return .handled
        }
        .onAppear { titleText = doc.guide.title; if ui.focusTitle { focusTitle() } }
        .onChange(of: doc.guide.title) { _, t in if !titleFocused { titleText = t } }
        .onChange(of: ui.focusTitle) { _, f in if f { focusTitle() } }
    }

    private func focusTitle() {
        titleText = doc.guide.title
        titleFocused = true
        ui.focusTitle = false
        // Select the suggested title so typing replaces it.
        DispatchQueue.main.async {
            if let editor = NSApp.keyWindow?.firstResponder as? NSTextView { editor.selectAll(nil) }
        }
    }

    private func commitTitle() {
        let t = titleText.trimmingCharacters(in: .whitespacesAndNewlines)
        if t != doc.guide.title { doc.setTitle(t) }
    }
}

struct EmptyStepsView: View {
    let app: AppModel
    let guideID: UUID

    var body: some View {
        ContentUnavailableView {
            Label(String(localized: "No steps yet"), systemImage: "camera.viewfinder")
        } description: {
            Text("Press \(app.settings.shortcut.displayString) anywhere to capture a step.")
        } actions: {
            Button(String(localized: "Capture a Step")) { app.capture.addStep(to: guideID) }
        }
        .frame(maxWidth: .infinity)
    }
}

struct StepRow: View {
    @Bindable var doc: GuideDocument
    @Bindable var ui: GuideUIState
    let app: AppModel
    let step: Step
    let number: Int
    @State private var text = ""
    @FocusState private var focused: Bool
    @State private var editing = false
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            row
            // One click takes a step out (Undo puts it back): every click is kept while recording, so a stray
            // one is removed here rather than guessed away.
            Button { doc.removeStep(step.id) } label: { Image(systemName: "trash") }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .opacity(hovering || doc.selectedStepID == step.id ? 1 : 0)
                .help(String(localized: "Delete Step"))
                .accessibilityLabel(String(localized: "Delete step \(number)"))
        }
        .onHover { hovering = $0 }
    }

    @ViewBuilder private var row: some View {
        HStack(alignment: .top, spacing: 10) {
            Text(number, format: .number)
                .font(.body.monospacedDigit().weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(minWidth: 22, alignment: .trailing)
            thumbnail
            VStack(alignment: .leading, spacing: 3) {
                if editing {
                    TextField(String(localized: "Caption"), text: $text, axis: .vertical)
                        .textFieldStyle(.plain)
                        .lineLimit(1...14)
                        .focused($focused)
                        .onKeyPress(.return, phases: .down) { press in
                            if press.modifiers.contains(.shift) {
                                text += "\n"
                                StepTextEditing.moveCaretToEnd()
                                return .handled
                            }
                            if let next = StepTextEditing.handleReturn(text) {
                                text = next
                                StepTextEditing.moveCaretToEnd()
                                return .handled
                            }
                            return .ignored
                        }
                        .onSubmit { commit(); editing = false }
                        .onAppear { DispatchQueue.main.async { focused = true } }
                        .accessibilityLabel(String(localized: "Caption for step \(number)"))
                    StepTextBar(text: $text)
                } else {
                    // One click edits in place. A list row would otherwise only select on the first click.
                    Button {
                        doc.selectedStepID = step.id
                        editing = true
                    } label: {
                        StepTextView(text: text)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .focusable(false)
                    .accessibilityLabel(String(localized: "Caption for step \(number): \(StepText.plain(text))"))
                    .accessibilityHint(String(localized: "Edit caption"))
                }
                // What was said, word for word, tucked away: the cleaned step above is what shows.
                if !step.spoken.isEmpty {
                    DisclosureGroup {
                        Text(step.spoken)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } label: {
                        Text("What you said").font(.caption).foregroundStyle(.tertiary)
                    }
                    .controlSize(.mini)
                }
                if doc.cleanupPending.contains(step.id) {
                    ProgressView().controlSize(.mini)
                        .accessibilityLabel(String(localized: "Cleaning up the caption"))
                }
                // 1.1: no "Needs review" labels (Check This Guide and agent notes are 1.2).
                if Features.checkGuide, let review = step.review {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Label(String(localized: "Needs review"), systemImage: "exclamationmark.triangle.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.orange)
                        Text(review.source == "agent" ? String(localized: "Your agent: \(review.note)") : review.note)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(3)
                        Spacer(minLength: 0)
                        Button(String(localized: "Mark as Reviewed")) { doc.setReview(nil, for: step.id) }
                            .controlSize(.small)
                    }
                    .accessibilityElement(children: .combine)
                }
                if doc.selectedStepID == step.id, !(step.marks.isEmpty && step.blurs.isEmpty) {
                    StepMarksList(doc: doc, ui: ui, step: step)
                }
            }
        }
        .padding(.vertical, 4)
        .onChange(of: focused) { _, f in if !f && editing { commit(); editing = false } }
        .onAppear { text = step.caption(doc.guide.captionMode) }
        .onChange(of: step) { _, s in if !focused { text = s.caption(doc.guide.captionMode) } }
        .onChange(of: doc.guide.captionMode) { _, m in if !focused { text = step.caption(m) } }
        .contextMenu { StepContextMenu(doc: doc, ui: ui, app: app, stepID: step.id) }
        .accessibilityElement(children: .contain)
    }

    private var thumbnail: some View {
        Group {
            if let img = doc.image(for: step) {
                Image(decorative: img, scale: 1)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            } else {
                Image(systemName: "photo").foregroundStyle(.tertiary)
            }
        }
        .frame(width: 72, height: 48)
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .overlay(alignment: .bottomTrailing) {
            if !step.marks.isEmpty {
                Image(systemName: "pencil.tip.crop.circle.fill")
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, Color(red: 1, green: 0.23, blue: 0.19))
                    .font(.system(size: 14))
                    .offset(x: 4, y: 4)
                    .accessibilityLabel(String(localized: "Has markup"))
            }
        }
        .id(doc.imageVersion)
        .accessibilityLabel(String(localized: "Screenshot for step \(number)"))
    }

    private func commit() {
        doc.setCaption(text.trimmingCharacters(in: .whitespacesAndNewlines), for: step.id)
    }
}

struct StepContextMenu: View {
    let doc: GuideDocument
    let ui: GuideUIState
    let app: AppModel
    let stepID: UUID

    var body: some View {
        Button(String(localized: "Retake Screenshot")) { app.capture.retake(stepID: stepID, in: doc.id) }
        Button(String(localized: "Dictate Caption Again")) { ui.dictateStepID = stepID }
        Divider()
        Button(String(localized: "Use What I Said")) { doc.useWhatISaid(stepID) }
        Button(String(localized: "Clean Up Caption")) { GuideActions.cleanUp(stepID, doc: doc, app: app) }
        Divider()
        if let step = doc.guide.steps.first(where: { $0.id == stepID }), step.marks.contains(where: { $0.kind == .click }) {
            Button(step.clickHidden == true ? String(localized: "Show Click Circle") : String(localized: "Hide Click Circle")) {
                doc.setClickHidden(step.clickHidden != true, for: stepID)
            }
        }
        if let step = doc.guide.steps.first(where: { $0.id == stepID }), step.framing != nil {
            if step.framingOff == true {
                Button(String(localized: "Show Less")) { doc.setShowsWhole(false, for: stepID) }
            } else {
                Button(String(localized: "Show More")) { doc.setShowsWhole(true, for: stepID) }
            }
            Divider()
        }
        Button(String(localized: "Copy Image")) { GuideActions.copyImage(stepID, doc: doc) }
        Button(String(localized: "Copy Caption")) { GuideActions.copyCaption(stepID, doc: doc) }
        Divider()
        Button(String(localized: "Delete Step")) { doc.removeStep(stepID) }
    }
}

/// Shared step actions for menus, context menus and the toolbar.
enum GuideActions {
    static func cleanUp(_ stepID: UUID, doc: GuideDocument, app: AppModel) {
        guard let i = doc.index(of: stepID) else { return }
        doc.clearEdited(stepID)
        let spoken = doc.guide.steps[i].spoken
        doc.cleanupPending.insert(stepID)
        Task {
            let result = await CaptionCleaner.clean(spoken, useModel: app.settings.cleanupEnabled)
            doc.applyCleanup(stepID, short: result.short, full: result.full)
        }
    }

    static func copyImage(_ stepID: UUID, doc: GuideDocument) {
        guard let i = doc.index(of: stepID) else { return }
        let step = doc.guide.steps[i]
        guard let img = doc.image(for: step) else { return }
        let flat = AnnotatedImage.render(img, step: step, style: Styles.definition(doc.guide.styleID))
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects([NSImage(cgImage: flat, size: step.pointSize)])
    }

    static func copyCaption(_ stepID: UUID, doc: GuideDocument) {
        guard let i = doc.index(of: stepID) else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(doc.guide.steps[i].caption(doc.guide.captionMode), forType: .string)
    }
}

/// Dictate Caption Again: the caption bar as a sheet in the guide window.
struct DictateAgainSheet: View {
    let doc: GuideDocument
    let stepID: UUID
    let app: AppModel
    let onClose: () -> Void
    @State private var model: CaptionBarModel?

    var body: some View {
        Group {
            if let model { CaptionBarView(model: model) }
        }
        .frame(minWidth: 600)
        .onAppear {
            let number = (doc.index(of: stepID) ?? 0) + 1
            let m = CaptionBarModel(stepNumber: number, dictation: app.dictation, locale: app.settings.dictationLocale, floating: false)
            m.onNext = { finish(m) }
            m.onFinish = { finish(m) }
            m.onCancel = { Task { await m.cancel(); onClose() } }
            model = m
            m.startListening()
        }
    }

    private func finish(_ m: CaptionBarModel) {
        Task {
            let spoken = await m.finishText()
            onClose()
            guard !spoken.isEmpty else { return }
            doc.setSpoken(spoken, for: stepID, undoable: true)
            doc.cleanupPending.insert(stepID)
            let result = await CaptionCleaner.clean(spoken, useModel: app.settings.cleanupEnabled)
            doc.applyCleanup(stepID, short: result.short, full: result.full)
        }
    }
}


// MARK: The selected step's marks, as a list

/// Every mark and blur on the selected step: what it is, its colour and what it points at. A row selects the
/// mark on the picture (to move or resize it there); the colour menu recolours it; the button deletes it.
struct StepMarksList: View {
    @Bindable var doc: GuideDocument
    @Bindable var ui: GuideUIState
    let step: Step
    @State private var text = ShotText.empty

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(String(localized: "Mark Up"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.top, 4)
            ForEach(step.marks) { mark in
                row(selected: ui.selectedMark == mark.id,
                    swatch: MarkPalette.color(mark.color ?? ""),
                    label: MarkList.describe(mark, text: text).line,
                    select: { ui.selectedMark = mark.id; ui.selectedBlur = nil },
                    delete: {
                        if ui.selectedMark == mark.id { ui.selectedMark = nil }
                        doc.removeMark(mark.id, from: step.id)
                    }) {
                    Menu {
                        ForEach(MarkPalette.choices, id: \.hex) { c in
                            Button(c.name) {
                                doc.updateMark(mark.id, in: step.id, actionName: String(localized: "Change Colour")) { $0.color = c.hex.isEmpty ? nil : c.hex }
                            }
                        }
                    } label: {
                        Image(systemName: "paintpalette")
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help(String(localized: "Change colour"))
                    .accessibilityLabel(String(localized: "Change colour"))
                }
            }
            ForEach(step.blurs.indices, id: \.self) { i in
                row(selected: ui.selectedBlur == i, swatch: nil, label: MarkList.describeBlur(step.blurs[i]).line,
                    select: { ui.selectedBlur = i; ui.selectedMark = nil },
                    delete: {
                        ui.selectedBlur = nil
                        doc.removeBlur(at: i, from: step.id)
                    }) { EmptyView() }
            }
        }
        .task(id: step.imageFile) {
            if let image = doc.image(for: step) { text = await ShotTextReader.read(image) }
        }
    }

    private func row<Extra: View>(selected: Bool, swatch: Color?, label: String, select: @escaping () -> Void,
                                  delete: @escaping () -> Void, @ViewBuilder extra: () -> Extra) -> some View {
        HStack(spacing: 6) {
            Button(action: select) {
                HStack(spacing: 6) {
                    if let swatch {
                        Circle().fill(swatch).frame(width: 9, height: 9)
                    } else {
                        Image(systemName: "eye.slash").font(.caption2).foregroundStyle(.secondary).frame(width: 9)
                    }
                    Text(label).font(.caption).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
            .accessibilityAddTraits(selected ? .isSelected : [])
            extra()
            Button(action: delete) { Image(systemName: "trash") }
                .buttonStyle(.borderless)
                .help(String(localized: "Delete"))
                .accessibilityLabel(String(localized: "Delete \(label)"))
        }
        .padding(.vertical, 2)
        .padding(.horizontal, 4)
        .background(selected ? Color.accentColor.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 4))
    }
}

// MARK: Tags and related guides

/// The guide's tags: each with a remove button, a field to add more, and the app as a suggestion.
struct GuideTagsSection: View {
    @Bindable var doc: GuideDocument
    @State private var newTag = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(String(localized: "Tags")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            HStack(spacing: 10) {
                ForEach(doc.guide.tags ?? [], id: \.self) { tag in
                    HStack(spacing: 3) {
                        Text(tag).font(.callout)
                        Button { doc.removeTag(tag) } label: { Image(systemName: "xmark").font(.caption2) }
                            .buttonStyle(.borderless)
                            .help(String(localized: "Remove tag"))
                            .accessibilityLabel(String(localized: "Remove tag \(tag)"))
                    }
                }
                TextField(String(localized: "Add tag"), text: $newTag)
                    .textFieldStyle(.plain)
                    .font(.callout)
                    .frame(minWidth: 80, maxWidth: 160)
                    .onSubmit {
                        doc.addTags(newTag.components(separatedBy: ","))
                        newTag = ""
                    }
                    .accessibilityLabel(String(localized: "Add tag"))
                ForEach(Array(Tags.suggested(for: doc.guide, stepApps: doc.guide.steps.compactMap(\.app)).prefix(2)), id: \.self) { t in
                    Button(String(localized: "+ \(t)")) { doc.addTags([t]) }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                        .help(String(localized: "Add the tag “\(t)”"))
                }
                Spacer(minLength: 0)
            }
        }
        .padding(.vertical, 6)
    }
}

/// Guides this one links to ("[[Title]]" in a step, or added here) and guides that link to it.
struct RelatedSection: View {
    @Bindable var doc: GuideDocument
    let app: AppModel

    var body: some View {
        let all = app.library.guides.map { $0.id == doc.id ? doc.guide : $0 }
        let links = Knowledge.links(of: doc.guide, in: all)
        let back = Knowledge.backlinks(to: doc.id, in: all).filter { !links.contains($0) }
        let byID = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(String(localized: "Related")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                Menu {
                    ForEach(Array(all.filter { $0.id != doc.id && !links.contains($0.id) }.prefix(30))) { g in
                        Button(g.displayTitle) { doc.setLinks((doc.guide.links ?? []) + [g.id]) }
                    }
                } label: { Image(systemName: "plus") }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(String(localized: "Link a related guide"))
                .accessibilityLabel(String(localized: "Link a related guide"))
            }
            if links.isEmpty && back.isEmpty {
                Text(String(localized: "Type [[Guide title]] in a step, or use +, to link guides."))
                    .font(.caption).foregroundStyle(.tertiary)
            }
            ForEach(links, id: \.self) { id in
                if let g = byID[id] { row(g, outgoing: true, removable: (doc.guide.links ?? []).contains(id)) }
            }
            ForEach(back, id: \.self) { id in
                if let g = byID[id] { row(g, outgoing: false, removable: false) }
            }
        }
        .padding(.vertical, 6)
    }

    private func row(_ g: Guide, outgoing: Bool, removable: Bool) -> some View {
        HStack(spacing: 6) {
            Button {
                app.windows.openGuide(g.id)
            } label: {
                Label(g.displayTitle, systemImage: outgoing ? "arrow.up.right" : "arrow.down.left").font(.callout)
            }
            .buttonStyle(.link)
            .help(outgoing ? String(localized: "This guide links to it") : String(localized: "It links to this guide"))
            if removable {
                Button { doc.setLinks((doc.guide.links ?? []).filter { $0 != g.id }) } label: { Image(systemName: "xmark").font(.caption2) }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(String(localized: "Unlink \(g.displayTitle)"))
            }
        }
    }
}
