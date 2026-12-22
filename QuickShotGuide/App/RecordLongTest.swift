import AppKit
import QuickShotGuideKit

/// `--self-test record-long`: build 43 stress. A 120-click Record session over the fixture screenshots (made-up
/// apps) through Record's real step path: long rambling talk, silent clicks, emoji, secrets said aloud, markup,
/// "undo that" storms, a title with emoji. Writes its own input into SelfTest/record-in/frames-long.json, runs the
/// record self-test on it, exports PDF and PowerPoint, and checks the step count is exactly what was clicked
/// minus what was undone, that no caption is dumped rambling and that no "undo"/"circle" words survive.
enum RecordLongTest {
    @MainActor
    static func run() async -> [String: Any] {
        guard let support = try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true) else {
            return ["pass": false, "reason": "no Application Support"]
        }
        let inDir = support.appending(path: "SelfTest/record-in")
        try? FileManager.default.createDirectory(at: inDir, withIntermediateDirectories: true)
        var files: [String] = []
        for (i, shot) in FixtureFactory.shots.enumerated() {
            guard let img = FixtureFactory.image(shot), let png = ImageProcessing.pngData(img) else { continue }
            let name = "long-\(i).png"
            try? png.write(to: inDir.appending(path: name))
            files.append(name)
        }
        guard !files.isEmpty else { return ["pass": false, "reason": "no fixture pictures"] }
        let ramble = "um so okay what we're going to do here is you know basically like I was saying earlier and then uh we'll go into the settings hmm let me think about that for a second so yeah the thing about this screen is that it's kind of confusing anyway I mean honestly"
        let talk = [
            "", "Click Invoices.", ramble + " " + ramble + ". Click Save.", "", "circle this", "🚀 Open the rocket menu ✅",
            "", "undo that", "Type dana@example.com in the To field", "warning here", "", "Click New Invoice, circle it in red",
            "um uh", "", "The key is sk-proj-AbCdEf0123456789AbCdEf0123 so blur that", "First click Start, then click Next, and finally click Done.",
        ]
        var frames: [[String: Any]] = []
        var undone = 0
        for i in 0..<120 {
            var said = talk[i % talk.count]
            // An undo storm once: three "scratch that"s in a row after three clicks.
            if (64...66).contains(i) { said = "scratch that" }
            if said == "undo that" || said == "scratch that" { undone += 1 }
            frames.append(["file": files[i % files.count], "click": [0.2 + Double(i % 7) * 0.1, 0.15 + Double(i % 5) * 0.15], "spoken": said])
        }
        let input: [String: Any] = ["app": "Ledgerly", "trailing": "Title this 📚 Month-end close. Tag this finance.", "frames": frames]
        guard let data = try? JSONSerialization.data(withJSONObject: input) else { return ["pass": false, "reason": "json"] }
        try? data.write(to: inDir.appending(path: "frames-long.json"))
        let started = Date()
        var out = await RecordTest.run(input: "frames-long.json", output: "record-long-out")
        let steps = (out["steps"] as? [[String: Any]]) ?? []
        let captions = steps.compactMap { $0["caption"] as? String }
        let fulls = steps.compactMap { $0["full"] as? String }
        let longest = captions.map(\.count).max() ?? 0
        let leaked = (captions + fulls).filter { let l = $0.lowercased(); return l.contains("undo that") || l.contains("scratch that") || l.contains("circle this") || l.contains("circle it") }
        let secretsSaid = (captions + fulls).filter { $0.contains("sk-proj-") }
        out["clicks"] = 120
        out["undone"] = undone
        out["stepCount"] = steps.count
        out["longestCaption"] = longest
        out["leakedCommandWords"] = leaked
        out["secretInText"] = secretsSaid.count
        out["totalSeconds"] = Date().timeIntervalSince(started)
        out["steps"] = nil
        out["live"] = nil
        out["markdown"] = nil
        out["framed"] = nil
        let ok = (out["pass"] as? Bool) == true && steps.count == 120 - undone && longest <= 200 && leaked.isEmpty && secretsSaid.isEmpty
        out["pass"] = ok
        if !ok { out["reason"] = "steps \(steps.count) (want \(120 - undone)), longest caption \(longest), leaked \(leaked.prefix(3))" }
        return out
    }
}
