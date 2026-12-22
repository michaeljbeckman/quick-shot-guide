import AppKit
import QuickShotGuideKit

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSMenuItemValidation, QuickShotGuideActions {
    private var app: AppModel { AppModel.shared }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = MainMenu.build(shortcut: app.settings.shortcut, openRecentDelegate: self)
        app.startUI()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationWillTerminate(_ notification: Notification) {
        // A screenshot taken a moment ago may still be on its way to disk. Let it land.
        _ = ImageWrites.inFlight.wait(timeout: .now() + 3)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { app.windows.showAllGuides() }
        return true
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    // MARK: App commands

    @objc func newGuide(_ sender: Any?) { app.capture.newGuideOrAddStep() }
    /// Record: every click becomes a step. Chosen again while recording, it stops.
    @objc func record(_ sender: Any?) { app.capture.toggleRecord() }
    @objc func showAllGuides(_ sender: Any?) { app.windows.showAllGuides() }
    @objc func showQuickShotGuideSettings(_ sender: Any?) { app.windows.showSettings() }
    @objc func showWelcome(_ sender: Any?) { app.windows.showWelcome() }
    @objc func showQuickShotGuideHelp(_ sender: Any?) { HelpPages.open(.help) }
    @objc func contactSupport(_ sender: Any?) { HelpPages.open(.support) }
    @objc func showPrivacyPolicy(_ sender: Any?) { HelpPages.open(.privacy) }
    @objc func openRecentGuide(_ sender: Any?) {
        if let id = (sender as? NSMenuItem)?.representedObject as? UUID { app.windows.openGuide(id) }
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(newGuide(_:)) { return app.capture.phase == .idle || app.capture.phase == .recording }
        if item.action == #selector(record(_:)) {
            item.title = app.capture.isAutoCapturing ? String(localized: "Stop Recording") : String(localized: "Record")
            return app.capture.isAutoCapturing || app.capture.phase == .idle || app.capture.phase == .recording
        }
        return true
    }

    // MARK: Open Recent

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        for guide in app.library.recent {
            let item = NSMenuItem(title: guide.displayTitle, action: #selector(openRecentGuide(_:)), keyEquivalent: "")
            item.representedObject = guide.id
            item.target = self
            menu.addItem(item)
        }
        if menu.items.isEmpty {
            let none = NSMenuItem(title: String(localized: "No Recent Guides"), action: nil, keyEquivalent: "")
            none.isEnabled = false
            menu.addItem(none)
        }
    }
}

/// Help, support and privacy pages. All three are sections of one page bundled in the app.
enum HelpPages {
    enum Page: String { case help = "help", support = "support", privacy = "privacy" }

    static func open(_ page: Page) {
        guard let url = Bundle.main.url(forResource: "Help", withExtension: "html") else { return }
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        components?.fragment = page.rawValue
        NSWorkspace.shared.open(components?.url ?? url)
    }
}
