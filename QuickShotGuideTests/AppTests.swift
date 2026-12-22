import Testing
import PDFKit
import Foundation
import AppKit
import Carbon.HIToolbox
@testable import QuickShotGuide
@testable import QuickShotGuideKit

@MainActor
@Suite struct CaptureGeometryTests {
    @Test func displayLocalRectFlipsAndOffsets() {
        // Main display at origin, 1512 x 982 points.
        let main = CGRect(x: 0, y: 0, width: 1512, height: 982)
        #expect(ScreenCapturer.displayLocalRect(CGRect(x: 100, y: 700, width: 200, height: 100), screenFrame: main)
                == CGRect(x: 100, y: 182, width: 200, height: 100))
        // A second display to the left and higher up.
        let left = CGRect(x: -1920, y: 200, width: 1920, height: 1080)
        #expect(ScreenCapturer.displayLocalRect(CGRect(x: -1900, y: 1180, width: 300, height: 90), screenFrame: left)
                == CGRect(x: 20, y: 10, width: 300, height: 90))
        // A selection running off the edge is clipped to the display.
        #expect(ScreenCapturer.displayLocalRect(CGRect(x: 1400, y: 0, width: 300, height: 50), screenFrame: main)
                == CGRect(x: 1400, y: 932, width: 112, height: 50))
    }

    @Test func theSelectionDimLeavesTheSelectionClear() {
        let bounds = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let sel = CGRect(x: 400, y: 300, width: 300, height: 200)
        let bands = SelectionView.bandFrames(around: sel, in: bounds)
        // The four bands cover everything but the selection, and never each other.
        let covered = bands.map { $0.width * $0.height }.reduce(0, +)
        #expect(abs(covered - (bounds.width * bounds.height - sel.width * sel.height)) < 0.5)
        #expect(bands.allSatisfy { !$0.insetBy(dx: 0.5, dy: 0.5).intersects(sel) })
        for (i, a) in bands.enumerated() {
            for b in bands.dropFirst(i + 1) where a.width > 0 && a.height > 0 && b.width > 0 && b.height > 0 {
                #expect(!a.insetBy(dx: 0.5, dy: 0.5).intersects(b.insetBy(dx: 0.5, dy: 0.5)))
            }
        }
        // A selection touching the edges leaves no negative bands.
        let edge = SelectionView.bandFrames(around: CGRect(x: 0, y: 0, width: 1440, height: 40), in: bounds)
        #expect(edge.allSatisfy { $0.width >= 0 && $0.height >= 0 })
    }

    @Test func theStepCardPanelHasARealSize() {
        let size = StepCardPanel.captionSize
        #expect(size.width >= 600)
        #expect(size.height >= 50)   // one row: the hint and status lines were removed
    }

    @Test func tinySelectionsCancel() {
        #expect(CaptureOverlay.minimumSize == 16)
    }
}

@MainActor
@Suite struct GuideDocumentTests {
    // GuideDocument holds its undo manager weakly (the window owns it), so the test keeps it alive.
    static var undoManagers: [UndoManager] = []

    func makeDoc() throws -> GuideDocument {
        let store = GuideStore(root: FileManager.default.temporaryDirectory.appending(path: "AppTests-\(UUID().uuidString)"))
        let guide = try FixtureFactory.install(into: store, stepCount: 3)
        let doc = GuideDocument(guide: guide, store: store)
        let undo = UndoManager()
        undo.groupsByEvent = false
        Self.undoManagers.append(undo)
        doc.undoManager = undo
        return doc
    }

    func step(_ doc: GuideDocument, _ body: () -> Void) {
        doc.undoManager?.beginUndoGrouping()
        body()
        doc.undoManager?.endUndoGrouping()
    }

    @Test func editsAreSavedAndUndoable() throws {
        let doc = try makeDoc()
        let id = doc.guide.steps[0].id
        step(doc) { doc.setCaption("Press Send.", for: id) }
        #expect(doc.guide.steps[0].edited == "Press Send.")
        #expect(try doc.store.load(doc.id).steps[0].edited == "Press Send.")
        doc.undoManager?.undo()
        #expect(doc.guide.steps[0].edited == nil)
        #expect(try doc.store.load(doc.id).steps[0].edited == nil)
        doc.undoManager?.redo()
        #expect(doc.guide.steps[0].edited == "Press Send.")
    }

    @Test func reorderDeleteBlurAndUndo() throws {
        let doc = try makeDoc()
        let ids = doc.guide.steps.map(\.id)
        step(doc) { doc.moveSteps(from: IndexSet(integer: 0), to: 3) }
        #expect(doc.guide.steps.map(\.id) == [ids[1], ids[2], ids[0]])
        doc.selectedStepID = ids[1]
        step(doc) { doc.deleteSelectedStep() }
        #expect(doc.guide.steps.count == 2)
        #expect(doc.selectedStepID == ids[2])
        step(doc) { doc.addBlur(CGRect(x: 0.1, y: 0.1, width: 0.2, height: 0.2), to: ids[2]) }
        #expect(doc.guide.steps[0].blurs.count == 1)
        doc.undoManager?.undo()
        doc.undoManager?.undo()
        doc.undoManager?.undo()
        #expect(doc.guide.steps.map(\.id) == ids)
        #expect(doc.guide.steps.allSatisfy { $0.blurs.isEmpty || $0.id == ids[1] })
    }

    @Test func useWhatISaidAndCleanup() throws {
        let doc = try makeDoc()
        let id = doc.guide.steps[0].id
        step(doc) { doc.useWhatISaid(id) }
        #expect(doc.guide.steps[0].caption(.short) == doc.guide.steps[0].spoken)
        step(doc) { doc.clearEdited(id) }
        doc.applyCleanup(id, short: "Click New Message.", full: "Click the New Message button.")
        #expect(doc.guide.steps[0].caption(.short) == "Click New Message.")
        #expect(doc.guide.steps[0].caption(.full) == "Click the New Message button.")
    }

    @Test func blurIsClampedToTheImage() throws {
        let doc = try makeDoc()
        let id = doc.guide.steps[0].id
        step(doc) { doc.addBlur(CGRect(x: 0.9, y: 0.9, width: 0.5, height: 0.5), to: id) }
        let b = try #require(doc.guide.steps[0].blurs.first)
        #expect(b.maxX <= 1 && b.maxY <= 1)
        step(doc) { doc.addBlur(CGRect(x: 0.5, y: 0.5, width: 0.001, height: 0.001), to: id) }
        #expect(doc.guide.steps[0].blurs.count == 1)
    }
}

@MainActor
@Suite struct SettingsAndShortcutTests {
    @Test func defaultShortcutIsScreenshotPlusOption() {
        #expect(Shortcut.standard.displayString == "⌥⇧⌘4")
        #expect(Shortcut.standard.menuModifiers == [.command, .shift, .option])
    }

    @Test func settingsPersist() {
        let suite = "QuickShotGuideTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let a = AppSettings(defaults: defaults)
        a.defaultStyleID = StyleID.blueprint
        a.captionMode = .full
        a.paperSize = .a4
        a.shortcut = Shortcut(keyCode: UInt32(kVK_ANSI_G), carbonModifiers: UInt32(cmdKey | controlKey))
        let b = AppSettings(defaults: defaults)
        #expect(b.defaultStyleID == StyleID.blueprint)
        #expect(b.captionMode == .full)
        #expect(b.paperSize == .a4)
        #expect(b.shortcut.displayString == "⌃⌘G")
        defaults.removePersistentDomain(forName: suite)
    }

    @Test func rulesFallbackWhenModelIsOff() async {
        let r = await CaptionCleaner.clean("um so click the the export button", useModel: false)
        #expect(r.source == .rules)
        #expect(r.short == "Click the export button.")
        let empty = await CaptionCleaner.clean("  ", useModel: true)
        #expect(empty.short.isEmpty)
    }
}

@Suite struct AutoSaverTests {
    @Test func safeNames() {
        #expect(AutoSaver.safeName("Send an Invoice") == "Send an Invoice")
        #expect(AutoSaver.safeName("Reset: Wi-Fi / Router?") == "Reset  Wi-Fi   Router")
        #expect(AutoSaver.safeName("  ...  ") == "Untitled Guide")
        #expect(AutoSaver.safeName(String(repeating: "x", count: 300)).count == 120)
    }

    @Test @MainActor func savesThePDFAndRenamesItWithTheGuide() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "autosave-app-\(UUID().uuidString)")
        let folder = root.appending(path: "PDFs")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = GuideStore(root: root.appending(path: "Guides"))
        let defaults = UserDefaults(suiteName: "autosave-\(UUID().uuidString)")!
        let settings = AppSettings(defaults: defaults)
        let app = AppModel(store: store, settings: settings)
        settings.autoSaveBookmark = try folder.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
        settings.autoSave = true
        let guide = try FixtureFactory.install(into: store, stepCount: 3)
        let doc = GuideDocument(guide: guide, store: store)

        let first = try #require(app.autoSaver.saveNow(doc))
        #expect(first.lastPathComponent == "Send an Invoice from Ledgerly.pdf")
        #expect(PDFDocument(url: first)?.pageCount ?? 0 > 0)

        doc.change(nil) { $0.title = "Bill a Customer" }
        let second = try #require(app.autoSaver.saveNow(doc))
        #expect(second.lastPathComponent == "Bill a Customer.pdf")
        #expect(!FileManager.default.fileExists(atPath: first.path))   // the old name is gone
        #expect(app.autoSaver.savedFile(for: doc)?.lastPathComponent == "Bill a Customer.pdf")

        // Any look saves, and so does every guide after the first.
        doc.change(nil) { $0.styleID = StyleID.midnight }
        #expect(app.autoSaver.saveNow(doc) != nil)
        let other = GuideDocument(guide: try FixtureFactory.install(into: store, stepCount: 2), store: store)
        #expect(app.autoSaver.saveNow(other) != nil)
    }

    @Test func namesDontCollideAndRenamesReuseTheirOwnFile() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "autosave-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let a = Guide(title: "Send an Invoice"), b = Guide(title: "Send an Invoice")
        var map: [String: String] = [:]
        let nameA = AutoSaver.fileName(for: a, in: folder, ownedBy: a.id.uuidString, map: map)
        #expect(nameA == "Send an Invoice.pdf")
        try Data("a".utf8).write(to: folder.appending(path: nameA))
        map[a.id.uuidString] = nameA
        // A second guide with the same title gets its own file.
        #expect(AutoSaver.fileName(for: b, in: folder, ownedBy: b.id.uuidString, map: map) == "Send an Invoice 2.pdf")
        // The first guide keeps writing its own file.
        #expect(AutoSaver.fileName(for: a, in: folder, ownedBy: a.id.uuidString, map: map) == nameA)
        // A file someone else put there is never overwritten.
        try Data("theirs".utf8).write(to: folder.appending(path: "Untitled Guide.pdf"))
        #expect(AutoSaver.fileName(for: Guide(), in: folder, ownedBy: UUID().uuidString, map: map) == "Untitled Guide 2.pdf")
    }
}

@Suite struct AutoCaptureTests {
    // A 1000×800 primary display; Core Graphics window bounds use a top-left origin.
    let screens = [CGRect(x: 0, y: 0, width: 1000, height: 800)]
    func window(_ r: CGRect, layer: Int = 0, pid: pid_t = 42) -> AutoCaptureSession.WindowInfo {
        .init(bounds: r, layer: layer, pid: pid, alpha: 1)
    }

    @Test func picksTheFrontmostNormalWindowUnderTheClick() {
        let front = window(CGRect(x: 100, y: 100, width: 300, height: 200))     // AppKit y 500...700
        let back = window(CGRect(x: 0, y: 0, width: 900, height: 700))
        let rect = AutoCaptureSession.area(around: CGPoint(x: 150, y: 600), windows: [front, back],
                                           screens: screens, primaryHeight: 800, ownPID: 1)
        #expect(rect == CGRect(x: 100, y: 500, width: 300, height: 200))
    }

    @Test func skipsOwnWindowsMenusAndTinyWindows() {
        let mine = window(CGRect(x: 100, y: 100, width: 300, height: 200), pid: 1)
        let menu = window(CGRect(x: 100, y: 100, width: 300, height: 200), layer: 101)
        let tiny = window(CGRect(x: 140, y: 190, width: 30, height: 20))
        let rect = AutoCaptureSession.area(around: CGPoint(x: 150, y: 600), windows: [mine, menu, tiny],
                                           screens: screens, primaryHeight: 800, ownPID: 1)
        // Nothing usable: a region around the click, kept on screen.
        #expect(rect == CGRect(x: 0, y: 160, width: 1000, height: 640))
    }

    @Test func theClickedWindowIsCapturedAlone() {
        let front = AutoCaptureSession.WindowInfo(bounds: CGRect(x: 900, y: 100, width: 300, height: 200), layer: 0, pid: 42, alpha: 1, id: 7)
        // Half off the right edge of the screen: the whole window, not the part on screen.
        let hit = AutoCaptureSession.clickedWindow(at: CGPoint(x: 950, y: 600), windows: [front], primaryHeight: 800, ownPID: 1)
        #expect(hit?.id == 7)
        #expect(hit?.frame == CGRect(x: 900, y: 500, width: 300, height: 200))
        // Quick Shot Guide's own window, a menu, and the desktop give nothing.
        let mine = AutoCaptureSession.WindowInfo(bounds: CGRect(x: 0, y: 0, width: 500, height: 500), layer: 0, pid: 1, alpha: 1, id: 8)
        #expect(AutoCaptureSession.clickedWindow(at: CGPoint(x: 100, y: 600), windows: [mine], primaryHeight: 800, ownPID: 1) == nil)
        #expect(AutoCaptureSession.clickedWindow(at: CGPoint(x: 100, y: 100), windows: [front], primaryHeight: 800, ownPID: 1) == nil)
    }

    /// A live run on build 19: Finder in front of a Quick Shot Guide window. Clicks on Finder's sidebar were
    /// inside the Quick Shot Guide window's frame and were dropped. Only the window in front at the click decides.
    @Test func anAppWindowBehindAnotherAppDoesNotSwallowItsClicks() {
        // Front to back, as the window list gives them (Core Graphics space, top-left origin).
        let finder = AutoCaptureSession.WindowInfo(bounds: CGRect(x: 21, y: 21, width: 1392, height: 922), layer: 0, pid: 42, alpha: 1, id: 3)
        let look = AutoCaptureSession.WindowInfo(bounds: CGRect(x: 0, y: 0, width: 1180, height: 862), layer: 0, pid: 1, alpha: 1, id: 4)
        let sidebar = CGPoint(x: 60, y: 1000 - 300)   // AppKit space, primary display 1000 tall
        #expect(!AutoCaptureSession.isOnOwnWindow(sidebar, windows: [finder, look], primaryHeight: 1000, ownPID: 1))
        // With the Quick Shot Guide window in front, the same click is on Quick Shot Guide and is not a step.
        #expect(AutoCaptureSession.isOnOwnWindow(sidebar, windows: [look, finder], primaryHeight: 1000, ownPID: 1))
        // Empty desktop: not Quick Shot Guide's.
        #expect(!AutoCaptureSession.isOnOwnWindow(CGPoint(x: 1500, y: 20), windows: [finder, look], primaryHeight: 1000, ownPID: 1))
    }

    @Test func aDockClickCapturesABandRoundTheIcons() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let r = AutoCaptureSession.dockArea(around: CGPoint(x: 720, y: 30), screen: screen)
        #expect(r.width == 640 && r.height == 200)
        #expect(r.minY == 0)                       // kept on the screen
        #expect(r.contains(CGPoint(x: 720, y: 30)))
        // Dock along the bottom (visible frame starts 70 up), menu bar at the top (visible frame ends 25 down).
        let visible = CGRect(x: 0, y: 70, width: 1440, height: 805)
        #expect(AutoCaptureSession.isOnDock(CGPoint(x: 720, y: 30), screen: screen, visible: visible))
        #expect(!AutoCaptureSession.isOnDock(CGPoint(x: 720, y: 400), screen: screen, visible: visible))
        #expect(!AutoCaptureSession.isOnDock(CGPoint(x: 720, y: 890), screen: screen, visible: visible))   // menu bar
        // Dock on the left.
        #expect(AutoCaptureSession.isOnDock(CGPoint(x: 20, y: 400), screen: screen, visible: CGRect(x: 60, y: 0, width: 1380, height: 875)))
    }

    /// The Dock's window covers the whole screen above normal windows; it must not hide Quick Shot Guide's panel.
    @Test func theDocksFullScreenWindowIsIgnored() {
        let dock = AutoCaptureSession.WindowInfo(bounds: CGRect(x: 0, y: 0, width: 1920, height: 1080), layer: 20, pid: 77, alpha: 1)
        let panel = AutoCaptureSession.WindowInfo(bounds: CGRect(x: 680, y: 40, width: 560, height: 48), layer: 3, pid: 1, alpha: 1)
        let onPanel = CGPoint(x: 700, y: 1080 - 60)
        #expect(AutoCaptureSession.isOnOwnWindow(onPanel, windows: [dock, panel], primaryHeight: 1080, ownPID: 1, ignoring: [77]))
    }

    /// Build 43 stress: a second display to the left of the primary and one above it (Core Graphics y is negative
    /// there). The clicked window on each is found and captured whole; a click between windows gives a region on
    /// that display, never on the primary.
    @Test func multipleDisplaysFindTheRightWindow() {
        let primary = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let left = CGRect(x: -1920, y: -180, width: 1920, height: 1080)     // AppKit space
        let above = CGRect(x: 0, y: 900, width: 2560, height: 1440)
        // A window on the left display, CG space: AppKit y = 900 - (cgY + h).
        let onLeft = AutoCaptureSession.WindowInfo(bounds: CGRect(x: -1500, y: 100, width: 800, height: 600), layer: 0, pid: 42, alpha: 1, id: 21)
        let onAbove = AutoCaptureSession.WindowInfo(bounds: CGRect(x: 200, y: -1300, width: 1000, height: 700), layer: 0, pid: 43, alpha: 1, id: 22)
        let leftClick = CGPoint(x: -1200, y: 900 - 400)
        let hit = AutoCaptureSession.clickedWindow(at: leftClick, windows: [onAbove, onLeft], primaryHeight: 900, ownPID: 1)
        #expect(hit?.id == 21)
        #expect(hit?.frame == CGRect(x: -1500, y: 200, width: 800, height: 600))
        let aboveClick = CGPoint(x: 500, y: 900 + 1000)
        #expect(AutoCaptureSession.clickedWindow(at: aboveClick, windows: [onLeft, onAbove], primaryHeight: 900, ownPID: 1)?.id == 22)
        // Empty desktop on the left display: the region stays on that display.
        let empty = CGPoint(x: -100, y: 0)
        let region = AutoCaptureSession.area(around: empty, windows: [onLeft], screens: [primary, left, above], primaryHeight: 900, ownPID: 1)
        #expect(region.map { left.contains($0) } == true, "\(String(describing: region))")
    }

    @Test func clickMarkerIsInTopLeftUnitSpace() {
        let p = AutoCaptureSession.unitPoint(CGPoint(x: 175, y: 650), in: CGRect(x: 100, y: 500, width: 300, height: 200))
        #expect(abs(p.x - 0.25) < 0.001 && abs(p.y - 0.25) < 0.001)
    }

    @Test func transcriptTail() {
        #expect(AutoCaptureSession.tail("Open File then click Save", from: 9) == "then click Save")
        #expect(AutoCaptureSession.tail("short", from: 20) == "")
    }
}


@MainActor
@Suite struct WalkTests {
    @Test func shootOnEveryClickIsOffUntilChosenAndIsRemembered() {
        let name = "QuickShotGuideTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let first = AppSettings(defaults: defaults)
        #expect(first.shootOnEveryClick == false)
        #expect(first.loopSteps)                      // the crosshair comes back by itself unless switched off
        #expect(first.markColorHex.isEmpty && first.blurStyle == .soft)
        first.markColorHex = MarkPalette.next(after: "")
        first.blurStyle = .bar
        first.shootOnEveryClick = true
        let again = AppSettings(defaults: defaults)
        #expect(again.shootOnEveryClick)
        #expect(again.markColorHex == "FFCC00" && again.blurStyle == .bar)
        #expect(MarkPalette.next(after: "FFFFFF") == "")   // the colours wrap round
    }

    @Test func libraryFilesGuidesByApp() {
        let guides = [Guide(title: "A", appName: "Ledgerly"), Guide(title: "B", appName: "Ledgerly"),
                      Guide(title: "C", appName: "Harbor Mail"), Guide(title: "D")]
        let groups = AllGuidesView.byApp(guides, other: "Other")
        #expect(groups.map(\.name) == ["Ledgerly", "Harbor Mail", "Other"])
        #expect(groups.first?.guides.count == 2)
        // No guide knows its app: no shelves by app at all.
        #expect(AllGuidesView.byApp([Guide(title: "D")], other: "Other").isEmpty)
    }

    @Test func menuBarGlyphDrawsBothStates() {
        for filled in [false, true] {
            let image = AppGlyph.image(filled: filled)
            #expect(image.isTemplate && image.size == CGSize(width: 18, height: 18))
        }
    }
}

@MainActor
@Suite struct BuildOutTests {
    func makeDoc(layout: String? = "auto", styleID: String = StyleID.clean) throws -> GuideDocument {
        let store = GuideStore(root: FileManager.default.temporaryDirectory.appending(path: "BuildOut-\(UUID().uuidString)"))
        var guide = try FixtureFactory.install(into: store, stepCount: 3)
        guide.styleID = styleID
        guide.layout = layout
        try store.save(guide)
        return GuideDocument(guide: guide, store: store)
    }

    @Test func lookAndLayoutChangeSeparately() throws {
        let doc = try makeDoc()
        doc.setStyle(StyleID.midnight)
        doc.setLayout(.checklist)
        #expect(doc.guide.styleID == StyleID.midnight && doc.guide.layout == "checklist")
        // An old layout style picked for a new guide changes the layout and leaves the look alone.
        doc.setStyle(StyleID.bigType)
        #expect(doc.guide.styleID == StyleID.midnight && doc.guide.layout == "bigType")
        #expect(doc.shows(styleID: StyleID.midnight) && doc.shows(styleID: StyleID.bigType))
        // A guide from before the split keeps its meaning until a layout is chosen.
        let old = try makeDoc(layout: nil, styleID: StyleID.checklist)
        old.setLayout(.handbook)
        #expect(old.guide.styleID == StyleID.clean && old.guide.layout == "handbook")
    }

    @Test func presetsApplyAndMatch() throws {
        let doc = try makeDoc()
        let sop = LookPreset.builtIn[1]
        #expect(!sop.matches(doc.guide, landscape: false))
        doc.apply(sop)
        #expect(sop.matches(doc.guide, landscape: false))
        #expect(doc.guide.layout == GuideLayout.checklist.rawValue && doc.guide.captionMode == .short)
        // A preset survives being saved and loaded.
        let mine = LookPreset(name: "Mine", styleID: StyleID.slate, layout: "cheatSheet", landscape: true, captionMode: .full)
        let back = try JSONDecoder().decode([LookPreset].self, from: JSONEncoder().encode([mine]))
        #expect(back == [mine])
    }

    @Test func polishKeepsBulletsAndCanBePutBack() throws {
        let doc = try makeDoc()
        doc.change(nil) { g in
            g.steps[0].edited = nil
            g.steps[0].short = "Click New"
            g.steps[0].full = "Click New\n- It is at the top\nTip: Or press Command N"
            g.steps[1].edited = "Pick the customer\n- Use the search box"
        }
        let before = doc.wording
        doc.applyPolish(["Select New.", "Choose the customer.", ""])
        #expect(doc.guide.steps[0].short == "Select New.")
        #expect(doc.guide.steps[0].full == "Select New.\n- It is at the top\nTip: Or press Command N")
        #expect(doc.guide.steps[1].edited == "Choose the customer.\n- Use the search box")
        doc.restore(before)
        #expect(doc.wording == before)
        // What the model sends back is checked before it is used.
        #expect(CaptionCleaner.unnumbered("3. Click Save.") == "Click Save.")
        #expect(CaptionCleaner.acceptablePolish("Click Save.", old: "Click the Save button"))
        #expect(!CaptionCleaner.acceptablePolish("", old: "Click Save"))
        #expect(!CaptionCleaner.acceptablePolish("Click Repeat and choose Every Week.", old: "If it happens every week, click Repeat."))
        #expect(CaptionCleaner.acceptablePolish("If it repeats weekly, click Repeat.", old: "If it happens every week, click Repeat."))
        #expect(!CaptionCleaner.acceptablePolish("Click Save.\nThen wait.", old: "Click Save"))
        #expect(!CaptionCleaner.acceptablePolish(String(repeating: "word ", count: 40), old: "Click Save"))
    }

    @Test func dictatedTextComingBackIsNotTyping() {
        let bar = CaptionBarModel(stepNumber: 1, dictation: DictationService(), locale: .current, floating: true)
        bar.userTyped("Click New")
        #expect(bar.text == "Click New")
        // The field handing back the same text is not an edit.
        #expect(!bar.isRealEdit("Click New"))
        #expect(!bar.isRealEdit("Click New "))
        #expect(bar.isRealEdit("Click New message"))
    }

    @Test func stepCardSitsInTheMiddleOfTheScreen() throws {
        let visible = CGRect(x: 0, y: 25, width: 1440, height: 850)
        let caption = CGSize(width: 660, height: 60)
        // Wherever the shot was taken, and whatever its shape, the card is centred and the shot keeps its size.
        for shot in [CGSize(width: 640, height: 360), CGSize(width: 600, height: 60), CGSize(width: 120, height: 500), CGSize(width: 20, height: 20)] {
            let plan = StepCardPlan.make(shot: shot, visible: visible, captionSize: caption)
            #expect(abs(plan.frame.midX - visible.midX) <= 1)
            #expect(abs(plan.frame.midY - visible.midY) <= 1)
            #expect(plan.imageSize == shot)
            #expect(abs(plan.imageOnScreen.midX - visible.midX) <= 1)
            #expect(visible.contains(plan.frame))
            // Strip, shot and caption row stack without touching.
            let strip = try #require(plan.strip)
            #expect(strip.maxY <= plan.image.minY && plan.image.maxY <= plan.caption.minY)
            #expect(abs(strip.midX - plan.image.midX) <= 1 && abs(plan.caption.midX - plan.image.midX) <= 1)
        }
    }

    @Test func aShotTooBigForTheScreenIsShownSmaller() {
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 875)
        let caption = CGSize(width: 660, height: 60)
        // The whole screen, and shapes wider and taller than it.
        for shot in [visible.size, CGSize(width: 3000, height: 400), CGSize(width: 500, height: 4000)] {
            let plan = StepCardPlan.make(shot: shot, visible: visible, captionSize: caption)
            #expect(plan.imageSize.width < shot.width && plan.imageSize.height < shot.height)
            // Same shape as the screenshot, to within a point of rounding.
            #expect(abs(plan.imageSize.width / plan.imageSize.height - shot.width / shot.height) < 0.02 * shot.width / shot.height + 0.01)
            // The card stays on screen with room under the caption row for a long caption.
            let grown = CGRect(x: plan.frame.minX, y: plan.frame.minY - StepCardPlan.captionGrowth,
                               width: plan.frame.width, height: plan.frame.height + StepCardPlan.captionGrowth)
            #expect(visible.contains(grown))
            #expect(abs(plan.frame.midX - visible.midX) <= 1)
        }
    }

    @Test func withTheToolsOffTheCardIsTheShotAndTheCaption() {
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 875)
        let plan = StepCardPlan.make(shot: CGSize(width: 640, height: 360), visible: visible,
                                     captionSize: CGSize(width: 660, height: 60), showsTools: false)
        #expect(plan.strip == nil)
        #expect(plan.image.minY == 0)
        #expect(abs(plan.frame.midY - visible.midY) <= 1)
    }

    @Test func theScreenshotLandsWhereTheCardShowsIt() {
        // On a second display to the left of the main one (negative coordinates).
        let visible = CGRect(x: -1920, y: 0, width: 1920, height: 1055)
        let plan = StepCardPlan.make(shot: CGSize(width: 800, height: 500), visible: visible, captionSize: CGSize(width: 660, height: 60))
        let landing = plan.imageOnScreen
        #expect(landing.size == plan.imageSize)
        #expect(visible.contains(landing))
        // The shot's top edge on screen is the card's top edge less the strip and the gap.
        #expect(abs(landing.maxY - (plan.frame.maxY - WorkbenchStrip.height - StepCardPlan.stripGap)) < 0.5)
    }

    @Test func waitingGivesUpWhenTheWorkDoesNot() async {
        // Work that never ends must not hold the caller: this is what kept Done waiting on the model.
        let started = Date()
        let finished = await Waiting.finished(within: .milliseconds(150)) {
            try? await Task.sleep(for: .seconds(30))
        }
        #expect(!finished)
        #expect(Date().timeIntervalSince(started) < 2)
        #expect(await Waiting.finished(within: .seconds(5)) {})
    }

    @Test @MainActor func aDeletedGuideIsNotWrittenBack() throws {
        let store = GuideStore(root: FileManager.default.temporaryDirectory.appending(path: "Deleted-\(UUID().uuidString)"))
        let library = GuideLibrary(store: store)
        let doc = library.create(styleID: StyleID.clean, captionMode: .short)
        let step = Step(imageFile: "step-x.png", pixelSize: CGSize(width: 10, height: 10), scale: 1)
        doc.appendStep(step)
        #expect(FileManager.default.fileExists(atPath: store.jsonURL(for: doc.id).path))
        library.delete(doc.id)
        // A caption tidied late, or a blur found late, arrives after the guide was discarded.
        doc.applyCleanup(step.id, short: "Click Save.", full: "Click Save.")
        doc.addBlur(CGRect(x: 0.1, y: 0.1, width: 0.2, height: 0.2), to: step.id)
        #expect(!FileManager.default.fileExists(atPath: store.directory(for: doc.id).path))
        #expect(!library.guides.contains { $0.id == doc.id })
    }

    @Test @MainActor func theLibraryFollowsChangesWithoutRereadingEverything() throws {
        let store = GuideStore(root: FileManager.default.temporaryDirectory.appending(path: "Library-\(UUID().uuidString)"))
        let library = GuideLibrary(store: store)
        let a = library.create(styleID: StyleID.clean, captionMode: .short)
        let b = library.create(styleID: StyleID.clean, captionMode: .short)
        a.setTitle("First")
        b.setTitle("Second")
        #expect(library.guides.map(\.title) == ["Second", "First"])
        // Changing the older guide moves it to the front, with its new title.
        a.setTitle("First, again")
        #expect(library.guides.map(\.title) == ["First, again", "Second"])
        #expect(library.guides.count == 2)
        // What the list holds is what is on disk.
        #expect(Set(store.loadAll().map(\.title)) == ["First, again", "Second"])
    }

    @Test @MainActor func aScreenshotIsHeldUntilItsFileIsWritten() async throws {
        let store = GuideStore(root: FileManager.default.temporaryDirectory.appending(path: "Hold-\(UUID().uuidString)"))
        let library = GuideLibrary(store: store)
        let doc = library.create(styleID: StyleID.clean, captionMode: .short)
        let (_, images) = FixtureFactory.guide(stepCount: 1)
        let image = try #require(images[0])
        let file = store.newImageName()
        let step = Step(imageFile: file, pixelSize: CGSize(width: image.width, height: image.height), scale: 2)
        doc.hold(image, as: file)
        doc.appendStep(step)
        // Shown and exportable before the PNG exists.
        #expect(doc.image(for: step) != nil)
        #expect(!FileManager.default.fileExists(atPath: store.imageURL(doc.guide, step).path))
        let error = await ImageWrites.start(image, as: file, in: store, guideID: doc.id).value
        #expect(error == nil)
        doc.release(file)
        // And read back from disk afterwards.
        let loaded = try #require(doc.image(for: step))
        #expect(loaded.width == image.width && loaded.height == image.height)
        // Dropping the step removes its file and nothing else.
        let other = try store.writeImage(try #require(ImageProcessing.pngData(image)), guideID: doc.id)
        store.removeImage(named: file, guideID: doc.id)
        #expect(!FileManager.default.fileExists(atPath: store.imageURL(guideID: doc.id, file: file).path))
        #expect(FileManager.default.fileExists(atPath: store.imageURL(guideID: doc.id, file: other).path))
    }

    @Test func aGuideCanBeMadeFromImagesAndCaptions() throws {
        let store = GuideStore(root: FileManager.default.temporaryDirectory.appending(path: "Factory-\(UUID().uuidString)"))
        let (_, images) = FixtureFactory.guide(stepCount: 2)
        let pngs = (0..<2).compactMap { images[$0] }.compactMap { ImageProcessing.pngData($0) }
        #expect(pngs.count == 2)
        let guide = try GuideFactory.make(title: " Send an invoice ", images: pngs + [Data("not an image".utf8)],
                                          captions: ["Click New.", "Pick the customer.", "ignored"], store: store)
        #expect(guide.title == "Send an invoice" && guide.steps.count == 2 && guide.layout == "auto")
        #expect(guide.steps.map { $0.caption(.short) } == ["Click New.", "Pick the customer."])
        #expect(store.loadAll().contains { $0.id == guide.id })
        #expect(throws: GuideFactory.Failure.self) {
            try GuideFactory.make(title: "x", images: [Data("nope".utf8)], captions: [], store: store)
        }
    }
}

/// Renders each welcome page to a PNG (layout only: Liquid Glass doesn't draw off screen).
@Suite struct WelcomeTourRender {
    @MainActor @Test func pagesRender() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "welcome-\(UUID().uuidString)")
        let store = GuideStore(root: root.appending(path: "Guides"))
        let app = AppModel(store: store, settings: AppSettings(defaults: UserDefaults(suiteName: "welcome-\(UUID().uuidString)")!))
        let out = FileManager.default.temporaryDirectory.appending(path: "welcome-pages")
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        for page in 0..<6 {
            let png = await SnapshotRunner.snapshotView(WelcomeView(app: app, page: page), size: CGSize(width: 680, height: 560))
            let data = try #require(png.flatMap { Data(base64Encoded: $0) })
            try data.write(to: out.appending(path: "page\(page).png"))
        }
        print("WELCOME-PAGES \(out.path)")
    }
}

/// Use with your assistant: guides land in the folder Quick Shot Guide shares with its helper, and the Claude
/// extension file is built with the helper inside.
@Suite(.disabled("1.2: the helper and the shared app group are off in 1.1 (Features.assistantHelper); needs team signing"))
struct AssistantShareTests {
    @MainActor @Test func guidesReachTheSharedFolder() async throws {
        let shared = try #require(AgentLink.sharedFolder)
        let root = FileManager.default.temporaryDirectory.appending(path: "assist-\(UUID().uuidString)")
        let store = GuideStore(root: root.appending(path: "Guides"))
        let app = AppModel(store: store, settings: AppSettings(defaults: UserDefaults(suiteName: "assist-\(UUID().uuidString)")!))
        _ = try FixtureFactory.install(into: store, stepCount: 3)
        app.library.refresh()
        app.settings.agentAllGuides = true
        let outcome = await app.agentLink.sync()
        print("ASSIST shared=\(shared.path) outcome=\(String(describing: outcome)) error=\(app.agentLink.lastError ?? "-") guides=\(app.library.guides.count)")
        let folders = try FileManager.default.contentsOfDirectory(atPath: shared.path)
        #expect(folders.contains { FileManager.default.fileExists(atPath: shared.appending(path: "\($0)/SKILL.md").path) })
        await app.agentLink.stopSharing()
    }

    @MainActor @Test func claudeExtensionHasTheHelper() throws {
        let mcpb = try Assistant.makeBundle()
        let size = (try FileManager.default.attributesOfItem(atPath: mcpb.path)[.size] as? Int) ?? 0
        #expect(mcpb.pathExtension == "mcpb")
        #expect(size > 10_000)   // the helper binary is inside
    }
}
