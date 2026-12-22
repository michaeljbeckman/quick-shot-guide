import AppKit
import SwiftUI
import QuickShotGuideKit

/// `--self-test snapshots`: opens Quick Shot Guide's windows on the fixture guide (invisibly), draws each
/// one into a bitmap and returns them as base64 PNGs, so the interface can be checked without
/// Screen Recording. Uses a temporary library and its own settings; touches nothing real.
enum SnapshotRunner {
    static func run() async -> [String: Any] {
        var shots: [String: String] = [:]
        let root = FileManager.default.temporaryDirectory.appending(path: "Snapshots-\(UUID().uuidString)")
        let store = GuideStore(root: root)
        let defaults = UserDefaults(suiteName: "QuickShotGuideSnapshots") ?? .standard
        defaults.removePersistentDomain(forName: "QuickShotGuideSnapshots")
        let settings = AppSettings(defaults: defaults)
        settings.hasSeenWelcome = true
        let app = AppModel(store: store, settings: settings)
        AppModel.shared = app
        NSApp.setActivationPolicy(.regular)
        NSApp.mainMenu = MainMenu.build(shortcut: settings.shortcut, openRecentDelegate: SnapshotMenuDelegate.shared)

        guard var guide = try? FixtureFactory.install(into: store, stepCount: 6) else {
            return ["pass": false, "reason": "couldn't install the fixture guide"]
        }
        // The pictures double as store and site images, so the sample tells one story in tidy words:
        // a weekly invoice made in Ledgerly, emailed from Harbor Mail, with a reminder. Made-up apps only.
        let story: [(Int, String)] = [
            (2, "In Ledgerly, click Invoices."),
            (3, "Click New Invoice and fill in the customer name."),
            (0, "In Harbor Mail, click New Message."),
            (1, "Type the client’s email address in the To field."),
            (4, "In Sundial Calendar, click Repeat and choose Every Week so you’re reminded."),
        ]
        guide.steps = story.map { i, words in
            var step = guide.steps[i]
            step.short = words
            step.full = words
            return step
        }
        guide.title = "Send a Weekly Invoice"
        guide.layout = GuideLayout.auto.rawValue
        try? store.save(guide)
        app.library.refresh()

        // Guide window, first step selected.
        app.windows.openGuide(guide.id)
        guard let controller = app.windows.guideController(for: NSApp.windows.first { $0.title == guide.displayTitle }) ?? app.windows.keyGuideController,
              let window = controller.window else {
            return ["pass": false, "reason": "guide window didn't open"]
        }
        hide(window)
        controller.guideDocument.selectedStepID = controller.guideDocument.guide.steps.first?.id
        try? await Task.sleep(for: .seconds(2.5))
        shots["guide-window"] = snapshot(window)

        // Midnight style, full sentences.
        controller.guideDocument.setStyle(StyleID.midnight)
        controller.guideDocument.setCaptionMode(.full)
        try? await Task.sleep(for: .seconds(1.5))
        shots["guide-window-midnight"] = snapshot(window)

        // Dark appearance.
        window.appearance = NSAppearance(named: .darkAqua)
        controller.guideDocument.setStyle(StyleID.clean)
        controller.guideDocument.setCaptionMode(.short)
        try? await Task.sleep(for: .seconds(1.5))
        shots["guide-window-dark"] = snapshot(window)
        window.appearance = nil

        // Markup: step 5 has a box and a number. Add an arrow through the document (as the preview would),
        // select the number, then turn the Arrow tool on.
        let doc = controller.guideDocument
        if doc.guide.steps.indices.contains(4) {
            let step = doc.guide.steps[4]
            doc.selectedStepID = step.id
            doc.addMark(Mark(kind: .arrow, start: CGPoint(x: 0.75, y: 0.85), end: CGPoint(x: 0.42, y: 0.45)), to: step.id)
            controller.ui.selectedMark = doc.guide.steps[4].marks.first { $0.kind == .number }?.id
            try? await Task.sleep(for: .seconds(1.5))
            shots["guide-window-markup-selected"] = snapshot(window)
            controller.ui.markTool = .arrow
            try? await Task.sleep(for: .seconds(0.8))
            shots["guide-window-markup-tool"] = snapshot(window)
            controller.ui.markTool = nil
            controller.ui.selectedMark = nil
            (doc.undoManager ?? controller.undo).undo()   // Edit > Undo: takes the added arrow back off
            if doc.guide.steps[4].marks.contains(where: { $0.kind == .arrow }) {
                return ["pass": false, "reason": "undo didn't remove the added arrow"]
            }
        }

        // Style popover content.
        shots["style-popover"] = await snapshotView(StylePopover(doc: controller.guideDocument, app: app), size: CGSize(width: 620, height: 680))

        // Empty guide.
        let empty = app.library.create(styleID: StyleID.clean, captionMode: .short)
        app.windows.openGuide(empty.id)
        if let w = app.windows.guideController(for: NSApp.keyWindow)?.window ?? NSApp.windows.first(where: { $0.title == CaptionRules.untitled }) {
            hide(w)
            try? await Task.sleep(for: .seconds(1))
            shots["guide-window-empty"] = snapshot(w)
        }

        // The step card as it sits in the middle of the screen: tool strip, shot, caption row.
        // The Harbor Mail step, at the size it was taken.
        let steps = controller.guideDocument.guide.steps
        if let idx = steps.firstIndex(where: { $0.caption(.short).hasPrefix("In Harbor Mail") }),
           let shot = controller.guideDocument.image(for: steps[idx]) {
            let step = steps[idx]
            let size = CGSize(width: min(step.pointSize.width, 720), height: min(step.pointSize.width, 720) * step.pointSize.height / step.pointSize.width)
            let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
            for (name, tools) in [("step-card", true), ("step-card-plain", false)] {
                let bar = CaptionBarModel(stepNumber: idx + 1, dictation: DictationService(), locale: .current, floating: true)
                bar.userTyped("In Harbor Mail, click New Message")
                let card = StepCardPanel(workbench: WorkbenchModel(doc: controller.guideDocument, stepID: step.id, original: shot),
                                         caption: bar, shot: size, visible: screen, showsTools: tools)
                hide(card)
                try? await Task.sleep(for: .seconds(1))
                shots[name] = snapshot(card)
                card.orderOut(nil)
            }
            // A long caption: the row grows downward and nothing spills out of it.
            let long = CaptionBarModel(stepNumber: idx + 1, dictation: DictationService(), locale: .current, floating: true)
            long.userTyped("In Harbor Mail, click New Message in the toolbar at the top left, then wait for the empty message window to open before you start typing the address of the person you are sending the invoice to, and check that the From line shows your work account")
            let card = StepCardPanel(workbench: WorkbenchModel(doc: controller.guideDocument, stepID: step.id, original: shot),
                                     caption: long, shot: size, visible: screen)
            hide(card)
            try? await Task.sleep(for: .seconds(1))
            shots["step-card-long-caption"] = snapshot(card)
            card.orderOut(nil)
            // A whole-screen shot: shown smaller so the strip, the shot and the caption row all fit.
            let full = CaptionBarModel(stepNumber: idx + 1, dictation: DictationService(), locale: .current, floating: true)
            full.userTyped("Click New Message")
            let fullCard = StepCardPanel(workbench: WorkbenchModel(doc: controller.guideDocument, stepID: step.id, original: shot),
                                         caption: full, shot: CGSize(width: 1440, height: 1440 * size.height / size.width),
                                         visible: CGRect(x: 0, y: 0, width: 1440, height: 875))
            hide(fullCard)
            try? await Task.sleep(for: .seconds(1))
            shots["step-card-full-screen"] = snapshot(fullCard)
            fullCard.orderOut(nil)
        }

        // The caption row on its own (the brand kit uses it).
        let bar = CaptionBarModel(stepNumber: 3, dictation: DictationService(), locale: .current, floating: true)
        bar.userTyped("Click New Invoice and fill in the customer name")
        shots["caption-bar"] = await snapshotView(CaptionBarView(model: bar).frame(width: CaptionBarView.width), size: CGSize(width: CaptionBarView.width, height: 64))

        // Pick a Look: where a walk ends.
        app.windows.showLook(guide.id)
        if let w = NSApp.windows.first(where: { $0.title == String(localized: "Pick a Look") }) {
            hide(w); try? await Task.sleep(for: .seconds(2.5)); shots["look-window"] = snapshot(w)
            w.orderOut(nil)
        }

        // Guides library, Settings panes, Welcome, Pro. A second guide made in another app shows the filing.
        try? store.delete(empty.id)
        if var second = try? store.duplicate(guide, title: "Email an Invoice") {
            second.appName = "Harbor Mail"
            second.styleID = StyleID.midnight
            try? store.save(second)
        }
        if let doc = app.library.document(for: guide.id) { doc.change(nil) { $0.appName = "Ledgerly" } }
        app.library.refresh()
        app.windows.showAllGuides()
        if let w = NSApp.windows.first(where: { $0.title == String(localized: "Guides") }) {
            hide(w); try? await Task.sleep(for: .seconds(2.5)); shots["all-guides"] = snapshot(w)
        }
        app.windows.showSettings()
        if let w = NSApp.windows.first(where: { $0.contentViewController is SettingsTabController }),
           let tabs = w.contentViewController as? SettingsTabController {
            hide(w)
            for (i, name) in ["settings-general", "settings-capture", "settings-brand"].enumerated() {
                tabs.selectedTabViewItemIndex = i
                try? await Task.sleep(for: .seconds(0.8))
                shots[name] = snapshot(w)
            }
        }
        app.windows.showWelcome()
        if let w = NSApp.windows.first(where: { $0.title == String(localized: "Welcome to Quick Shot Guide") }) {
            hide(w); try? await Task.sleep(for: .seconds(0.8)); shots["welcome"] = snapshot(w)
        }
        for w in NSApp.windows where w.isVisible { w.orderOut(nil) }

        // Finished pages in a few looks and layouts, for the store pictures and the site.
        if let doc = app.library.document(for: guide.id) {
            let combos: [(String, String, GuideLayout)] = [
                ("page-clean-auto", StyleID.clean, .auto), ("page-midnight-stack", StyleID.midnight, .stack),
                ("page-paper-checklist", StyleID.paper, .checklist), ("page-blueprint-handbook", StyleID.blueprint, .handbook),
                ("page-slate-compact", StyleID.slate, .cheatSheet), ("page-pop-bigtype", StyleID.pop, .bigType),
                // The six looks, each in the standard arrangement.
                ("look-clean", StyleID.clean, .stack), ("look-manual", StyleID.slate, .stack), ("look-midnight", StyleID.midnight, .stack),
                ("look-notebook", StyleID.paper, .stack), ("look-poster", StyleID.pop, .stack), ("look-blueprint", StyleID.blueprint, .stack)]
            for (name, look, layout) in combos {
                var g = doc.guide
                g.styleID = look
                g.layout = layout.rawValue
                let style = Styles.resolved(for: g, brand: settings.brand)
                let input = ExportInput(guide: g, images: doc.imagesByIndex(), style: style, footer: app.footer(), logo: app.logoImage(for: style))
                if let page = LayoutEngine.pages(for: g, paper: settings.paperSize, options: input.layoutOptions).first,
                   let image = PageImage.render(page, scale: 3, image: { input.exportImage($0) }, logo: input.logo) {
                    shots[name] = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.base64EncodedString()
                }
            }
            // The same guide dressed five more ways, for the site: a different look, layout, font, colour and page each.
            let dressed: [(String, String, GuideLayout, String?, String?, Int, Bool)] = [
                ("show-paper", StyleID.paper, .checklist, "Baskerville", nil, 1, true),
                ("show-blueprint", StyleID.blueprint, .handbook, nil, nil, 0, true),
                ("show-midnight", StyleID.midnight, .stack, "Avenir Next", "FFB340", 0, false),
                ("show-terminal", StyleID.terminal, .cheatSheet, nil, nil, 0, true),
                ("show-pop", StyleID.pop, .bigType, "Futura", nil, 2, false)]
            for (name, look, layout, font, accent, index, details) in dressed {
                var g = doc.guide
                g.styleID = look
                g.layout = layout.rawValue
                g.font = font
                g.accent = accent
                g.showsStepCount = details
                g.showsDate = details
                let style = Styles.resolved(for: g, brand: settings.brand)
                let input = ExportInput(guide: g, images: doc.imagesByIndex(), style: style, footer: app.footer(), logo: app.logoImage(for: style))
                let pages = LayoutEngine.pages(for: g, paper: settings.paperSize, options: input.layoutOptions)
                if let page = pages.indices.contains(index) ? pages[index] : pages.first,
                   let image = PageImage.render(page, scale: 3, image: { input.exportImage($0) }, logo: input.logo) {
                    shots[name] = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.base64EncodedString()
                }
            }
        }

        // Menu bar glyphs.
        for filled in [false, true] {
            let img = AppGlyph.image(filled: filled)
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 72, pixelsHigh: 64, bitsPerSample: 8, samplesPerPixel: 4,
                                       hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
            if let rep {
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
                NSColor.white.setFill()
                CGRect(x: 0, y: 0, width: 72, height: 64).fill()
                img.draw(in: CGRect(x: 0, y: 0, width: 72, height: 64))
                NSGraphicsContext.restoreGraphicsState()
                shots[filled ? "glyph-recording" : "glyph-idle"] = rep.representation(using: .png, properties: [:])?.base64EncodedString()
            }
        }
        for w in NSApp.windows { w.orderOut(nil) }
        try? FileManager.default.removeItem(at: root)
        return ["pass": shots.count >= 10, "snapshots": shots, "count": shots.count]
    }

    static func hide(_ window: NSWindow) {
        window.alphaValue = 0
        window.orderFrontRegardless()
    }

    /// Draws the whole window (title bar and toolbar included) into a bitmap.
    static func snapshot(_ window: NSWindow) -> String? {
        guard let frameView = window.contentView?.superview ?? window.contentView else { return nil }
        frameView.layoutSubtreeIfNeeded()
        // Always at 2x, whatever display this Mac has, so the pictures are sharp enough for the store.
        let b = frameView.bounds
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(b.width * 2), pixelsHigh: Int(b.height * 2),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        rep.size = b.size
        frameView.cacheDisplay(in: b, to: rep)
        return rep.representation(using: .png, properties: [:])?.base64EncodedString()
    }

    static func snapshotView<V: View>(_ view: V, size: CGSize) async -> String? {
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: view.frame(width: size.width, height: size.height).background(.background))
        hide(window)
        try? await Task.sleep(for: .seconds(1))
        let s = snapshot(window)
        window.orderOut(nil)
        return s
    }
}

final class SnapshotMenuDelegate: NSObject, NSMenuDelegate {
    static let shared = SnapshotMenuDelegate()
}
