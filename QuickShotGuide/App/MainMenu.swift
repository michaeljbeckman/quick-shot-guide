import AppKit
import QuickShotGuideKit

/// Selectors the menus send down the responder chain. Guide commands are handled by
/// `GuideWindowController`; app commands by `AppDelegate`.
@objc protocol QuickShotGuideActions {
    @objc optional func newGuide(_ sender: Any?)
    @objc optional func record(_ sender: Any?)
    @objc optional func showAllGuides(_ sender: Any?)
    @objc optional func showQuickShotGuideSettings(_ sender: Any?)
    @objc optional func showWelcome(_ sender: Any?)
    @objc optional func showQuickShotGuideHelp(_ sender: Any?)
    @objc optional func contactSupport(_ sender: Any?)
    @objc optional func showPrivacyPolicy(_ sender: Any?)
    @objc optional func openRecentGuide(_ sender: Any?)

    @objc optional func renameGuide(_ sender: Any?)
    @objc optional func checkGuide(_ sender: Any?)
    @objc optional func duplicateGuide(_ sender: Any?)
    @objc optional func deleteGuide(_ sender: Any?)
    @objc optional func exportPDF(_ sender: Any?)
    @objc optional func exportPowerPoint(_ sender: Any?)
    @objc optional func shareGuide(_ sender: Any?)
    @objc optional func printGuide(_ sender: Any?)

    @objc optional func addStep(_ sender: Any?)
    @objc optional func retakeScreenshot(_ sender: Any?)
    @objc optional func dictateCaptionAgain(_ sender: Any?)
    @objc optional func useWhatISaid(_ sender: Any?)
    @objc optional func cleanUpCaption(_ sender: Any?)
    @objc optional func blurArea(_ sender: Any?)
    @objc optional func removeBlur(_ sender: Any?)
    @objc optional func chooseMarkTool(_ sender: Any?)
    @objc optional func removeMarkup(_ sender: Any?)
    @objc optional func moveStepUp(_ sender: Any?)
    @objc optional func moveStepDown(_ sender: Any?)
    @objc optional func deleteStep(_ sender: Any?)

    @objc optional func chooseStyle(_ sender: Any?)
    @objc optional func chooseCaptions(_ sender: Any?)
    @objc optional func choosePaperSize(_ sender: Any?)
    @objc optional func chooseOrientation(_ sender: Any?)

    @objc optional func togglePreview(_ sender: Any?)
    @objc optional func zoomInPreview(_ sender: Any?)
    @objc optional func zoomOutPreview(_ sender: Any?)
    @objc optional func actualSizePreview(_ sender: Any?)
}

enum MenuTag {
    // Style tags 100... match StyleID order; captions 11/12; paper 21/22.
    static let styleBase = 100
    static let captionsShort = 11
    static let captionsFull = 12
    static let paperLetter = 21
    static let paperA4 = 22
    static let portrait = 23
    static let landscape = 24
    static let orientationAutomatic = 32
    static func orientation(_ tag: Int) -> PageOrientation {
        tag == landscape ? .landscape : tag == portrait ? .portrait : .automatic
    }
    // Markup tools 31...38 match MarkKind.allCases order.
    static let markBase = 31
}

enum MainMenu {
    static func build(shortcut: Shortcut, openRecentDelegate: NSMenuDelegate) -> NSMenu {
        let main = NSMenu()

        // Quick Shot Guide
        let app = submenu(main, "Quick Shot Guide")
        app.addItem(withTitle: String(localized: "About Quick Shot Guide"), action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: String(localized: "Settings…"), action: #selector(QuickShotGuideActions.showQuickShotGuideSettings(_:)), keyEquivalent: ",")
        app.addItem(.separator())
        app.addItem(withTitle: String(localized: "Hide Quick Shot Guide"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let others = app.addItem(withTitle: String(localized: "Hide Others"), action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        others.keyEquivalentModifierMask = [.command, .option]
        app.addItem(.separator())
        app.addItem(withTitle: String(localized: "Quit Quick Shot Guide"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        // File
        let file = submenu(main, String(localized: "File"))
        let record = file.addItem(withTitle: String(localized: "Record"), action: #selector(QuickShotGuideActions.record(_:)), keyEquivalent: "r")
        record.keyEquivalentModifierMask = [.command, .option, .shift]
        file.addItem(withTitle: String(localized: "New Guide"), action: #selector(QuickShotGuideActions.newGuide(_:)), keyEquivalent: "n")
        let recentItem = file.addItem(withTitle: String(localized: "Open Recent"), action: nil, keyEquivalent: "")
        let recent = NSMenu(title: String(localized: "Open Recent"))
        recent.delegate = openRecentDelegate
        recentItem.submenu = recent
        file.addItem(withTitle: String(localized: "All Guides"), action: #selector(QuickShotGuideActions.showAllGuides(_:)), keyEquivalent: "o")
        file.addItem(.separator())
        file.addItem(withTitle: String(localized: "Close"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        file.addItem(withTitle: String(localized: "Rename…"), action: #selector(QuickShotGuideActions.renameGuide(_:)), keyEquivalent: "")
        if Features.checkGuide {
            file.addItem(withTitle: String(localized: "Check This Guide…"), action: #selector(QuickShotGuideActions.checkGuide(_:)), keyEquivalent: "")
        }
        file.addItem(withTitle: String(localized: "Duplicate"), action: #selector(QuickShotGuideActions.duplicateGuide(_:)), keyEquivalent: "")
        file.addItem(withTitle: String(localized: "Delete Guide…"), action: #selector(QuickShotGuideActions.deleteGuide(_:)), keyEquivalent: "")
        file.addItem(.separator())
        file.addItem(withTitle: String(localized: "Export as PDF…"), action: #selector(QuickShotGuideActions.exportPDF(_:)), keyEquivalent: "e")
        let pptx = file.addItem(withTitle: String(localized: "Export as PowerPoint…"), action: #selector(QuickShotGuideActions.exportPowerPoint(_:)), keyEquivalent: "e")
        pptx.keyEquivalentModifierMask = [.command, .shift]
        file.addItem(withTitle: String(localized: "Share…"), action: #selector(QuickShotGuideActions.shareGuide(_:)), keyEquivalent: "")
        file.addItem(.separator())
        file.addItem(withTitle: String(localized: "Print…"), action: #selector(QuickShotGuideActions.printGuide(_:)), keyEquivalent: "p")

        // Edit (the system adds Dictation and Emoji & Symbols)
        let edit = submenu(main, String(localized: "Edit"))
        edit.addItem(withTitle: String(localized: "Undo"), action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: String(localized: "Redo"), action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: String(localized: "Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: String(localized: "Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: String(localized: "Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: String(localized: "Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        // Step
        let step = submenu(main, String(localized: "Step"))
        let add = step.addItem(withTitle: String(localized: "Add Step"), action: #selector(QuickShotGuideActions.addStep(_:)),
                               keyEquivalent: KeyNames.menuKey(for: shortcut.keyCode))
        add.keyEquivalentModifierMask = shortcut.menuModifiers
        add.identifier = NSUserInterfaceItemIdentifier("addStep")
        step.addItem(withTitle: String(localized: "Retake Screenshot"), action: #selector(QuickShotGuideActions.retakeScreenshot(_:)), keyEquivalent: "r")
        step.addItem(withTitle: String(localized: "Dictate Caption Again"), action: #selector(QuickShotGuideActions.dictateCaptionAgain(_:)), keyEquivalent: "d")
        step.addItem(.separator())
        step.addItem(withTitle: String(localized: "Use What I Said"), action: #selector(QuickShotGuideActions.useWhatISaid(_:)), keyEquivalent: "")
        step.addItem(withTitle: String(localized: "Clean Up Caption"), action: #selector(QuickShotGuideActions.cleanUpCaption(_:)), keyEquivalent: "")
        step.addItem(.separator())
        step.addItem(withTitle: String(localized: "Blur Area"), action: #selector(QuickShotGuideActions.blurArea(_:)), keyEquivalent: "b")
        step.addItem(withTitle: String(localized: "Remove Blur"), action: #selector(QuickShotGuideActions.removeBlur(_:)), keyEquivalent: "")
        step.addItem(.separator())
        let markNames = [String(localized: "Arrow"), String(localized: "Box"), String(localized: "Circle"), String(localized: "Highlight"),
                         String(localized: "Click Marker"), String(localized: "Number"), String(localized: "Text"), String(localized: "Spotlight")]
        for (i, name) in markNames.enumerated() {   // same order as MarkKind.allCases
            step.addItem(withTitle: name, action: #selector(QuickShotGuideActions.chooseMarkTool(_:)), keyEquivalent: "").tag = MenuTag.markBase + i
        }
        step.addItem(withTitle: String(localized: "Remove Markup"), action: #selector(QuickShotGuideActions.removeMarkup(_:)), keyEquivalent: "")
        step.addItem(.separator())
        let up = step.addItem(withTitle: String(localized: "Move Up"), action: #selector(QuickShotGuideActions.moveStepUp(_:)),
                              keyEquivalent: String(Character(UnicodeScalar(NSUpArrowFunctionKey)!)))
        up.keyEquivalentModifierMask = [.command, .option]
        let down = step.addItem(withTitle: String(localized: "Move Down"), action: #selector(QuickShotGuideActions.moveStepDown(_:)),
                                keyEquivalent: String(Character(UnicodeScalar(NSDownArrowFunctionKey)!)))
        down.keyEquivalentModifierMask = [.command, .option]
        step.addItem(withTitle: String(localized: "Delete Step"), action: #selector(QuickShotGuideActions.deleteStep(_:)),
                     keyEquivalent: String(Character(UnicodeScalar(NSBackspaceCharacter)!)))

        // Format
        let format = submenu(main, String(localized: "Format"))
        let styleNames = [String(localized: "Style: Clean"), String(localized: "Style: Midnight"),
                          String(localized: "Style: Blueprint"), String(localized: "Style: Paper"),
                          String(localized: "Style: Slate"), String(localized: "Style: Terminal"),
                          String(localized: "Style: Pop"), String(localized: "Style: Checklist"),
                          String(localized: "Style: Cheat Sheet"), String(localized: "Style: Handbook"),
                          String(localized: "Style: Big Type"), String(localized: "Style: Your Brand")]   // same order as StyleID.all
        for (i, name) in styleNames.enumerated() {
            if i == 7 || i == 11 { format.addItem(.separator()) }   // colour styles | layout styles | Your Brand
            let item = format.addItem(withTitle: name, action: #selector(QuickShotGuideActions.chooseStyle(_:)),
                                      keyEquivalent: i < 9 ? "\(i + 1)" : "")
            item.tag = MenuTag.styleBase + i
        }
        format.addItem(.separator())
        format.addItem(withTitle: String(localized: "Captions: Short Steps"), action: #selector(QuickShotGuideActions.chooseCaptions(_:)), keyEquivalent: "").tag = MenuTag.captionsShort
        format.addItem(withTitle: String(localized: "Captions: Full Sentences"), action: #selector(QuickShotGuideActions.chooseCaptions(_:)), keyEquivalent: "").tag = MenuTag.captionsFull
        format.addItem(.separator())
        format.addItem(withTitle: String(localized: "Paper Size: US Letter"), action: #selector(QuickShotGuideActions.choosePaperSize(_:)), keyEquivalent: "").tag = MenuTag.paperLetter
        format.addItem(withTitle: String(localized: "Paper Size: A4"), action: #selector(QuickShotGuideActions.choosePaperSize(_:)), keyEquivalent: "").tag = MenuTag.paperA4
        format.addItem(.separator())
        format.addItem(withTitle: String(localized: "Automatic Orientation"), action: #selector(QuickShotGuideActions.chooseOrientation(_:)), keyEquivalent: "").tag = MenuTag.orientationAutomatic
        format.addItem(withTitle: String(localized: "Portrait"), action: #selector(QuickShotGuideActions.chooseOrientation(_:)), keyEquivalent: "").tag = MenuTag.portrait
        format.addItem(withTitle: String(localized: "Landscape"), action: #selector(QuickShotGuideActions.chooseOrientation(_:)), keyEquivalent: "").tag = MenuTag.landscape

        // View
        let view = submenu(main, String(localized: "View"))
        let hide = view.addItem(withTitle: String(localized: "Hide Preview"), action: #selector(QuickShotGuideActions.togglePreview(_:)), keyEquivalent: "p")
        hide.keyEquivalentModifierMask = [.command, .option]
        view.addItem(.separator())
        view.addItem(withTitle: String(localized: "Zoom In"), action: #selector(QuickShotGuideActions.zoomInPreview(_:)), keyEquivalent: "+")
        view.addItem(withTitle: String(localized: "Zoom Out"), action: #selector(QuickShotGuideActions.zoomOutPreview(_:)), keyEquivalent: "-")
        view.addItem(withTitle: String(localized: "Actual Size"), action: #selector(QuickShotGuideActions.actualSizePreview(_:)), keyEquivalent: "0")
        view.addItem(.separator())
        let full = view.addItem(withTitle: String(localized: "Enter Full Screen"), action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f")
        full.keyEquivalentModifierMask = [.command, .control]

        // Window
        let window = submenu(main, String(localized: "Window"))
        window.addItem(withTitle: String(localized: "Minimize"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        window.addItem(withTitle: String(localized: "Zoom"), action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        window.addItem(.separator())
        window.addItem(withTitle: String(localized: "Bring All to Front"), action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
        NSApp.windowsMenu = window

        // Help
        let help = submenu(main, String(localized: "Help"))
        help.addItem(withTitle: String(localized: "Quick Shot Guide Help"), action: #selector(QuickShotGuideActions.showQuickShotGuideHelp(_:)), keyEquivalent: "?")
        help.addItem(withTitle: String(localized: "Show Welcome…"), action: #selector(QuickShotGuideActions.showWelcome(_:)), keyEquivalent: "")
        help.addItem(.separator())
        help.addItem(withTitle: String(localized: "Contact Support"), action: #selector(QuickShotGuideActions.contactSupport(_:)), keyEquivalent: "")
        help.addItem(withTitle: String(localized: "Privacy Policy"), action: #selector(QuickShotGuideActions.showPrivacyPolicy(_:)), keyEquivalent: "")
        NSApp.helpMenu = help

        return main
    }

    @discardableResult
    private static func submenu(_ main: NSMenu, _ title: String) -> NSMenu {
        let item = main.addItem(withTitle: title, action: nil, keyEquivalent: "")
        let menu = NSMenu(title: title)
        item.submenu = menu
        return menu
    }
}
