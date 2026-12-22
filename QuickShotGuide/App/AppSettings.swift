import Foundation
import Observation
import QuickShotGuideKit
import ServiceManagement
import Carbon.HIToolbox

/// What happens after an export finishes.
enum AfterExport: String, CaseIterable, Identifiable {
    case showInFinder, openFile, doNothing
    var id: String { rawValue }
    var title: String {
        switch self {
        case .showInFinder: String(localized: "Show in Finder")
        case .openFile: String(localized: "Open the file")
        case .doNothing: String(localized: "Do nothing")
        }
    }
}

/// A global keyboard shortcut: a virtual key code plus Carbon modifier flags.
struct Shortcut: Codable, Equatable {
    var keyCode: UInt32
    var carbonModifiers: UInt32

    /// ⌥⇧⌘4: the screenshot shortcut plus Option.
    static let standard = Shortcut(keyCode: UInt32(kVK_ANSI_4), carbonModifiers: UInt32(cmdKey | shiftKey | optionKey))
    /// ⌥⇧⌘R: Record, where every click becomes a step.
    static let record = Shortcut(keyCode: UInt32(kVK_ANSI_R), carbonModifiers: UInt32(cmdKey | shiftKey | optionKey))
    /// ⌥⇧⌘M: Markup Only on and off while a step is being spoken. Settable in Settings.
    static let defaultMarkupOnly = Shortcut(keyCode: UInt32(kVK_ANSI_M), carbonModifiers: UInt32(cmdKey | shiftKey | optionKey))
    /// The Markup Only shortcut in use.
    static var markupOnly: Shortcut { AppModel.shared?.settings.markupOnlyShortcut ?? defaultMarkupOnly }

    var displayString: String {
        var s = ""
        if carbonModifiers & UInt32(controlKey) != 0 { s += "⌃" }
        if carbonModifiers & UInt32(optionKey) != 0 { s += "⌥" }
        if carbonModifiers & UInt32(shiftKey) != 0 { s += "⇧" }
        if carbonModifiers & UInt32(cmdKey) != 0 { s += "⌘" }
        return s + KeyNames.name(for: keyCode)
    }
}

/// Settings kept in UserDefaults. The brand logo lives in Application Support.
@Observable
final class AppSettings {
    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        shortcut = (defaults.data(forKey: "shortcut")).flatMap { try? JSONDecoder().decode(Shortcut.self, from: $0) } ?? .standard
        markupOnlyShortcut = (defaults.data(forKey: "markupOnlyShortcut")).flatMap { try? JSONDecoder().decode(Shortcut.self, from: $0) } ?? .defaultMarkupOnly
        defaultStyleID = defaults.string(forKey: "defaultStyleID") ?? StyleID.clean
        captionMode = CaptionMode(rawValue: defaults.string(forKey: "captionMode") ?? "") ?? .short
        paperSize = PaperSize(rawValue: defaults.string(forKey: "paperSize") ?? "") ?? (Locale.current.region?.identifier == "US" ? .usLetter : .a4)
        orientation = PageOrientation(rawValue: defaults.string(forKey: "orientation") ?? "")
            ?? (defaults.bool(forKey: "landscape") ? .landscape : .automatic)
        autoSave = defaults.bool(forKey: "autoSave")
        showWorkbench = defaults.object(forKey: "showWorkbench") as? Bool ?? true
        autoBlur = defaults.object(forKey: "autoBlur") as? Bool ?? true
        shootOnEveryClick = defaults.bool(forKey: "shootOnEveryClick")
        loopSteps = defaults.object(forKey: "loopSteps") as? Bool ?? true
        keepInDock = defaults.bool(forKey: "keepInDock")
        snapMarks = defaults.object(forKey: "snapMarks") as? Bool ?? true
        spokenMarkup = defaults.object(forKey: "spokenMarkup") as? Bool ?? true
        autoMark = AutoMark(rawValue: defaults.string(forKey: "autoMark") ?? "") ?? .box
        presets = (defaults.data(forKey: "presets")).flatMap { try? JSONDecoder().decode([LookPreset].self, from: $0) } ?? []
        markColorHex = defaults.string(forKey: "markColorHex") ?? ""
        blurStyle = BlurStyle(rawValue: defaults.string(forKey: "blurStyle") ?? "") ?? .soft
        autoSaveBookmark = defaults.data(forKey: "autoSaveBookmark")
        agentBookmark = defaults.data(forKey: "agentBookmark")
        agentGuideIDs = defaults.stringArray(forKey: "agentGuideIDs") ?? []
        agentAllGuides = defaults.bool(forKey: "agentAllGuides")
        afterExport = AfterExport(rawValue: defaults.string(forKey: "afterExport") ?? "") ?? .showInFinder
        startListening = defaults.object(forKey: "startListening") as? Bool ?? true
        cleanupEnabled = defaults.object(forKey: "cleanupEnabled") as? Bool ?? true
        dictationLanguage = defaults.string(forKey: "dictationLanguage") ?? ""
        showPointer = defaults.bool(forKey: "showPointer")
        hasSeenWelcome = defaults.bool(forKey: "hasSeenWelcome")
        brandAccentHex = defaults.string(forKey: "brandAccent") ?? "2F6FEB"
        brandFont = defaults.string(forKey: "brandFont").map { FontFamily(rawValue: $0) } ?? .inter
        brandFooter = defaults.string(forKey: "brandFooter") ?? ""
    }

    var shortcut: Shortcut { didSet { defaults.set(try? JSONEncoder().encode(shortcut), forKey: "shortcut") } }
    var markupOnlyShortcut: Shortcut { didSet { defaults.set(try? JSONEncoder().encode(markupOnlyShortcut), forKey: "markupOnlyShortcut") } }
    var defaultStyleID: String { didSet { defaults.set(defaultStyleID, forKey: "defaultStyleID") } }
    var captionMode: CaptionMode { didSet { defaults.set(captionMode.rawValue, forKey: "captionMode") } }
    var paperSize: PaperSize { didSet { defaults.set(paperSize.rawValue, forKey: "paperSize") } }
    /// Which way PDF pages face. Automatic turns them sideways when most pictures are wide.
    var orientation: PageOrientation { didSet { defaults.set(orientation.rawValue, forKey: "orientation") } }
    /// Show the markup tools over each new screenshot while you caption it.
    var showWorkbench: Bool { didSet { defaults.set(showWorkbench, forKey: "showWorkbench") } }
    /// Blur email addresses, phone numbers and card numbers found in new screenshots.
    var autoBlur: Bool { didSet { defaults.set(autoBlur, forKey: "autoBlur") } }
    /// New Guide starts auto capture: every click in another app becomes a step.
    var shootOnEveryClick: Bool { didSet { defaults.set(shootOnEveryClick, forKey: "shootOnEveryClick") } }
    /// After a step is saved the crosshair comes straight back for the next one.
    var loopSteps: Bool { didSet { defaults.set(loopSteps, forKey: "loopSteps") } }
    /// Quick Shot Guide keeps a Dock icon even with no window open. Off: it lives in the menu bar only.
    var keepInDock: Bool { didSet { defaults.set(keepInDock, forKey: "keepInDock") } }
    /// A box, circle or highlight drawn round something Quick Shot Guide found in the shot tightens to it.
    var snapMarks: Bool { didSet { defaults.set(snapMarks, forKey: "snapMarks") } }
    /// Markup said out loud ("circle Save in red, blur the email") is drawn and taken out of the caption.
    var spokenMarkup: Bool { didSet { defaults.set(spokenMarkup, forKey: "spokenMarkup") } }
    /// The mark added by itself to the thing a step names ("Tap Refund"); `.off` adds none.
    var autoMark: AutoMark { didSet { defaults.set(autoMark.rawValue, forKey: "autoMark") } }
    /// How this person likes their marks, for spoken markup.
    var markPreferences: MarkPreferences { MarkPreferences(auto: autoMark, colorHex: markColorHex, spoken: spokenMarkup) }
    /// The person's own presets (Pro). The built-in ones are in `LookPreset.builtIn`.
    var presets: [LookPreset] { didSet { defaults.set(try? JSONEncoder().encode(presets), forKey: "presets") } }
    /// The colour for new marks, as six hex digits; empty means the look's own mark colour.
    var markColorHex: String { didSet { defaults.set(markColorHex, forKey: "markColorHex") } }
    /// How new blurs are hidden.
    var blurStyle: BlurStyle { didSet { defaults.set(blurStyle.rawValue, forKey: "blurStyle") } }
    /// Keep a PDF of every guide in the chosen folder.
    var autoSave: Bool { didSet { defaults.set(autoSave, forKey: "autoSave") } }
    /// Security-scoped bookmark to the folder for automatic PDFs.
    var autoSaveBookmark: Data? { didSet { defaults.set(autoSaveBookmark, forKey: "autoSaveBookmark") } }
    /// The agent's skills folder, as a security-scoped bookmark; nil until one is chosen.
    var agentBookmark: Data? { didSet { defaults.set(agentBookmark, forKey: "agentBookmark") } }
    /// The guides switched on for the agent, by ID.
    var agentGuideIDs: [String] { didSet { defaults.set(agentGuideIDs, forKey: "agentGuideIDs") } }
    /// Use with Claude: every guide, new ones too, goes to the agent folder.
    var agentAllGuides: Bool { didSet { defaults.set(agentAllGuides, forKey: "agentAllGuides") } }
    var afterExport: AfterExport { didSet { defaults.set(afterExport.rawValue, forKey: "afterExport") } }
    var startListening: Bool { didSet { defaults.set(startListening, forKey: "startListening") } }
    var cleanupEnabled: Bool { didSet { defaults.set(cleanupEnabled, forKey: "cleanupEnabled") } }
    /// Empty means "the Mac's language if supported, else English (US)".
    var dictationLanguage: String { didSet { defaults.set(dictationLanguage, forKey: "dictationLanguage") } }
    var showPointer: Bool { didSet { defaults.set(showPointer, forKey: "showPointer") } }
    var hasSeenWelcome: Bool { didSet { defaults.set(hasSeenWelcome, forKey: "hasSeenWelcome") } }
    var brandAccentHex: String { didSet { defaults.set(brandAccentHex, forKey: "brandAccent") } }
    var brandFont: FontFamily { didSet { defaults.set(brandFont.rawValue, forKey: "brandFont") } }
    var brandFooter: String { didSet { defaults.set(brandFooter, forKey: "brandFooter") } }
    /// Bumped when the logo file changes so views reload it.
    var logoVersion = 0

    // MARK: Open at login

    private var loginTick = 0

    var openAtLogin: Bool {
        get { _ = loginTick; return SMAppService.mainApp.status == .enabled }
        set {
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                // Shown as unchanged: the toggle reads the real status back.
            }
            loginTick += 1
        }
    }

    // MARK: Brand

    static var logoURL: URL? {
        (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))?
            .appending(path: "Brand Logo.png")
    }

    var logoPNG: Data? {
        _ = logoVersion
        return Self.logoURL.flatMap { try? Data(contentsOf: $0) }
    }

    func setLogo(from url: URL) throws {
        guard let image = ImageProcessing.load(url: url) else { throw CocoaError(.fileReadCorruptFile) }
        let small = ImageProcessing.downsample(image, toFit: CGSize(width: 960, height: 320))
        guard let png = ImageProcessing.pngData(small), let dest = Self.logoURL else { throw CocoaError(.fileWriteUnknown) }
        try png.write(to: dest, options: .atomic)
        logoVersion += 1
    }

    func removeLogo() {
        if let url = Self.logoURL { try? FileManager.default.removeItem(at: url) }
        logoVersion += 1
    }

    var brand: Brand {
        Brand(accent: RGBA(hex: brandAccentHex), font: brandFont, footerText: brandFooter, logoPNG: logoPNG)
    }

    /// The locale for dictation: the setting, else the Mac's language, else English (US).
    var dictationLocale: Locale {
        dictationLanguage.isEmpty ? Locale.current : Locale(identifier: dictationLanguage)
    }
}

/// Printable names for virtual key codes (US layout; enough for shortcut display).
enum KeyNames {
    static func name(for keyCode: UInt32) -> String {
        let table: [Int: String] = [
            kVK_ANSI_A: "A", kVK_ANSI_B: "B", kVK_ANSI_C: "C", kVK_ANSI_D: "D", kVK_ANSI_E: "E", kVK_ANSI_F: "F",
            kVK_ANSI_G: "G", kVK_ANSI_H: "H", kVK_ANSI_I: "I", kVK_ANSI_J: "J", kVK_ANSI_K: "K", kVK_ANSI_L: "L",
            kVK_ANSI_M: "M", kVK_ANSI_N: "N", kVK_ANSI_O: "O", kVK_ANSI_P: "P", kVK_ANSI_Q: "Q", kVK_ANSI_R: "R",
            kVK_ANSI_S: "S", kVK_ANSI_T: "T", kVK_ANSI_U: "U", kVK_ANSI_V: "V", kVK_ANSI_W: "W", kVK_ANSI_X: "X",
            kVK_ANSI_Y: "Y", kVK_ANSI_Z: "Z", kVK_ANSI_0: "0", kVK_ANSI_1: "1", kVK_ANSI_2: "2", kVK_ANSI_3: "3",
            kVK_ANSI_4: "4", kVK_ANSI_5: "5", kVK_ANSI_6: "6", kVK_ANSI_7: "7", kVK_ANSI_8: "8", kVK_ANSI_9: "9",
            kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7",
            kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12", kVK_Space: "Space",
            kVK_ANSI_Minus: "-", kVK_ANSI_Equal: "=", kVK_ANSI_LeftBracket: "[", kVK_ANSI_RightBracket: "]",
            kVK_ANSI_Semicolon: ";", kVK_ANSI_Quote: "'", kVK_ANSI_Comma: ",", kVK_ANSI_Period: ".", kVK_ANSI_Slash: "/",
            kVK_ANSI_Backslash: "\\", kVK_ANSI_Grave: "`",
        ]
        return table[Int(keyCode)] ?? "#\(keyCode)"
    }

    /// The key equivalent character for menus, if the key has one.
    static func menuKey(for keyCode: UInt32) -> String {
        let n = name(for: keyCode)
        return n.count == 1 ? n.lowercased() : ""
    }
}
