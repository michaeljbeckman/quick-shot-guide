import Testing
import Foundation
import CoreGraphics
@testable import QuickShotGuideKit

/// Runs spoken markup for real over screenshots in $QUICKSHOTGUIDE_MARKUP_DIR/in (PNG files and a `spoken.json`
/// of `[{file, scale, spoken}]`): each screenshot is read on this Mac with Vision, the markup is followed,
/// and the result is written to $QUICKSHOTGUIDE_MARKUP_DIR/out as a PDF guide and a plain report, so a person
/// can look at what was found and what was missed. Does nothing when the variable isn't set.
@Suite struct SpokenMarkupDemoTests {
    struct Line: Decodable { var file: String; var scale: Double; var spoken: String }

    @Test func followRealScreenshots() async throws {
        guard let dir = ProcessInfo.processInfo.environment["QUICKSHOTGUIDE_MARKUP_DIR"] else { return }
        let root = URL(fileURLWithPath: dir)
        let out = root.appending(path: "out")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let lines = try JSONDecoder().decode([Line].self, from: Data(contentsOf: root.appending(path: "in/spoken.json")))
        let auto = AutoMark(rawValue: ProcessInfo.processInfo.environment["QUICKSHOTGUIDE_MARKUP_AUTO"] ?? "") ?? .box
        let preferences = MarkPreferences(auto: auto, colorHex: "", spoken: true)

        var guide = Guide(title: "Spoken markup, followed on this Mac")
        var images: [Int: CGImage] = [:]
        var report = ""
        for (i, line) in lines.enumerated() {
            let image = try #require(ImageProcessing.load(url: root.appending(path: "in/\(line.file)")))
            let started = Date()
            let text = await ShotTextReader.read(image)
            let took = Date().timeIntervalSince(started)
            let plan = SpokenMarkup.plan(spoken: line.spoken, text: text, preferences: preferences)
            var step = Step(imageFile: line.file, pixelSize: CGSize(width: image.width, height: image.height), scale: line.scale,
                            spoken: plan.caption, short: CaptionRules.clean(plan.caption))
            step.marks = plan.marks.map(\.clamped)
            step.blurs = plan.blurs
            guide.steps.append(step)
            images[i] = image
            if ProcessInfo.processInfo.environment["QUICKSHOTGUIDE_MARKUP_VERBOSE"] != nil {
                for l in text.lines {
                    report += String(format: "    [%.3f %.3f %.3f %.3f] ", l.box.minX, l.box.minY, l.box.width, l.box.height) + l.words.map(\.text).joined(separator: " | ") + "\n"
                }
            }
            report += """
            STEP \(i + 1)  \(line.file)  read in \(String(format: "%.2f", took)) s: \(text.lines.count) lines, \(text.controls.count) controls
              said:    \(line.spoken)
              caption: \(plan.caption)
              marks:   \(plan.marks.map { "\($0.kind.rawValue)\($0.number.map { " \($0)" } ?? "")\($0.color.map { " #\($0)" } ?? "")" }.joined(separator: ", "))
              where:   \(plan.marks.map { String(format: "(%.3f,%.3f)-(%.3f,%.3f)", $0.start.x, $0.start.y, $0.end.x, $0.end.y) }.joined(separator: " "))
              blurs:   \(plan.blurs.count)
              missed:  \(plan.missed.joined(separator: ", "))

            """
        }
        try report.write(to: out.appending(path: "report.txt"), atomically: true, encoding: .utf8)
        let input = ExportInput(guide: guide, images: images, style: Styles.definition(StyleID.clean), footer: "")
        try PDFExporter.write(input, paper: .usLetter, to: out.appending(path: "spoken-markup.pdf"))
    }
}
