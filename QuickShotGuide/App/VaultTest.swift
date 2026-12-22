import AppKit
import QuickShotGuideKit

/// `--self-test vault`: the auto-save folder as a Markdown vault, through AutoSaver's real save. Writes into
/// SelfTest/vault-out in the container, renames the guide, and checks that the old files go and that a file
/// someone else put in the images folder stays.
enum VaultTest {
    @MainActor
    static func run() async -> [String: Any] {
        let fm = FileManager.default
        guard let support = try? fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true) else {
            return ["pass": false, "reason": "no Application Support"]
        }
        let out = support.appending(path: "SelfTest/vault-out")
        try? fm.removeItem(at: out)
        try? fm.createDirectory(at: out, withIntermediateDirectories: true)
        let root = fm.temporaryDirectory.appending(path: "VaultTest-\(UUID().uuidString)")
        let store = GuideStore(root: root)
        let defaults = UserDefaults(suiteName: "QuickShotGuideVaultTest") ?? .standard
        defaults.removePersistentDomain(forName: "QuickShotGuideVaultTest")
        let settings = AppSettings(defaults: defaults)
        settings.autoSave = true
        let app = AppModel(store: store, settings: settings)
        AppModel.shared = app
        app.autoSaver.testFolder = out
        guard var first = try? FixtureFactory.install(into: store, stepCount: 3), var other = try? FixtureFactory.install(into: store, stepCount: 2) else {
            return ["pass": false, "reason": "no fixture"]
        }
        other.title = "Set Up Billing"
        try? store.save(other)
        first.title = "Send an Invoice"
        first.tags = ["finance"]
        first.steps[0].full = "Click Invoices.\n- See [[Set Up Billing]] first.\nTip: Hold Option."
        first.steps[0].blurs = [CGRect(x: 0.1, y: 0.1, width: 0.4, height: 0.2)]
        try? store.save(first)
        app.library.refresh()
        guard let doc = app.library.document(for: first.id) else { return ["pass": false, "reason": "no document"] }
        let saved = app.autoSaver.saveNow(doc)
        var result: [String: Any] = ["pdf": saved?.lastPathComponent ?? ""]
        func listing() -> [String] {
            (fm.enumerator(atPath: out.path)?.allObjects as? [String] ?? []).sorted()
        }
        result["afterSave"] = listing()
        let md = (try? String(contentsOf: out.appending(path: "Send an Invoice.md"), encoding: .utf8)) ?? ""
        result["markdown"] = md
        // Someone else's file in the images folder, then a rename.
        try? Data("mine".utf8).write(to: out.appending(path: "Send an Invoice images/my-notes.txt"))
        doc.setTitle("Send a Weekly Invoice")
        _ = app.autoSaver.saveNow(doc)
        result["afterRename"] = listing()
        let after = listing()
        let ok = md.contains("tags:\n  - \"finance\"") && md.contains("> [!tip]") && md.contains("## Related\n- [[Set Up Billing]]")
            && after.contains("Send a Weekly Invoice.md") && !after.contains("Send an Invoice.md")
            && after.contains("Send an Invoice images/my-notes.txt") && !after.contains("Send an Invoice images/step-01.png")
            && after.contains("Send a Weekly Invoice images/step-01.png")
        result["pass"] = ok && saved != nil
        result["folder"] = out.path
        return result
    }
}
