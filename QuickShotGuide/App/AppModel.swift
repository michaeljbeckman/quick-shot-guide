import AppKit
import Observation
import QuickShotGuideKit

/// The app's shared state.
@Observable
final class AppModel {
    @ObservationIgnored nonisolated(unsafe) static var shared: AppModel!

    let settings: AppSettings
    let library: GuideLibrary
    let dictation = DictationService()
    @ObservationIgnored private(set) var windows: WindowManager!
    @ObservationIgnored private(set) var capture: CaptureCoordinator!
    @ObservationIgnored private(set) var autoSaver: AutoSaver!
    @ObservationIgnored private(set) var agentLink: AgentLink!
    @ObservationIgnored var statusItem: StatusItemController?
    @ObservationIgnored private var hotKey: HotKey?
    @ObservationIgnored private var recordKey: HotKey?
    @ObservationIgnored private var markupKey: HotKey?
    /// The last capture's time from release to saved image, for the self-test.
    var lastCaptureMilliseconds = 0

    init(store: GuideStore, settings: AppSettings = AppSettings()) {
        self.settings = settings
        self.library = GuideLibrary(store: store)
        self.windows = WindowManager(app: self)
        self.capture = CaptureCoordinator(app: self)
        self.autoSaver = AutoSaver(app: self)
        self.agentLink = AgentLink(app: self)
        Typography.registerFonts()
    }

    #if DEBUG
    private var designPreview: NSPanel?
    #endif

    func startUI() {
        statusItem = StatusItemController(app: self)
        registerShortcut()
        // No screen content is listed at launch. Listing it is what makes macOS show its own check ("…is
        // requesting to bypass the system private window picker…"), and that belongs to the moment the person
        // starts a capture, not to opening the app. The first screenshot fetches the list itself.
        // And the step card's parts built once, out of sight, a moment after launch: the first card of the
        // day would otherwise pay for it at the very moment the first screenshot is taken.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self, self.capture.phase == .idle else { return }
            StepCardPanel.warmUp()
        }
        #if DEBUG
        showDesignPreviewIfAsked()
        #endif
        if !settings.hasSeenWelcome {
            windows.showWelcome()
        }
    }

    #if DEBUG
    /// Debug builds only, for design screenshots: `-QuickShotGuideAppearance light|dark`, `-QuickShotGuideShowPanel YES`
    /// (opens the menu bar panel) and `-QuickShotGuideShowCapsule YES` (shows the Record capsule with sample words;
    /// nothing is recorded and the microphone stays off).
    private func showDesignPreviewIfAsked() {
        let d = UserDefaults.standard
        if let a = d.string(forKey: "QuickShotGuideAppearance") { NSApp.appearance = NSAppearance(named: a == "dark" ? .darkAqua : .aqua) }
        if d.bool(forKey: "QuickShotGuideShowPanel") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.statusItem?.showPanel() }
        }
        // `-QuickShotGuideSampleGuides 5` puts that many sample guides in an empty library (screen checks only).
        let samples = d.integer(forKey: "QuickShotGuideSampleGuides")
        if samples > 0, library.guides.isEmpty {
            let apps = ["Safari", "Mail", "Safari", "Numbers", "Claude", "Mail"]
            for i in 0..<samples {
                guard var g = try? FixtureFactory.install(into: library.store, stepCount: 3 + i) else { continue }
                g.appName = apps[i % apps.count]
                try? library.store.save(g)
            }
            library.refresh()
        }
        // `-QuickShotGuideShow library|guide|look|settings` opens that window.
        if let what = d.string(forKey: "QuickShotGuideShow") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                guard let self else { return }
                let first = self.library.guides.first?.id
                switch what {
                case "library": self.windows.showAllGuides()
                case "guide": if let first { self.windows.openGuide(first) }
                case "look": if let first { self.windows.showLook(first) }
                case "settings": self.windows.showSettings()
                default: break
                }
            }
        }
        if d.bool(forKey: "QuickShotGuideShowCapsule") {
            let session = AutoCaptureSession(dictation: dictation, locale: .current, startingSteps: 2)
            session.testPending = "Open the issues tab."
            let panel = AutoCapturePanel(session: session) {}
            panel.orderFrontRegardless()
            designPreview = panel
        }
    }
    #endif

    @discardableResult
    func registerShortcut() -> Bool {
        if hotKey == nil {
            hotKey = HotKey(id: 1) { [weak self] in self?.capture.newGuideOrAddStep() }
        }
        if recordKey == nil {
            recordKey = HotKey(id: 2) { [weak self] in self?.capture.toggleRecord() }
            recordKey?.register(.record)
        }
        if markupKey == nil {
            markupKey = HotKey(id: 3) { [weak self] in self?.capture.toggleMarkupOnly() }
        }
        markupKey?.register(settings.markupOnlyShortcut)
        let ok = hotKey?.register(settings.shortcut) ?? false
        statusItem?.update()
        return ok
    }

    /// The look for exports and the preview, with the footer rule applied.
    func style(for guide: Guide) -> StyleDefinition {
        Styles.resolved(for: guide, brand: settings.brand)
    }

    func footer() -> String {
        settings.brand.footerText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func logoImage(for style: StyleDefinition) -> CGImage? {
        guard style.showsLogo, let data = settings.logoPNG else { return nil }
        return ImageProcessing.load(data)
    }

    func exportInput(for doc: GuideDocument) -> ExportInput {
        let style = style(for: doc.guide)
        var input = ExportInput(guide: doc.guide, images: doc.imagesByIndex(), style: style, footer: footer(), logo: logoImage(for: style))
        input.landscape = landscape(for: doc.guide)
        return input
    }

    /// Whether this guide's pages face sideways, by the chosen orientation (Automatic looks at its pictures).
    func landscape(for guide: Guide) -> Bool { settings.orientation.isLandscape(for: guide) }
}
