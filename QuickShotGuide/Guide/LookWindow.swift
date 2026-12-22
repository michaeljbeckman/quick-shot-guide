import AppKit
import SwiftUI
import QuickShotGuideKit

/// What Pick a Look has done so far.
@Observable
final class LookModel {
    /// The PDF in the person's guides folder, once saved.
    var savedURL: URL?
    /// A copy in the app's own temporary folder, for Share and Copy.
    var shareURL: URL?
    var error: String?
    /// Polish is rewriting the steps.
    var polishing = false
    /// What the last Smart Steps press did, in a few words ("Rewrote 6 of 18 steps.").
    var polishNote: String?
    /// The PDF is being drawn and written.
    var saving = false
    /// The wording before the first Polish, so it can be put back.
    var beforePolish: [GuideDocument.Wording]?
}

/// Where a walk ends. On the left, the guide as the page that will be sent; on the right, the looks
/// and one button. After Save the right side becomes "Saved", with the ways to send it.
struct LookView: View {
    @Bindable var doc: GuideDocument
    let app: AppModel
    @Bindable var model: LookModel
    let onEdit: () -> Void
    let onAddMore: () -> Void
    let onNewGuide: () -> Void
    let onMoreFormats: () -> Void
    @State private var pages: [CGImage] = []
    @State private var pagesVersion = 0
    @State private var namingPreset = false
    /// Quick Shot Guide suggested the title (nothing was said): its name field is selected, with a line asking once.
    @FocusState private var titleFocused: Bool
    @State private var askingTitle = false
    @State private var presetName = ""

    private var key: PreviewKey {
        PreviewKey(updated: doc.guide.updatedAt, styleID: doc.guide.styleID, captionMode: doc.guide.captionMode,
                   paper: app.settings.paperSize, landscape: app.landscape(for: doc.guide), footer: app.footer(),
                   brand: "\(app.settings.brandAccentHex)|\(app.settings.brandFont.rawValue)|\(app.settings.brandFooter)",
                   logoVersion: app.settings.logoVersion, imageVersion: doc.imageVersion)
    }

    var body: some View {
        HStack(spacing: 0) {
            preview
                .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            ZStack {
                if let url = model.savedURL {
                    sent(url).transition(.blurReplace)
                } else {
                    choose.transition(.blurReplace)
                }
            }
            .frame(width: 600)
            .frame(maxHeight: .infinity)
            .animation(Feel.swap, value: model.savedURL)
        }
        .task(id: key) { await render() }
    }

    // MARK: The page

    private var preview: some View {
        ScrollView {
            VStack(spacing: 20) {
                if pages.isEmpty {
                    ProgressView().padding(80)
                }
                ForEach(pages.indices, id: \.self) { i in
                    Image(decorative: pages[i], scale: 2)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .shadow(color: .black.opacity(0.28), radius: 14, y: 6)
                        .accessibilityLabel(String(localized: "Page \(i + 1)"))
                }
            }
            // The page eases into its new look rather than snapping.
            .id(pagesVersion)
            .transition(.opacity)
            .animation(Feel.swap, value: pagesVersion)
            .padding(32)
            .frame(maxWidth: 620)
            .frame(maxWidth: .infinity)
        }
        .background(Color(nsColor: .underPageBackgroundColor))
    }

    private func render() async {
        let input = app.exportInput(for: doc)
        let laid = PDFExporter.pages(input, paper: app.settings.paperSize)
        let rendered = await Task.detached(priority: .userInitiated) {
            laid.compactMap { PageImage.render($0, scale: 2, image: { input.exportImage($0) }, logo: input.logo) }
        }.value
        guard !Task.isCancelled else { return }
        withAnimation(Feel.swap) {
            pages = rendered
            pagesVersion += 1
        }
    }

    // MARK: Choosing

    private var choose: some View {
        VStack(alignment: .leading, spacing: 16) {
            TextField(String(localized: "Title"), text: Binding(get: { doc.guide.title }, set: { doc.setTitle($0) }))
                .textFieldStyle(.plain)
                .font(QuickTheme.display(26))
                .focused($titleFocused)
                .accessibilityLabel(String(localized: "Guide title"))
                .onAppear {
                    guard app.windows.titleToConfirm.contains(doc.id) else { return }
                    app.windows.titleToConfirm.remove(doc.id)
                    askingTitle = true
                    titleFocused = true
                    // Select the suggestion so typing replaces it.
                    DispatchQueue.main.async {
                        if let editor = NSApp.keyWindow?.firstResponder as? NSTextView { editor.selectAll(nil) }
                    }
                }
            if askingTitle {
                Text("Quick Shot Guide suggested this name. Type a better one, or keep it.")
                    .font(QuickTheme.body(12, .semibold))
                    .foregroundStyle(Color.accentColor)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    presets
                    LookPicker(doc: doc, app: app)
                    HStack(spacing: 12) {
                        Picker(String(localized: "Captions"), selection: Binding(get: { doc.guide.captionMode }, set: { doc.setCaptionMode($0) })) {
                            Text("Short").tag(CaptionMode.short)
                            Text("Full").tag(CaptionMode.full)
                        }
                        Picker(String(localized: "Pages"), selection: Binding(get: { app.settings.orientation }, set: { app.settings.orientation = $0 })) {
                            Text("Automatic").tag(PageOrientation.automatic)
                            Text("Portrait").tag(PageOrientation.portrait)
                            Text("Landscape").tag(PageOrientation.landscape)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    TypeAndColourRow(doc: doc, app: app)
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Smart Steps").font(.callout.weight(.semibold)).foregroundStyle(.secondary)
                        polishRow
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 4)
            }
            .scrollIndicators(.never)
            if let error = model.error {
                Text(error).font(.callout).foregroundStyle(.red)
            } else if let note = model.polishNote {
                Label(note, systemImage: "checkmark.circle").font(.callout).foregroundStyle(.secondary)
            }
            HStack(spacing: 10) {
                Button(String(localized: "Save PDF")) { save() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.glassProminent)
                    .disabled(doc.guide.steps.isEmpty || model.saving)
                if model.saving {
                    ProgressView().controlSize(.small)
                        .accessibilityLabel(String(localized: "Saving"))
                }
                Button(String(localized: "Add More Steps"), action: onAddMore)
                    .buttonStyle(.glass)
                Spacer()
                Button(String(localized: "Edit Steps"), action: onEdit).buttonStyle(.glass)
            }
            .controlSize(.large)
            .buttonBorderShape(.capsule)
        }
        .padding(24)
        .alert(String(localized: "Name This Preset"), isPresented: $namingPreset) {
            TextField(String(localized: "Name"), text: $presetName)
            Button(String(localized: "Save")) { savePreset() }
            Button(String(localized: "Cancel"), role: .cancel) {}
        }
    }

    // MARK: Presets

    private var allPresets: [LookPreset] { LookPreset.builtIn + app.settings.presets }

    /// One tap for a whole setup: look, layout, page direction and captions.
    private var presets: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(allPresets) { preset in
                    Chip(title: preset.name, selected: preset.matches(doc.guide, landscape: app.landscape(for: doc.guide))) {
                        withAnimation(Feel.spring) {
                            doc.apply(preset)
                            app.settings.orientation = preset.landscape ? .landscape : .portrait
                        }
                    }
                    .contextMenu {
                        if app.settings.presets.contains(preset) {
                            Button(String(localized: "Delete Preset"), role: .destructive) {
                                withAnimation(Feel.spring) { app.settings.presets.removeAll { $0.id == preset.id } }
                            }
                        }
                    }
                }
                Chip(title: String(localized: "Save as Preset"), symbol: "plus") {
                    presetName = ""
                    namingPreset = true
                }
            }
            .padding(.vertical, 2)
        }
        .scrollIndicators(.never)
    }

    private func savePreset() {
        let name = presetName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        withAnimation(Feel.spring) {
            app.settings.presets.append(LookPreset(name: name, styleID: Styles.lookID(for: doc.guide),
                                                   layout: Styles.layout(for: doc.guide).rawValue,
                                                   landscape: app.landscape(for: doc.guide), captionMode: doc.guide.captionMode))
        }
    }

    // MARK: Polish

    /// Rewrites every step's instruction as one set, on this Mac.
    private var polishRow: some View {
        HStack(spacing: 8) {
            ForEach(PolishTone.allCases, id: \.self) { tone in
                Chip(title: tone.title, symbol: tone == .tidy ? "wand.and.sparkles" : nil) { polish(tone) }
                    .disabled(model.polishing || doc.guide.steps.isEmpty)
            }
            if model.polishing {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Rewriting…").font(.callout).foregroundStyle(.secondary)
                }
                .accessibilityLabel(String(localized: "Polishing"))
                    .transition(.opacity)
            } else if model.beforePolish != nil {
                Chip(title: String(localized: "Undo"), symbol: "arrow.uturn.backward") {
                    if let before = model.beforePolish { doc.restore(before) }
                    withAnimation(Feel.spring) { model.beforePolish = nil }
                }
                .transition(.scale.combined(with: .opacity))
            }
        }
        .animation(Feel.spring, value: model.polishing)
    }

    private func polish(_ tone: PolishTone) {
        guard !model.polishing else { return }
        if let reason = CaptionCleaner.unavailableReason {
            model.error = reason
            return
        }
        model.error = nil
        model.polishNote = nil
        model.polishing = true
        let before = doc.wording
        let actions = doc.actions
        Task {
            let out = await CaptionCleaner.polish(actions, tone: tone, useModel: true)
            model.polishing = false
            guard let out else {
                model.error = String(localized: "Polish couldn’t rewrite these steps.")
                return
            }
            // Say what happened, so a press is never silent.
            let changed = zip(out, actions).filter { $0 != $1 }.count
            guard changed > 0 else {
                model.polishNote = String(localized: "These steps already read well; nothing to change.")
                return
            }
            if model.beforePolish == nil { model.beforePolish = before }
            doc.applyPolish(out)
            model.polishNote = changed == 1 ? String(localized: "Rewrote 1 step.") : String(localized: "Rewrote \(changed) of \(actions.count) steps.")
        }
    }

    private func save() {
        if app.autoSaver.folder == nil {
            guard app.autoSaver.chooseFolder() else { return }
        }
        // From here on every guide keeps a PDF in that folder, and it follows later edits.
        app.settings.autoSave = true
        guard !model.saving else { return }
        model.saving = true
        Task {
            // Drawn and written away from the main thread: a long guide takes a moment, and the window stays live.
            let url = await app.autoSaver.save(doc)
            model.saving = false
            if let url {
                model.shareURL = app.autoSaver.temporaryCopy(of: url)
                model.savedURL = url
                model.error = nil
            } else {
                model.error = app.autoSaver.lastError ?? String(localized: "Quick Shot Guide couldn’t save the PDF.")
            }
        }
    }

    // MARK: Saved

    private func sent(_ url: URL) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            Spacer()
            Image(systemName: "checkmark.circle")
                .font(.system(size: 48, weight: .light))
                .symbolEffect(.bounce, value: model.savedURL)
                .accessibilityHidden(true)
            Text("Saved")
                .font(.largeTitle.weight(.bold))
            Text(url.lastPathComponent)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            HStack(spacing: 10) {
                if let share = model.shareURL {
                    ShareLink(item: share) { Text("Share") }
                    Button(String(localized: "Copy")) { copy(share) }
                }
                Button(String(localized: "Show in Finder")) { reveal(url) }
                Button(String(localized: "More Formats…"), action: onMoreFormats)
            }
            .buttonStyle(.glass)
            HStack(spacing: 10) {
                Button(String(localized: "New Guide"), action: onNewGuide)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.glassProminent)
                Button(String(localized: "Change the Look")) { model.savedURL = nil }.buttonStyle(.glass)
                Button(String(localized: "Edit Steps"), action: onEdit)
            }
            Spacer()
        }
        .controlSize(.large)
        .buttonBorderShape(.capsule)
        .padding(32)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func copy(_ url: URL) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects([url as NSURL])
    }

    private func reveal(_ url: URL) {
        let folder = app.autoSaver.folder
        let ok = folder?.startAccessingSecurityScopedResource() ?? false
        NSWorkspace.shared.activateFileViewerSelecting([url])
        if ok { folder?.stopAccessingSecurityScopedResource() }
    }
}
