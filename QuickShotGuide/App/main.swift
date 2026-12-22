import AppKit
import QuickShotGuideKit

// `Quick Shot Guide --self-test capture|dictation|cleanup|export [--no-prompt]` runs one real path,
// prints a JSON result and quits. See Tools/self-test.sh.
let arguments = CommandLine.arguments
let application = NSApplication.shared

if let i = arguments.firstIndex(of: "--self-test"), arguments.indices.contains(i + 1) {
    let runner = SelfTestRunner(test: arguments[i + 1], prompt: !arguments.contains("--no-prompt"))
    application.delegate = runner
    application.setActivationPolicy(.accessory)
    application.run()
} else if NSClassFromString("XCTestCase") != nil || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
    // Hosting unit tests: a quiet app with a temporary library.
    let root = FileManager.default.temporaryDirectory.appending(path: "QuickShotGuideTests-\(UUID().uuidString)")
    AppModel.shared = AppModel(store: GuideStore(root: root), settings: AppSettings(defaults: UserDefaults(suiteName: "QuickShotGuideTests") ?? .standard))
    application.setActivationPolicy(.accessory)
    application.run()
} else {
    let store: GuideStore
    do {
        store = try GuideStore.appDefault()
    } catch {
        store = GuideStore(root: FileManager.default.temporaryDirectory)
    }
    AppModel.shared = AppModel(store: store)
    let delegate = AppDelegate()
    application.delegate = delegate
    // Menu bar only, unless the person asked to keep Quick Shot Guide in the Dock.
    application.setActivationPolicy(AppModel.shared?.settings.keepInDock == true ? .regular : .accessory)
    application.run()
}
