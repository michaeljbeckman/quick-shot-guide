import AppKit
import SwiftUI
import UniformTypeIdentifiers
import QuickShotGuideKit

/// More Settings: the choices few people change, one sentence each. Cut Nov 29, 2026 (kept at their
/// defaults): Markup Only shortcut, Keep in Dock, New guides use (in Settings), After exporting, After each
/// step, Snap, Mark colour, markup tools over new screenshots, the pointer in screenshots; and the copies of
/// what Settings already has (login, listening, blur, the PDF folder, the Agent pane → Use with Claude).
final class SettingsTabController: NSTabViewController {
    init(app: AppModel) {
        super.init(nibName: nil, bundle: nil)
        tabStyle = .toolbar
        add(GeneralPane(app: app), title: String(localized: "General"), symbol: "gearshape")
        add(CapturePane(app: app), title: String(localized: "Capture"), symbol: "camera.viewfinder")
        add(BrandPane(app: app), title: String(localized: "Brand"), symbol: "paintbrush")
    }

    required init?(coder: NSCoder) { nil }

    private func add<V: View>(_ view: V, title: String, symbol: String) {
        let host = NSHostingController(rootView: view.frame(width: 480))
        host.sizingOptions = [.preferredContentSize]
        host.title = title   // the window title follows the selected pane
        let item = NSTabViewItem(viewController: host)
        item.label = title
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        addTabViewItem(item)
    }
}

struct GeneralPane: View {
    @Bindable var settings: AppSettings
    let app: AppModel
    @State private var shortcutTaken = false

    init(app: AppModel) {
        self.app = app
        self.settings = app.settings
    }

    var body: some View {
        Form {
            LabeledContent(String(localized: "New Guide shortcut")) {
                VStack(alignment: .trailing, spacing: 4) {
                    ShortcutRecorder(shortcut: $settings.shortcut)
                        .frame(width: 140, height: 24)
                        .onChange(of: settings.shortcut) { _, _ in
                            shortcutTaken = !app.registerShortcut()
                            NSApp.mainMenu = MainMenu.build(shortcut: settings.shortcut,
                                                            openRecentDelegate: NSApp.delegate as? NSMenuDelegate ?? AppDelegate())
                        }
                    if shortcutTaken {
                        Text("macOS didn’t accept that shortcut. Try another.").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            note("Captures one part of the screen as a step, from any app.")
            Picker(String(localized: "Captions"), selection: $settings.captionMode) {
                Text("Short steps").tag(CaptionMode.short)
                Text("Full sentences").tag(CaptionMode.full)
            }
            note("Short steps are one instruction each; full sentences keep tips and details.")
            Picker(String(localized: "Paper size"), selection: $settings.paperSize) {
                ForEach(PaperSize.allCases, id: \.self) { Text($0.displayName).tag($0) }
            }
            note("The page size of PDFs you export.")
            Picker(String(localized: "Pages"), selection: $settings.orientation) {
                Text("Automatic").tag(PageOrientation.automatic)
                Text("Portrait").tag(PageOrientation.portrait)
                Text("Landscape").tag(PageOrientation.landscape)
            }
            .pickerStyle(.segmented)
            note("Automatic turns pages sideways when most pictures are wide.")
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct CapturePane: View {
    @Bindable var settings: AppSettings
    /// Stored where the microphone reads it each time it opens; shown as stored.
    @AppStorage(Microphone.reduceBackgroundSoundKey) private var reduceBackgroundSound = false
    @State private var locales: [Locale] = []
    private let cleanupReason = CaptionCleaner.unavailableReason

    init(app: AppModel) {
        self.settings = app.settings
    }

    var body: some View {
        Form {
            Toggle(String(localized: "Follow markup I say out loud"), isOn: $settings.spokenMarkup)
            note("Say “circle Save in red” or “blur the email” while you describe a step.")
            Picker(String(localized: "Mark what each step names"), selection: $settings.autoMark) {
                Text("Nothing").tag(AutoMark.off)
                Text("Box").tag(AutoMark.box)
                Text("Circle").tag(AutoMark.circle)
                Text("Highlight").tag(AutoMark.highlight)
                Text("Click Marker").tag(AutoMark.click)
                Text("Number").tag(AutoMark.number)
            }
            note("Say “Click Refund” and Refund is marked, when Quick Shot Guide finds it on screen.")
            Toggle(String(localized: "Reduce background sound"), isOn: $reduceBackgroundSound)
            note("Quiets steady noise and your Mac’s own sound. Off if your microphone goes silent with it.")
            Toggle(String(localized: "Clean up captions with Apple Intelligence"),
                   isOn: Binding(get: { cleanupReason == nil && settings.cleanupEnabled }, set: { settings.cleanupEnabled = $0 }))
                .disabled(cleanupReason != nil)
            note(cleanupReason ?? String(localized: "Turns what you said into one clear instruction, on this Mac."))
            Picker(String(localized: "Dictation language"), selection: $settings.dictationLanguage) {
                Text("Same as this Mac").tag("")
                ForEach(locales, id: \.identifier) { l in
                    Text(Locale.current.localizedString(forIdentifier: l.identifier) ?? l.identifier).tag(l.identifier)
                }
            }
            note("The language you speak while recording.")
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
        .task {
            let all = await SpeechLocales.supported()
            locales = all.sorted { ($0.localizedName) < ($1.localizedName) }
        }
    }
}

enum SpeechLocales {
    static func supported() async -> [Locale] {
        await DictationServiceLocales.list()
    }
}

extension Locale {
    var localizedName: String { Locale.current.localizedString(forIdentifier: identifier) ?? identifier }
}

struct BrandPane: View {
    @Bindable var settings: AppSettings
    let app: AppModel
    @State private var color: Color

    init(app: AppModel) {
        self.app = app
        self.settings = app.settings
        let rgba = RGBA(hex: app.settings.brandAccentHex)
        _color = State(initialValue: Color(red: rgba.r, green: rgba.g, blue: rgba.b))
    }

    var body: some View {
        Form {
            Group {
                LabeledContent(String(localized: "Logo")) {
                    HStack {
                        if let data = settings.logoPNG, let image = NSImage(data: data) {
                            Image(nsImage: image).resizable().aspectRatio(contentMode: .fit).frame(maxWidth: 120, maxHeight: 40)
                            Button(String(localized: "Remove")) { settings.removeLogo() }
                        }
                        Button(String(localized: "Choose…")) { chooseLogo() }
                    }
                    .dropDestination(for: URL.self) { urls, _ in
                        guard let url = urls.first else { return false }
                        return (try? settings.setLogo(from: url)) != nil
                    }
                }
                ColorPicker(String(localized: "Accent colour"), selection: $color, supportsOpacity: false)
                    .onChange(of: color) { _, c in
                        if let rgb = NSColor(c).usingColorSpace(.sRGB) {
                            settings.brandAccentHex = RGBA(r: rgb.redComponent, g: rgb.greenComponent, b: rgb.blueComponent).hex
                        }
                    }
                Picker(String(localized: "Font"), selection: $settings.brandFont) {
                    ForEach(FontFamily.allCases) { Text($0.displayName).tag($0) }
                }
                TextField(String(localized: "Footer text"), text: $settings.brandFooter, prompt: Text("Shown at the bottom of each page"))
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func chooseLogo() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .heic, .tiff]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try settings.setLogo(from: url)
        } catch {
            NSAlert(error: error).runModal()
        }
    }
}

/// Click, then press the new shortcut. Esc cancels; Delete restores the default.
struct ShortcutRecorder: NSViewRepresentable {
    @Binding var shortcut: Shortcut

    func makeNSView(context: Context) -> RecorderButton {
        let b = RecorderButton()
        b.onChange = { shortcut = $0 }
        b.shortcut = shortcut
        return b
    }

    func updateNSView(_ view: RecorderButton, context: Context) {
        view.shortcut = shortcut
    }
}

final class RecorderButton: NSButton {
    var onChange: ((Shortcut) -> Void)?
    var shortcut: Shortcut = .standard { didSet { updateTitle() } }
    private var recording = false { didSet { updateTitle() } }

    init() {
        super.init(frame: .zero)
        bezelStyle = .push
        target = self
        action = #selector(startRecording)
        setAccessibilityLabel(String(localized: "New Guide shortcut"))
        updateTitle()
    }

    required init?(coder: NSCoder) { nil }

    override var acceptsFirstResponder: Bool { true }

    private func updateTitle() {
        title = recording ? String(localized: "Type Shortcut") : shortcut.displayString
        setAccessibilityValue(shortcut.displayString)
    }

    @objc private func startRecording() {
        recording = true
        window?.makeFirstResponder(self)
    }

    override func resignFirstResponder() -> Bool {
        recording = false
        return super.resignFirstResponder()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard recording else { return super.performKeyEquivalent(with: event) }
        keyDown(with: event)
        return true
    }

    override func keyDown(with event: NSEvent) {
        guard recording else { super.keyDown(with: event); return }
        if event.keyCode == 53 { recording = false; return }                         // Esc
        if event.keyCode == 51 || event.keyCode == 117 {                              // Delete
            recording = false
            onChange?(.standard)
            return
        }
        if let s = Shortcut(event: event) {
            recording = false
            onChange?(s)
        } else {
            NSSound.beep()
        }
    }
}


/// "Save a PDF of every guide automatically", with the folder and a way to change it.
struct AutoSaveRow: View {
    @Bindable var settings: AppSettings
    let app: AppModel
    @State private var folderName = ""

    var body: some View {
        Toggle(String(localized: "Save a PDF of every guide automatically"), isOn: Binding(
            get: { settings.autoSave },
            set: { on in
                if on && app.autoSaver.folder == nil && !app.autoSaver.chooseFolder() { return }
                settings.autoSave = on
                refresh()
            }))
        if settings.autoSave {
            LabeledContent(String(localized: "Folder")) {
                HStack {
                    Text(folderName).lineLimit(1).truncationMode(.middle)
                    Button(String(localized: "Change…")) { if app.autoSaver.chooseFolder() { refresh() } }
                    Button(String(localized: "Show in Finder")) {
                        if let f = app.autoSaver.folder {
                            let ok = f.startAccessingSecurityScopedResource()
                            NSWorkspace.shared.activateFileViewerSelecting([f])
                            if ok { f.stopAccessingSecurityScopedResource() }
                        }
                    }
                }
            }
            .onAppear(perform: refresh)
        }
    }

    private func refresh() {
        folderName = app.autoSaver.folder.map { FileManager.default.displayName(atPath: $0.path) } ?? String(localized: "None")
    }
}

/// "Your agent": the skills folder Quick Shot Guide keeps in step, and a switch for each guide.
struct AgentPane: View {
    @Bindable var settings: AppSettings
    let app: AppModel
    @State private var folderName = ""

    init(app: AppModel) {
        self.app = app
        self.settings = app.settings
    }

    var body: some View {
        Form {
            Section {
                LabeledContent(String(localized: "Skills folder")) {
                    HStack {
                        Text(folderName).lineLimit(1).truncationMode(.middle)
                        Button(settings.agentBookmark == nil ? String(localized: "Choose…") : String(localized: "Change…")) {
                            if app.agentLink.chooseFolder() { refresh() }
                        }
                        if settings.agentBookmark != nil {
                            Button(String(localized: "Disconnect")) {
                                Task {
                                    await app.agentLink.disconnect()
                                    refresh()
                                }
                            }
                        }
                    }
                }
            } footer: {
                Text("Connect your agent once. Each guide you switch on is kept in this folder as a skill it can follow, and updated when you change the guide. Quick Shot Guide only changes folders it made.")
            }
            Section(String(localized: "Guides your agent can use")) {
                if app.library.guides.isEmpty {
                    Text("No guides yet").foregroundStyle(.secondary)
                }
                ForEach(app.library.guides) { guide in
                    Toggle(guide.displayTitle, isOn: Binding(
                        get: { settings.agentGuideIDs.contains(guide.id.uuidString) },
                        set: { on in
                            _ = app.agentLink.setShared(on, guide)
                            refresh()
                        }))
                }
            }
        }
        .formStyle(.grouped)
        .frame(height: 420)
        .onAppear(perform: refresh)
    }

    private func refresh() {
        folderName = app.agentLink.folder.map { FileManager.default.displayName(atPath: $0.path) } ?? String(localized: "None")
    }
}


/// One sentence under a setting.
@MainActor
func note(_ text: String) -> some View {
    Text(text).font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
}
