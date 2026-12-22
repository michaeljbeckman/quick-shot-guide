import AppKit
import SwiftUI
import QuickShotGuideKit

/// `--self-test film`: Quick Shot Guide's own windows, drawn frame by frame (invisibly, as `snapshots` does),
/// for the Mac film on the website. Three steps are taken and said, the guide fills in, and looks are
/// tried. Each frame is the app's real view in a real state; the cut is made by Marketing/film/cut-mac.py.
/// `--self-test ramble`: spoken sentences through Smart Steps (the on-device model), to quote real output.
enum FilmRunner {
    static func ramble() async -> [String: Any] {
        let said = [
            "Okay so, um, go to invoices and hit new invoice, then put in the customer's name, the date fills itself in. Oh, and you can just duplicate last week's if nothing changed. Just don't send it before you've checked the total, we've had that happen.",
            "So you open Crewboard, tap requests, it's the first thing at the top, then tap the time off one you want, check the dates and hit approve. And make sure somebody's covering the shift, you can see that under schedule.",
            "Alright, for the office wifi you go into settings, tap wifi, and pick Northside Staff, not the guest one. The password's on your welcome sheet, and if it doesn't take, forget the network and try again.",
        ]
        var rows: [[String: Any]] = []
        for s in said {
            let r = await CaptionCleaner.clean(s, useModel: true)
            rows.append(["said": s, "short": r.short, "full": r.full, "source": r.source.rawValue])
        }
        return ["pass": rows.allSatisfy { ($0["source"] as? String) == "model" },
                "appleIntelligence": CaptionCleaner.unavailableReason ?? "available", "rows": rows]
    }

    static func run() async -> [String: Any] {
        var frames: [[String: Any]] = []
        func add(_ name: String, _ hold: Double, _ png: String?, kind: String) {
            if let png { frames.append(["name": name, "hold": hold, "kind": kind, "png": png]) }
        }
        let root = FileManager.default.temporaryDirectory.appending(path: "Film-\(UUID().uuidString)")
        let store = GuideStore(root: root)
        let defaults = UserDefaults(suiteName: "QuickShotGuideFilm") ?? .standard
        defaults.removePersistentDomain(forName: "QuickShotGuideFilm")
        let settings = AppSettings(defaults: defaults)
        settings.hasSeenWelcome = true
        let app = AppModel(store: store, settings: settings)
        AppModel.shared = app
        NSApp.setActivationPolicy(.regular)
        guard var guide = try? FixtureFactory.install(into: store, stepCount: 6) else {
            return ["pass": false, "reason": "couldn't install the fixture guide"]
        }
        // The same weekly-invoice story as the store pictures. What was said, then what Quick Shot Guide wrote.
        let story: [(Int, String, String)] = [
            (2, "Uh so here in Ledgerly you click Invoices at the top, like, the second tab.", "In Ledgerly, click Invoices."),
            (3, "Click New Invoice and and fill in the customer name, the date fills in by itself.", "Click New Invoice and fill in the customer name."),
            (0, "Okay so um first you're gonna click the new message button, it's the little pencil up in the top left.", "In Harbor Mail, click New Message."),
            (1, "And then just type the person's email address in the To field, uh, the one at the top.", "Type the client’s email address in the To field."),
            (4, "If it happens every week, click Repeat and choose Every Week from the list.", "In Sundial Calendar, click Repeat and choose Every Week so you’re reminded."),
        ]
        guide.steps = story.map { i, _, words in
            var step = guide.steps[i]; step.short = words; step.full = words; return step
        }
        guide.title = "Send a Weekly Invoice"
        guide.layout = GuideLayout.auto.rawValue
        try? store.save(guide)
        app.library.refresh()
        app.windows.openGuide(guide.id)
        guard let controller = app.windows.guideController(for: NSApp.windows.first { $0.title == guide.displayTitle }) ?? app.windows.keyGuideController,
              let window = controller.window else {
            return ["pass": false, "reason": "guide window didn't open"]
        }
        SnapshotRunner.hide(window)
        try? await Task.sleep(for: .seconds(2.5))
        let doc = controller.guideDocument
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)

        // 1. Three steps: the card in the middle of the screen, the words arriving, then the step Quick Shot Guide wrote.
        for n in 0..<3 {
            let step = doc.guide.steps[n]
            guard let shot = doc.image(for: step) else { continue }
            let w = min(step.pointSize.width, 720)
            let size = CGSize(width: w, height: w * step.pointSize.height / step.pointSize.width)
            let bar = CaptionBarModel(stepNumber: n + 1, dictation: DictationService(), locale: .current, floating: true)
            let card = StepCardPanel(workbench: WorkbenchModel(doc: doc, stepID: step.id, original: shot), caption: bar, shot: size, visible: screen)
            SnapshotRunner.hide(card)
            let words = story[n].1.split(separator: " ")
            let beats = 5
            for b in 1...beats {
                let upto = max(1, words.count * b / beats)
                bar.userTyped(words.prefix(upto).joined(separator: " "))
                try? await Task.sleep(for: .seconds(0.5))
                add("step\(n + 1)-said-\(b)", 0.34, SnapshotRunner.snapshot(card), kind: "card")
            }
            bar.userTyped(story[n].2)
            try? await Task.sleep(for: .seconds(0.6))
            add("step\(n + 1)-wrote", 1.5, SnapshotRunner.snapshot(card), kind: "card")
            card.orderOut(nil)
        }

        // 2. The guide, step by step.
        for (i, step) in doc.guide.steps.enumerated() {
            doc.selectedStepID = step.id
            try? await Task.sleep(for: .seconds(1.0))
            add("guide-\(i + 1)", i == 0 ? 1.4 : 0.75, SnapshotRunner.snapshot(window), kind: "window")
        }

        // 3. Pick a Look: the same guide in four looks.
        app.windows.showLook(guide.id)
        if let w = NSApp.windows.first(where: { $0.title == String(localized: "Pick a Look") }) {
            SnapshotRunner.hide(w)
            try? await Task.sleep(for: .seconds(2.5))
            let looks = [StyleID.clean, StyleID.midnight, StyleID.paper, StyleID.blueprint]
            for (i, look) in looks.enumerated() {
                (app.library.document(for: guide.id) ?? doc).setStyle(look)
                try? await Task.sleep(for: .seconds(1.6))
                add("look-\(i + 1)", i == looks.count - 1 ? 2.0 : 1.1, SnapshotRunner.snapshot(w), kind: "window")
            }
            w.orderOut(nil)
        }
        for w in NSApp.windows where w.isVisible { w.orderOut(nil) }
        return ["pass": frames.count >= 20, "frames": frames]
    }
}
