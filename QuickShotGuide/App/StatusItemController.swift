import AppKit
import QuickShotGuideKit

/// The menu bar item. At rest it opens Quick Shot Guide's own panel (`MenuPanel`); while a guide is being made it
/// opens a short menu (Done, Discard). The glyph is the progress indicator: an outline at rest, solid while
/// Quick Shot Guide is listening, and a step count beside it during a guide.
final class StatusItemController: NSObject, NSMenuDelegate {
    private unowned let app: AppModel
    private let item: NSStatusItem
    private let menu = NSMenu()
    private lazy var panel = MenuPanel(app: app)
    /// True for a moment after a step is saved, so the glyph turns solid.
    private var stamping = false
    private var shownLabel = ""
    private static let countFont = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)

    init(app: AppModel) {
        self.app = app
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()
        menu.delegate = self
        menu.autoenablesItems = false
        item.behavior = []
        item.button?.target = self
        item.button?.action = #selector(clicked)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        update()
    }

    func update() {
        guard let button = item.button else { return }
        let recording = app.capture.isRecording
        let solid = recording && (stamping || app.capture.phase == .captioning)
        let count = app.capture.stepCount
        // Every change here makes macOS redraw the item on each display's menu bar, so nothing is set twice.
        let image = solid ? AppGlyph.solid : AppGlyph.resting
        if button.image !== image { button.image = image }
        if button.imagePosition != .imageLeading { button.imagePosition = .imageLeading }
        let title = recording && count > 0 ? " \(count)" : ""
        if button.title != title { button.title = title }
        if button.font != Self.countFont { button.font = Self.countFont }
        let label = recording ? String(localized: "Quick Shot Guide, recording, \(count) steps") : String(localized: "Quick Shot Guide")
        if label != shownLabel {
            shownLabel = label
            button.setAccessibilityLabel(label)
        }
    }

    /// The print's place on screen.
    var buttonFrame: CGRect? { item.button?.window?.frame }

    /// A step was saved: the glyph goes solid for a moment and the count ticks up.
    /// With Reduce Motion on, only the count changes.
    func stamp() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { update(); return }
        stamping = true
        update()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            self?.stamping = false
            self?.update()
        }
    }

    // MARK: Panel and menu

    /// At rest: the panel. While a guide is being made: the short menu, so Done is one click away.
    @objc private func clicked() {
        guard let button = item.button else { return }
        if app.capture.isRecording || app.capture.isAutoCapturing {
            panel.close()
            item.menu = menu
            button.performClick(nil)
            item.menu = nil
        } else {
            panel.toggle(from: button)
        }
    }

    /// Opens the panel (self-tests and the app's own "show Quick Shot Guide").
    func showPanel() {
        guard let button = item.button, !panel.isShown else { return }
        panel.toggle(from: button)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let shortcut = app.settings.shortcut
        if app.capture.isAutoCapturing {
            menu.addItem(menuItem(String(localized: "Done"), #selector(finishGuide)))
            menu.addItem(menuItem(String(localized: "Discard Guide…"), #selector(discardGuide)))
            return
        }
        if app.capture.isRecording {
            let add = menuItem(String(localized: "Add Step"), #selector(newGuide))
            add.keyEquivalent = KeyNames.menuKey(for: shortcut.keyCode)
            add.keyEquivalentModifierMask = shortcut.menuModifiers
            add.isEnabled = app.capture.phase == .recording
            menu.addItem(add)
            let finish = menuItem(String(localized: "Done"), #selector(finishGuide))
            finish.isEnabled = true
            menu.addItem(finish)
            menu.addItem(recordItem(String(localized: "Record the Rest by Clicks")))
            menu.addItem(menuItem(String(localized: "Discard Guide…"), #selector(discardGuide)))
            return
        }
        // At rest: Record first, then drag capture, the last few guides, and nothing you have to read.
        menu.addItem(recordItem(String(localized: "Record")))
        let new = menuItem(String(localized: "New Guide by Dragging"), #selector(newGuide))
        new.keyEquivalent = KeyNames.menuKey(for: shortcut.keyCode)
        new.keyEquivalentModifierMask = shortcut.menuModifiers
        menu.addItem(new)
        menu.addItem(.separator())
        for guide in app.library.recent.prefix(3) {
            let r = menuItem(guide.displayTitle, #selector(openRecent(_:)))
            r.representedObject = guide.id
            menu.addItem(r)
        }
        menu.addItem(menuItem(String(localized: "All Guides"), #selector(allGuides)))
        menu.addItem(.separator())
        let settings = menuItem(String(localized: "Settings…"), #selector(openSettings))
        settings.keyEquivalent = ","
        menu.addItem(settings)
        let quit = menuItem(String(localized: "Quit"), #selector(quit))
        quit.keyEquivalent = "q"
        menu.addItem(quit)
    }

    private func menuItem(_ title: String, _ action: Selector) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: "")
        i.target = self
        i.isEnabled = true
        return i
    }

    @objc private func newGuide() { app.capture.newGuideOrAddStep() }
    @objc private func record() { app.capture.toggleRecord() }

    private func recordItem(_ title: String) -> NSMenuItem {
        let item = menuItem(title, #selector(record))
        item.keyEquivalent = "r"
        item.keyEquivalentModifierMask = [.command, .option, .shift]
        return item
    }
    @objc private func finishGuide() { app.capture.finishGuide() }
    @objc private func discardGuide() { app.capture.discardGuide() }
    @objc private func openRecent(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? UUID { app.windows.openGuide(id) }
    }
    @objc private func allGuides() { app.windows.showAllGuides() }
    @objc private func openSettings() { app.windows.showSettings() }
    @objc private func quit() { NSApp.terminate(nil) }
}

/// The menu bar glyph, drawn in code: the app's mark. At rest it is a capture frame around two steps;
/// a solid frame means Quick Shot Guide is listening or has just saved a step.
enum AppGlyph {
    /// The two states, each drawn once.
    static let resting = image(filled: false)
    static let solid = image(filled: true)

    static func image(filled: Bool) -> NSImage {
        let size = CGSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: true) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.scaleBy(x: 18 / 512, y: 18 / 512)
            ctx.setFillColor(NSColor.black.cgColor)
            ctx.addPath(AppMarkShape.path(steps: !filled))
            ctx.fillPath()
            if filled {
                ctx.addPath(CGPath(roundedRect: CGRect(x: 132, y: 132, width: 248, height: 248), cornerWidth: 56, cornerHeight: 56, transform: nil))
                ctx.fillPath()
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Quick Shot Guide"
        return image
    }
}
