import AppKit
import QuickShotGuideKit

/// `--self-test voice`: which sentences of a recording would become steps of their own (voice-led capture),
/// judged against the screenshot shown while they were said. Reads record-in/plugins.json (a saved
/// recording of your own, not included); nothing is recorded, nothing is saved.
enum VoiceStepTest {
    @MainActor
    static func run(input file: String = "plugins.json") async -> [String: Any] {
        guard let support = try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true) else {
            return ["pass": false, "reason": "no Application Support"]
        }
        let inDir = support.appending(path: "SelfTest/record-in")
        guard let data = try? Data(contentsOf: inDir.appending(path: file)),
              let input = try? JSONDecoder().decode(RecordTest.Input.self, from: data) else { return ["pass": false, "reason": "no plugins.json"] }
        var rows: [[String: Any]] = []
        var steps = 0
        for f in input.frames {
            var lastBox: CGRect?
            guard let image = ImageProcessing.load(url: inDir.appending(path: f.file)) else { continue }
            let text = await ShotTextReader.read(image)
            let sentences = f.spoken.replacingOccurrences(of: #"([.!?])\s+"#, with: "$1\u{1}", options: .regularExpression)
                .components(separatedBy: "\u{1}").map { SpeechPhrases.fixingMishearings($0.trimmingCharacters(in: .whitespaces)) }.filter { !$0.isEmpty }
            for s in sentences {
                let candidate = VoiceStep.isCandidate(s)
                let box = candidate ? VoiceStep.referent(s, text: text, pointer: nil) : nil
                // On the same screen, more about the same thing joins the voice step before it.
                let joins = box.map { b in lastBox.map { $0.insetBy(dx: -0.1, dy: -0.1).intersects(b) } ?? false } ?? false
                if box != nil && !joins { steps += 1 }
                if let box { lastBox = box }
                rows.append(["frame": f.file, "sentence": s, "candidate": candidate, "step": box != nil && !joins, "joins": joins,
                             "box": box.map { [Double($0.minX), Double($0.minY), Double($0.width), Double($0.height)] } ?? []])
            }
        }
        return ["pass": true, "voiceSteps": steps, "sentences": rows]
    }
}
