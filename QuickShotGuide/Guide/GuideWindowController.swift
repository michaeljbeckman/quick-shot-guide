import AppKit
import SwiftUI
import PDFKit
import UniformTypeIdentifiers
import QuickShotGuideKit

/// One window per guide: steps, live preview, and toolbar items (Add Step, Markup, Style, Export).
final class GuideWindowController: NSWindowController, NSWindowDelegate, NSToolbarDelegate, NSMenuItemValidation, QuickShotGuideActions {
    let guideDocument: GuideDocument
    let ui = GuideUIState()
    private unowned let app: AppModel
    /// Undo for this guide. The window's delegate (WindowManager) hands it to the window.
    let undo = UndoManager()
    private var styleButton: NSButton?
    private var markupControl: NSSegmentedControl?
    private var titleObservation: Task<Void, Never>?
    private var keyMonitor: Any?

    init(document: GuideDocument, app: AppModel) {
        self.guideDocument = document
        self.app = app
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1100, height: 720),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.minSize = CGSize(width: 760, height: 520)
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        super.init(window: window)
        guideDocument.undoManager = undo
        window.contentViewController = NSHostingController(rootView: GuideView(doc: guideDocument, ui: ui, app: app))
        window.setContentSize(CGSize(width: 1100, height: 720))
        window.setFrameAutosaveName("GuideWindow")
        if window.frame.origin == .zero { window.center() }
        let toolbar = NSToolbar(identifier: "GuideToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconAndLabel
        toolbar.allowsUserCustomization = false
        window.toolbar = toolbar
        window.toolbarStyle = .unified
        updateTitle()
        observeTitle()
        observeTools()
        installKeyMonitor()
    }

    isolated deinit {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
    }

    /// Esc and Delete for the preview's tools. The preview doesn't take keyboard focus (a click there draws),
    /// so these keys are handled for the whole window, unless someone is typing in a text field.
    private func installKeyMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.window, !(self.window?.firstResponder is NSTextView) else { return event }
            let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            guard mods.isEmpty || mods == .function else { return event }
            switch event.keyCode {
            case 53 where self.ui.markTool != nil || self.ui.blurMode:   // Esc
                self.ui.markTool = nil
                self.ui.blurMode = false
                return nil
            case 51, 117:   // Delete, Forward Delete
                guard let id = self.guideDocument.selectedStepID else { return event }
                if let m = self.ui.selectedMark {
                    self.guideDocument.removeMark(m, from: id)
                    self.ui.selectedMark = nil
                    return nil
                }
                if let b = self.ui.selectedBlur {
                    self.guideDocument.removeBlur(at: b, from: id)
                    self.ui.selectedBlur = nil
                    return nil
                }
                return event
            default:
                return event
            }
        }
    }

    required init?(coder: NSCoder) { nil }

    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? { undo }

    /// Keeps the toolbar's markup control in step with the menu and the Esc key.
    private func observeTools() {
        withObservationTracking {
            _ = ui.markTool
            _ = ui.blurMode
            _ = ui.selectedMark
        } onChange: { [weak self] in
            DispatchQueue.main.async {
                guard let self else { return }
                self.syncMarkupControl()
                // Working on markup: no text field should keep the keyboard, so Delete and Esc reach the markup.
                if self.ui.markTool != nil || self.ui.blurMode || self.ui.selectedMark != nil,
                   self.window?.firstResponder is NSTextView {
                    self.window?.makeFirstResponder(nil)
                }
                self.observeTools()
            }
        }
    }

    /// Segment order: Blur, then MarkKind.allCases.
    private func syncMarkupControl() {
        guard let c = markupControl else { return }
        c.setSelected(ui.blurMode, forSegment: 0)
        for (i, kind) in MarkKind.allCases.enumerated() { c.setSelected(ui.markTool == kind, forSegment: i + 1) }
    }

    @objc private func markupControlChanged(_ sender: NSSegmentedControl) {
        let i = sender.selectedSegment
        let wasOn = i == 0 ? ui.blurMode : ui.markTool == MarkKind.allCases[i - 1]
        ui.selectedBlur = nil
        ui.selectedMark = nil
        if wasOn {
            ui.blurMode = false
            ui.markTool = nil
        } else if i == 0 {
            ui.blurMode = true
        } else {
            ui.markTool = MarkKind.allCases[i - 1]
        }
        ensureStepSelected()
        syncMarkupControl()
    }

    /// A tool needs a screenshot to draw on: pick the first step if none is selected, and show the preview.
    private func ensureStepSelected() {
        if guideDocument.selectedStepID == nil { guideDocument.selectedStepID = guideDocument.guide.steps.first?.id }
        if (ui.blurMode || ui.markTool != nil) && !ui.showPreview { ui.showPreview = true }
    }

    private func observeTitle() {
        withObservationTracking {
            _ = guideDocument.guide.title
            _ = guideDocument.guide.steps.count
            _ = guideDocument.guide.styleID
        } onChange: { [weak self] in
            DispatchQueue.main.async {
                self?.updateTitle()
                self?.observeTitle()
            }
        }
    }

    private func updateTitle() {
        window?.title = guideDocument.guide.displayTitle
        let n = guideDocument.guide.steps.count
        window?.subtitle = n == 1 ? String(localized: "1 step") : String(localized: "\(n) steps")
        styleButton?.title = Styles.name(guideDocument.guide.styleID)
        window?.representedURL = nil
    }

    // MARK: Toolbar

    private let addID = NSToolbarItem.Identifier("addStep")
    private let styleID = NSToolbarItem.Identifier("style")
    private let markupID = NSToolbarItem.Identifier("markup")
    private let exportID = NSToolbarItem.Identifier("export")

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [addID, markupID, .flexibleSpace, styleID, exportID]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        switch id {
        case addID:
            let item = NSToolbarItem(itemIdentifier: id)
            item.label = String(localized: "Add Step")
            item.toolTip = String(localized: "Capture another step (\(app.settings.shortcut.displayString))")
            item.image = NSImage(systemSymbolName: "plus.viewfinder", accessibilityDescription: String(localized: "Add Step"))
            item.action = #selector(addStep(_:))
            item.target = self
            return item
        case markupID:
            let item = NSToolbarItem(itemIdentifier: id)
            item.label = String(localized: "Mark Up")
            let names = [String(localized: "Blur Area")] + MarkKind.allCases.map(\.title)
            let symbols = ["eye.slash"] + MarkKind.allCases.map(\.symbol)
            let images = zip(symbols, names).map { NSImage(systemSymbolName: $0, accessibilityDescription: $1) ?? NSImage() }
            let control = NSSegmentedControl(images: images, trackingMode: .selectAny, target: self, action: #selector(markupControlChanged(_:)))
            for (i, name) in names.enumerated() { control.setToolTip(name, forSegment: i) }
            control.segmentStyle = .separated
            control.setAccessibilityLabel(String(localized: "Mark Up"))
            markupControl = control
            item.view = control
            return item
        case styleID:
            let item = NSToolbarItem(itemIdentifier: id)
            item.label = String(localized: "Look")
            let button = NSButton(title: Styles.name(guideDocument.guide.styleID), target: self, action: #selector(showStylePopover(_:)))
            button.bezelStyle = .toolbar
            button.setAccessibilityLabel(String(localized: "Pick a Look"))
            styleButton = button
            item.view = button
            return item
        case exportID:
            let item = NSMenuToolbarItem(itemIdentifier: id)
            item.label = String(localized: "Export")
            item.title = String(localized: "Export")
            item.image = NSImage(systemSymbolName: "square.and.arrow.up", accessibilityDescription: String(localized: "Export"))
            item.showsIndicator = true
            item.style = .prominent
            // PDF first: clicking the button exports a PDF; the arrow has the rest.
            item.target = self
            item.action = #selector(exportPDF(_:))
            item.toolTip = String(localized: "Export a PDF")
            let menu = NSMenu()
            menu.addItem(withTitle: String(localized: "PDF…"), action: #selector(exportPDF(_:)), keyEquivalent: "").target = self
            menu.addItem(withTitle: String(localized: "Share…"), action: #selector(shareGuide(_:)), keyEquivalent: "").target = self
            menu.addItem(withTitle: String(localized: "Show Saved PDF in Finder"), action: #selector(showSavedPDF(_:)), keyEquivalent: "").target = self
            menu.addItem(.separator())
            menu.addItem(withTitle: String(localized: "PowerPoint…"), action: #selector(exportPowerPoint(_:)), keyEquivalent: "").target = self
            item.menu = menu
            return item
        default:
            return nil
        }
    }

    @objc private func showStylePopover(_ sender: NSButton) {
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = NSHostingController(rootView: StylePopover(doc: guideDocument, app: app))
        popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
    }

    // MARK: Menu validation

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let hasStep = guideDocument.selectedStep != nil
        let idle = app.capture.phase == .idle || app.capture.phase == .recording
        switch item.action {
        case #selector(addStep(_:)): return idle
        case #selector(retakeScreenshot(_:)): return hasStep && idle
        case #selector(dictateCaptionAgain(_:)), #selector(useWhatISaid(_:)), #selector(cleanUpCaption(_:)),
             #selector(deleteStep(_:)):
            return hasStep
        case #selector(blurArea(_:)):
            item.state = ui.blurMode ? .on : .off
            return hasStep && ui.showPreview
        case #selector(chooseMarkTool(_:)):
            let kind = MarkKind.allCases[max(0, min(MarkKind.allCases.count - 1, item.tag - MenuTag.markBase))]
            item.state = ui.markTool == kind ? .on : .off
            return hasStep
        case #selector(removeMarkup(_:)):
            return !(guideDocument.selectedStep?.marks.isEmpty ?? true)
        case #selector(removeBlur(_:)):
            return !(guideDocument.selectedStep?.blurs.isEmpty ?? true)
        case #selector(moveStepUp(_:)): return (guideDocument.selectedIndex ?? 0) > 0
        case #selector(moveStepDown(_:)):
            guard let i = guideDocument.selectedIndex else { return false }
            return i < guideDocument.guide.steps.count - 1
        case #selector(exportPDF(_:)), #selector(exportPowerPoint(_:)), #selector(shareGuide(_:)), #selector(printGuide(_:)):
            return !guideDocument.guide.steps.isEmpty
        case #selector(chooseStyle(_:)):
            let id = StyleID.all[max(0, min(StyleID.all.count - 1, item.tag - MenuTag.styleBase))]
            item.state = guideDocument.guide.styleID == id ? .on : .off
            return true
        case #selector(chooseCaptions(_:)):
            let mode: CaptionMode = item.tag == MenuTag.captionsShort ? .short : .full
            item.state = guideDocument.guide.captionMode == mode ? .on : .off
            return true
        case #selector(showSavedPDF(_:)):
            return app.settings.autoSave && app.autoSaver.savedFile(for: guideDocument) != nil
        case #selector(chooseOrientation(_:)):
            item.state = app.settings.orientation == MenuTag.orientation(item.tag) ? .on : .off
            return true
        case #selector(choosePaperSize(_:)):
            let paper: PaperSize = item.tag == MenuTag.paperLetter ? .usLetter : .a4
            item.state = app.settings.paperSize == paper ? .on : .off
            return true
        case #selector(togglePreview(_:)):
            item.title = ui.showPreview ? String(localized: "Hide Preview") : String(localized: "Show Preview")
            return true
        case #selector(zoomInPreview(_:)), #selector(zoomOutPreview(_:)), #selector(actualSizePreview(_:)):
            return ui.showPreview
        default:
            return true
        }
    }

    // MARK: File

    @objc func renameGuide(_ sender: Any?) { ui.focusTitle = true }

    /// Check This Guide: step by step against the app as it is now.
    @objc func checkGuide(_ sender: Any?) { GuideChecker.start(app: app, doc: guideDocument) }

    @objc func duplicateGuide(_ sender: Any?) {
        if let copy = app.library.duplicate(guideDocument.id) { app.windows.openGuide(copy.id) }
    }

    @objc func deleteGuide(_ sender: Any?) {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = String(localized: "Delete “\(guideDocument.guide.displayTitle)”?")
        alert.informativeText = String(localized: "Its screenshots and captions will be deleted. Files you exported are kept.")
        alert.addButton(withTitle: String(localized: "Delete Guide"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.buttons.first?.hasDestructiveAction = true
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn, let self else { return }
            let id = self.guideDocument.id
            self.close()
            self.app.library.delete(id)
        }
    }

    @objc func exportPDF(_ sender: Any?) { export(.pdf) }
    @objc func exportPowerPoint(_ sender: Any?) { export(.powerPoint) }

    private func export(_ format: ExportFormat) {
        guard let window else { return }
        ExportPanel.run(for: guideDocument, app: app, format: format, window: window)
    }

    @objc func shareGuide(_ sender: Any?) {
        guard !guideDocument.guide.steps.isEmpty, let window else { return }
        do {
            let url = try ExportPanel.temporaryPDF(for: guideDocument, app: app)
            let picker = NSSharingServicePicker(items: [url])
            let anchor: NSView = (sender as? NSView) ?? window.contentView ?? NSView()
            picker.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
        } catch {
            NSAlert(error: error).beginSheetModal(for: window, completionHandler: nil)
        }
    }

    @objc func printGuide(_ sender: Any?) {
        guard !guideDocument.guide.steps.isEmpty, let window else { return }
        do {
            let data = try PDFExporter.data(app.exportInput(for: guideDocument), paper: app.settings.paperSize)
            guard let pdf = PDFDocument(data: data) else { return }
            let info = NSPrintInfo.shared.copy() as? NSPrintInfo ?? NSPrintInfo()
            info.paperSize = app.settings.paperSize.size
            info.orientation = app.landscape(for: guideDocument.guide) ? .landscape : .portrait
            if let op = pdf.printOperation(for: info, scalingMode: .pageScaleNone, autoRotate: true) {
                op.jobTitle = guideDocument.guide.displayTitle
                op.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
            }
        } catch {
            NSAlert(error: error).beginSheetModal(for: window, completionHandler: nil)
        }
    }

    // MARK: Step

    @objc func addStep(_ sender: Any?) { app.capture.addStep(to: guideDocument.id) }

    @objc func retakeScreenshot(_ sender: Any?) {
        guard let id = guideDocument.selectedStepID else { return }
        app.capture.retake(stepID: id, in: guideDocument.id)
    }

    @objc func dictateCaptionAgain(_ sender: Any?) { ui.dictateStepID = guideDocument.selectedStepID }

    @objc func useWhatISaid(_ sender: Any?) {
        if let id = guideDocument.selectedStepID { guideDocument.useWhatISaid(id) }
    }

    @objc func cleanUpCaption(_ sender: Any?) {
        if let id = guideDocument.selectedStepID { GuideActions.cleanUp(id, doc: guideDocument, app: app) }
    }

    @objc func blurArea(_ sender: Any?) {
        ui.blurMode.toggle()
        ui.selectedBlur = nil
        ensureStepSelected()
    }

    @objc func removeBlur(_ sender: Any?) {
        guard let id = guideDocument.selectedStepID else { return }
        guideDocument.removeBlur(at: ui.selectedBlur, from: id)
        ui.selectedBlur = nil
    }

    @objc func chooseMarkTool(_ sender: Any?) {
        guard let item = sender as? NSMenuItem else { return }
        let i = item.tag - MenuTag.markBase
        guard MarkKind.allCases.indices.contains(i) else { return }
        let kind = MarkKind.allCases[i]
        ui.markTool = ui.markTool == kind ? nil : kind
        ui.selectedMark = nil
        ensureStepSelected()
    }

    /// Removes the selected mark, or all of the step's markup when none is selected.
    @objc func removeMarkup(_ sender: Any?) {
        guard let id = guideDocument.selectedStepID else { return }
        guideDocument.removeMark(ui.selectedMark, from: id)
        ui.selectedMark = nil
    }

    @objc func moveStepUp(_ sender: Any?) { guideDocument.moveSelected(by: -1) }
    @objc func moveStepDown(_ sender: Any?) { guideDocument.moveSelected(by: 1) }
    @objc func deleteStep(_ sender: Any?) { guideDocument.deleteSelectedStep() }

    // MARK: Format

    @objc func chooseStyle(_ sender: Any?) {
        guard let item = sender as? NSMenuItem else { return }
        let i = item.tag - MenuTag.styleBase
        guard StyleID.all.indices.contains(i) else { return }
        guideDocument.setStyle(StyleID.all[i])
    }

    @objc func chooseCaptions(_ sender: Any?) {
        guard let item = sender as? NSMenuItem else { return }
        guideDocument.setCaptionMode(item.tag == MenuTag.captionsShort ? .short : .full)
    }

    @objc func choosePaperSize(_ sender: Any?) {
        guard let item = sender as? NSMenuItem else { return }
        app.settings.paperSize = item.tag == MenuTag.paperLetter ? .usLetter : .a4
    }

    @objc func showSavedPDF(_ sender: Any?) {
        guard let url = app.autoSaver.savedFile(for: guideDocument), let folder = app.autoSaver.folder else { return }
        let ok = folder.startAccessingSecurityScopedResource()
        NSWorkspace.shared.activateFileViewerSelecting([url])
        if ok { folder.stopAccessingSecurityScopedResource() }
    }

    @objc func chooseOrientation(_ sender: Any?) {
        guard let item = sender as? NSMenuItem else { return }
        app.settings.orientation = MenuTag.orientation(item.tag)
    }

    // MARK: View

    @objc func togglePreview(_ sender: Any?) { ui.showPreview.toggle() }
    @objc func zoomInPreview(_ sender: Any?) { ui.zoom = min(ui.zoom * 1.25, 3) }
    @objc func zoomOutPreview(_ sender: Any?) { ui.zoom = max(ui.zoom / 1.25, 0.4) }
    @objc func actualSizePreview(_ sender: Any?) { ui.zoom = 1 }
}

/// The style popover: every style in a 4-column grid, the Captions control and the page orientation.
struct StylePopover: View {
    @Bindable var doc: GuideDocument
    let app: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            LookPicker(doc: doc, app: app)
            TypeAndColourRow(doc: doc, app: app)
            Picker(String(localized: "Captions"), selection: Binding(get: { doc.guide.captionMode }, set: { doc.setCaptionMode($0) })) {
                Text("Short steps").tag(CaptionMode.short)
                Text("Full sentences").tag(CaptionMode.full)
            }
            .pickerStyle(.segmented)
            Picker(String(localized: "Pages"), selection: Binding(get: { app.settings.orientation }, set: { app.settings.orientation = $0 })) {
                Text("Automatic").tag(PageOrientation.automatic)
                Text("Portrait").tag(PageOrientation.portrait)
                Text("Landscape").tag(PageOrientation.landscape)
            }
            .pickerStyle(.segmented)
        }
        .padding(16)
    }
}

/// One font and one colour for the whole guide. Title, steps, bullets and notes take the font together;
/// step numbers and accents take the colour. Shown wherever a look is chosen.
struct TypeAndColourRow: View {
    @Bindable var doc: GuideDocument
    let app: AppModel

    /// The bundled families, then the Mac's own that read well in a guide.
    private static let offered: [FontFamily] = {
        let installed = Set(NSFontManager.shared.availableFontFamilies)
        return FontFamily.allCases + FontFamily.curated.filter { installed.contains($0.rawValue) }
    }()
    private static let installed: [String] = NSFontManager.shared.availableFontFamilies.filter { !$0.hasPrefix(".") }.sorted()

    private var colour: Binding<Color> {
        Binding(get: {
            Color(cgColor: Styles.resolved(for: doc.guide, brand: app.settings.brand).badgeFill.cgColor)
        }, set: { new in
            guard let rgb = NSColor(new).usingColorSpace(.sRGB) else { return }
            doc.setAccent(RGBA(r: rgb.redComponent, g: rgb.greenComponent, b: rgb.blueComponent).hex)
        })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            fontAndColour
            HStack(spacing: 14) {
                Text("Show").foregroundStyle(.secondary)
                Toggle(String(localized: "Step count"), isOn: Binding(get: { doc.guide.showsStepCount ?? true }, set: { doc.setShowsStepCount($0) }))
                Toggle(String(localized: "Date"), isOn: Binding(get: { doc.guide.showsDate ?? true }, set: { doc.setShowsDate($0) }))
            }
            .toggleStyle(.checkbox)
        }
    }

    private var fontAndColour: some View {
        HStack(spacing: 10) {
            Text("Font").foregroundStyle(.secondary)
            Menu {
                Button(String(localized: "The Look’s Own")) { doc.setFont(nil) }
                Divider()
                ForEach(Self.offered) { family in
                    Button(family.displayName) { doc.setFont(family.rawValue) }
                }
                Divider()
                Menu(String(localized: "More Fonts")) {
                    ForEach(Self.installed, id: \.self) { name in
                        Button(name) { doc.setFont(name) }
                    }
                }
            } label: {
                Text(doc.guide.font.map { FontFamily(rawValue: $0).displayName } ?? String(localized: "The Look’s Own"))
            }
            .fixedSize()
            .accessibilityLabel(String(localized: "Font"))
            Text("Colour").foregroundStyle(.secondary).padding(.leading, 8)
            ColorPicker(String(localized: "Colour"), selection: colour, supportsOpacity: false)
                .labelsHidden()
            if doc.guide.font != nil || doc.guide.accent != nil {
                Button(String(localized: "Reset")) {
                    doc.setFont(nil)
                    doc.setAccent(nil)
                }
                .controlSize(.small)
            }
        }
    }
}

/// Two choices, made separately: the look (colour and type) and the layout (how the steps are arranged).
struct LookPicker: View {
    @Bindable var doc: GuideDocument
    let app: AppModel
    /// The first page in each look, drawn away from the main thread.
    @State private var thumbnails: [String: CGImage] = [:]

    private var thumbnailKey: PreviewKey {
        PreviewKey(updated: doc.guide.updatedAt, styleID: doc.guide.styleID, captionMode: doc.guide.captionMode,
                   paper: app.settings.paperSize, landscape: false, footer: app.footer(),
                   brand: "\(app.settings.brandAccentHex)|\(app.settings.brandFont.rawValue)|\(app.settings.brandFooter)",
                   logoVersion: app.settings.logoVersion, imageVersion: doc.imageVersion)
    }

    /// Draws all eight thumbnails in one go, off the main thread. They used to be drawn inside the view,
    /// eight full layouts and full-size screenshots at a time, every time anything about the guide changed:
    /// that was the pause when Pick a Look opened, and the drag on every letter typed into the title.
    private func drawThumbnails() async {
        // A burst of changes (typing the title) draws once.
        if !thumbnails.isEmpty {
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
        }
        let guide = doc.guide
        let images = doc.imagesByIndex()
        let brand = app.settings.brand
        let footer = app.footer()
        let paper = app.settings.paperSize
        let drawn = await Task.detached(priority: .userInitiated) {
            StyleThumbnails.draw(guide: guide, images: images, brand: brand, footer: footer, paper: paper)
        }.value
        guard !Task.isCancelled else { return }
        thumbnails = drawn
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(126), spacing: 10), count: 4), spacing: 12) {
                ForEach(StyleID.looks, id: \.self) { id in
                    let on = Styles.lookID(for: doc.guide) == id
                    Button {
                        withAnimation(Feel.spring) { doc.setStyle(id) }
                    } label: {
                        VStack(spacing: 6) {
                            StyleThumbnail(image: thumbnails[id])
                                .frame(width: 116, height: 150)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                .overlay(RoundedRectangle(cornerRadius: 8)
                                    .strokeBorder(on ? Color.accentColor : Color(nsColor: .separatorColor), lineWidth: on ? 3 : 1))
                                .shadow(color: .black.opacity(on ? 0.22 : 0.08), radius: on ? 10 : 3, y: on ? 5 : 1)
                            Text(Styles.name(id)).fontWeight(on ? .semibold : .regular)
                        }
                    }
                    .buttonStyle(SoftButtonStyle())
                    .accessibilityLabel(Styles.name(id))
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            HStack(spacing: 8) {
                ForEach(GuideLayout.allCases, id: \.self) { layout in
                    let on = Styles.layout(for: doc.guide) == layout
                    Button {
                        withAnimation(Feel.spring) { doc.setLayout(layout) }
                    } label: {
                        VStack(spacing: 6) {
                            LayoutGlyph(layout: layout)
                                .foregroundStyle(on ? Color.accentColor : Color.secondary)
                                .frame(width: 44, height: 36)
                                .frame(width: 80, height: 54)
                                .glassEffect(on ? .regular.tint(.accentColor.opacity(0.35)) : .regular, in: RoundedRectangle(cornerRadius: 12))
                                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.accentColor, lineWidth: on ? 2 : 0))
                            Text(layout.displayName)
                                .font(.caption)
                                .fontWeight(on ? .semibold : .regular)
                                .lineLimit(1)
                        }
                        .frame(width: 80)
                    }
                    .buttonStyle(SoftButtonStyle())
                    .accessibilityLabel(String(localized: "\(layout.displayName) layout"))
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
        .task(id: thumbnailKey) { await drawThumbnails() }
    }
}

/// A small drawing of a layout: where the pictures and the words go.
struct LayoutGlyph: View {
    let layout: GuideLayout

    var body: some View {
        Canvas { ctx, size in
            let w = size.width, h = size.height
            func block(_ x: CGFloat, _ y: CGFloat, _ bw: CGFloat, _ bh: CGFloat) {
                ctx.fill(Path(roundedRect: CGRect(x: x * w, y: y * h, width: bw * w, height: bh * h), cornerRadius: 2),
                         with: .foreground)
            }
            func line(_ x: CGFloat, _ y: CGFloat, _ lw: CGFloat) {
                ctx.fill(Path(roundedRect: CGRect(x: x * w, y: y * h, width: lw * w, height: max(2, 0.07 * h)), cornerRadius: 1),
                         with: .foreground)
            }
            ctx.opacity = 0.9
            switch layout {
            case .auto:
                // A wide shot full width, a tall one beside its words.
                block(0, 0, 1, 0.34); line(0, 0.42, 0.6)
                line(0, 0.62, 0.42); line(0, 0.78, 0.34); block(0.56, 0.58, 0.44, 0.42)
            case .stack:
                line(0, 0, 0.6); block(0, 0.14, 1, 0.3); line(0, 0.56, 0.6); block(0, 0.7, 1, 0.3)
            case .checklist:
                for i in 0..<3 {
                    let y = CGFloat(i) * 0.36
                    ctx.stroke(Path(roundedRect: CGRect(x: 0, y: y * h + 1, width: 0.2 * w, height: 0.2 * w), cornerRadius: 2),
                               with: .foreground, lineWidth: 1.5)
                    line(0.32, y + 0.04, 0.68); line(0.32, y + 0.17, 0.44)
                }
            case .cheatSheet:
                for (x, y) in [(0.0, 0.0), (0.54, 0.0), (0.0, 0.54), (0.54, 0.54)] as [(CGFloat, CGFloat)] {
                    block(x, y, 0.46, 0.3); line(x, y + 0.36, 0.34)
                }
            case .handbook:
                for y in [0.0, 0.54] as [CGFloat] {
                    line(0, y + 0.04, 0.4); line(0, y + 0.2, 0.32); block(0.5, y, 0.5, 0.42)
                }
            case .bigType:
                block(0, 0, 1, 0.6); line(0.1, 0.72, 0.8); line(0.25, 0.9, 0.5)
            }
        }
        .accessibilityHidden(true)
    }
}

struct StyleThumbnail: View {
    let image: CGImage?

    var body: some View {
        if let image {
            Image(decorative: image, scale: 0.5).resizable().aspectRatio(contentMode: .fit)
        } else {
            Rectangle().fill(.background)
        }
    }
}

/// The guide's first page in every look, as small pictures.
nonisolated enum StyleThumbnails {
    static func draw(guide: Guide, images: [Int: CGImage], brand: Brand, footer: String, paper: PaperSize) -> [String: CGImage] {
        // One small copy of each screenshot, blurs burned in, shared by all eight thumbnails.
        var base = guide
        var small: [Int: CGImage] = [:]
        for (i, image) in images where base.steps.indices.contains(i) {
            let step = base.steps[i]
            small[i] = ImageProcessing.exportImage(image, blurs: step.blurs, placed: CGSize(width: 320, height: 320), style: step.blurStyle ?? .soft)
            base.steps[i].blurs = []
        }
        let logoImage = brand.logoPNG.flatMap { ImageProcessing.load($0) }
        var out: [String: CGImage] = [:]
        for id in StyleID.looks {
            // The look, arranged the way the guide is arranged now.
            var g = base
            if GuideLayout.legacy(styleID: id) == nil {
                if g.layout == nil { g.layout = Styles.layout(for: g).rawValue }
                g.styleID = id
            } else {
                g.styleID = id
                g.layout = nil
            }
            let style = Styles.resolved(for: g, brand: brand)
            let input = ExportInput(guide: g, images: small, style: style, footer: footer, logo: style.showsLogo ? logoImage : nil)
            guard let page = LayoutEngine.pages(for: g, paper: paper, options: input.layoutOptions).first,
                  let image = PageImage.render(page, scale: 0.5, image: { input.exportImage($0) }, logo: input.logo) else { continue }
            out[id] = image
        }
        return out
    }
}
