import AppKit
import SwiftUI
import QuickShotGuideKit

/// Opens Quick Shot Guide's windows and switches between menu-bar-only and a regular app:
/// a Dock icon and the full menu bar while any window is open, neither when none is.
final class WindowManager: NSObject, NSWindowDelegate {
    private unowned let app: AppModel
    private var guideControllers: [UUID: GuideWindowController] = [:]
    private var allGuides: NSWindow?
    private var settings: NSWindow?
    private var moreSettings: NSWindow?
    /// Guides whose title Quick Shot Guide suggested (nothing was said): Pick a Look asks about it once.
    var titleToConfirm: Set<UUID> = []
    private var welcome: NSWindow?
    private var lookWindows: [UUID: NSWindow] = [:]

    init(app: AppModel) {
        self.app = app
        super.init()
    }

    // MARK: Guide windows

    func openGuide(_ id: UUID, selectTitle: Bool = false) {
        if let existing = guideControllers[id] {
            existing.window?.collectionBehavior.insert(.moveToActiveSpace)   // see show(_:)
            existing.showWindow(nil)
            existing.window?.makeKeyAndOrderFront(nil)
            if selectTitle { existing.ui.focusTitle = true }
            activate()
            return
        }
        guard let doc = app.library.document(for: id) else { return }
        let controller = GuideWindowController(document: doc, app: app)
        controller.window?.delegate = self
        guideControllers[id] = controller
        controller.showWindow(nil)
        controller.window?.orderFrontRegardless()
        if selectTitle { controller.ui.focusTitle = true }
        activate()
    }

    func closeGuideWindow(_ id: UUID) {
        guideControllers[id]?.close()
    }

    var openGuideIDs: [UUID] { Array(guideControllers.keys) }

    func guideController(for window: NSWindow?) -> GuideWindowController? {
        guideControllers.values.first { $0.window === window }
    }

    var keyGuideController: GuideWindowController? {
        guideController(for: NSApp.keyWindow) ?? guideController(for: NSApp.mainWindow)
    }

    // MARK: Pick a Look

    /// Where a walk ends: the guide as a page, the looks beside it, and Save.
    func showLook(_ id: UUID) {
        if let existing = lookWindows[id] { show(existing); return }
        guard let doc = app.library.document(for: id) else { return }
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1180, height: 830),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        let model = LookModel()
        let view = LookView(doc: doc, app: app, model: model,
            onEdit: { [weak self, weak window] in
                self?.openGuide(id)
                window?.close()
            },
            onAddMore: { [weak self, weak window] in
                window?.close()
                self?.app.capture.addStep(to: id)
            },
            onNewGuide: { [weak self, weak window] in
                window?.close()
                self?.app.capture.newGuideOrAddStep()
            },
            onMoreFormats: { [weak self, weak window] in
                guard let self, let window else { return }
                ExportPanel.run(for: doc, app: self.app, format: .powerPoint, window: window)
            })
        window.contentViewController = NSHostingController(rootView: view)
        window.title = String(localized: "Pick a Look")
        window.setContentSize(CGSize(width: 1180, height: 830))
        window.contentMinSize = CGSize(width: 1040, height: 640)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        lookWindows[id] = window
        show(window)
    }

    // MARK: Other windows

    func showAllGuides() {
        if allGuides == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: AllGuidesView(app: app)))
            w.title = String(localized: "Your Guides")
            w.styleMask.insert(.fullSizeContentView)
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.setContentSize(CGSize(width: 1080, height: 720))
            w.setFrameAutosaveName("AllGuides")
            w.isReleasedWhenClosed = false
            w.delegate = self
            allGuides = w
        }
        show(allGuides)
    }

    /// Settings: one page of the few that matter, in Quick Shot Guide's own look.
    func showSettings() {
        if settings == nil {
            let host = NSHostingController(rootView: SimpleSettingsView(app: app))
            host.sizingOptions = [.preferredContentSize]
            let w = NSWindow(contentViewController: host)
            w.title = String(localized: "Settings")
            w.styleMask = [.titled, .closable, .fullSizeContentView]
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.center()
            settings = w
        }
        show(settings)
    }

    /// Everything else, as before: the four panes.
    func showMoreSettings() {
        if moreSettings == nil {
            let w = NSWindow(contentViewController: SettingsTabController(app: app))
            w.title = String(localized: "More Settings")
            w.styleMask = [.titled, .closable, .fullSizeContentView]
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.toolbarStyle = .preference
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.center()
            moreSettings = w
        }
        show(moreSettings)
    }

    func showWelcome() {
        if welcome == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: WelcomeView(app: app)))
            w.title = String(localized: "Welcome to Quick Shot Guide")
            w.styleMask = [.titled, .closable, .fullSizeContentView]
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.center()
            welcome = w
        }
        app.settings.hasSeenWelcome = true   // shown once; Help > Show Welcome… brings it back
        show(welcome)
    }

    func closeWelcome() {
        welcome?.close()
    }

    private func show(_ window: NSWindow?) {
        guard let window else { return }
        // A window Quick Shot Guide reuses (the library, Settings, Welcome) keeps the Space it was first shown on.
        // Shown again from another Space, it flashed and stayed behind on its old one (seen with File › All
        // Guides, Nov 28, 2026). It comes to the Space the person is on instead.
        window.collectionBehavior.insert(.moveToActiveSpace)
        window.makeKeyAndOrderFront(nil)
        activate()
    }

    // MARK: Activation policy

    private func activate() {
        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
        }
        // Bring the window in front of whatever app the guide was being made in.
        // Right after the policy switch a plain activate() is often ignored, so order the
        // windows front directly and activate again a moment later.
        for w in NSApp.windows where w.isVisible && !(w is NSPanel) {
            // Lift the window above other apps' windows for a moment; macOS keeps it in
            // front when the level drops back, even if activation is refused.
            w.level = .floating
            w.orderFrontRegardless()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak w] in
                w?.level = .normal
                w?.orderFrontRegardless()
                w?.makeKey()
            }
        }
        NSApp.activate()
        // Asking the system to open Quick Shot Guide again is the activation it always honours,
        // even when another app (the one being documented) is in front.
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: config) { _, _ in }
    }

    /// Edit > Undo and Redo in a guide window act on that guide.
    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? {
        guideController(for: window)?.undo
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        if let controller = guideController(for: window) {
            let id = controller.guideDocument.id
            controller.guideDocument.removeUnusedImages()
            guideControllers[id] = nil
            if app.capture.guideID != id && lookWindows[id] == nil { app.library.close(id) }
        }
        if let id = lookWindows.first(where: { $0.value === window })?.key {
            lookWindows[id] = nil
            if app.capture.guideID != id && guideControllers[id] == nil { app.library.close(id) }
        }
        // Switch back to menu-bar-only once the last window has gone.
        DispatchQueue.main.async { [weak self] in self?.updatePolicy(closing: window) }
    }

    /// The Dock switch in Settings changed.
    func dockSettingChanged() {
        if app.settings.keepInDock {
            if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
        } else {
            updatePolicy(closing: nil)
        }
    }

    private func updatePolicy(closing: NSWindow?) {
        let managed: [NSWindow?] = [allGuides, settings, moreSettings, welcome] + guideControllers.values.map { $0.window }
            + lookWindows.values.map { Optional($0) }
        let anyOpen = managed.contains { w in
            guard let w else { return false }
            return w !== closing && w.isVisible
        }
        if !anyOpen && !app.settings.keepInDock && NSApp.activationPolicy() != .accessory {
            NSApp.setActivationPolicy(.accessory)
        }
    }
}
