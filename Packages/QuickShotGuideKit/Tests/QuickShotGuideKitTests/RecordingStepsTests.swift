import Testing
import CoreGraphics
@testable import QuickShotGuideKit

@Suite struct RecordingStepsTests {
    /// A screen of one grey level, 8×16.
    func screen(_ level: UInt8) -> [UInt8] { Array(repeating: level, count: 128) }
    func frames(_ plan: [(Double, UInt8)]) -> [RecordingSteps.Frame] {
        // Four frames a second, each screen held from its time until the next.
        var out: [RecordingSteps.Frame] = []
        for (i, (t, level)) in plan.enumerated() {
            let end = i + 1 < plan.count ? plan[i + 1].0 : t + 1.5
            var x = t
            while x < end - 0.001 { out.append(.init(time: x, pixels: screen(level))); x += 0.25 }
        }
        return out
    }

    @Test func eachSettledScreenIsAStep() {
        let f = frames([(0, 10), (2, 120), (4, 240)])
        let s = RecordingSteps.steps(frames: f, words: [])
        #expect(s.map(\.time) == [1.75, 3.75, 5.25])
    }

    @Test func wordsGoWithTheScreenShowing() {
        let f = frames([(0, 10), (2, 120)])
        let w = [RecordingSteps.Word(text: "Open", start: 0.4), .init(text: "Settings.", start: 0.8),
                 .init(text: "Tap", start: 2.3), .init(text: "General.", start: 2.6)]
        let s = RecordingSteps.steps(frames: f, words: w)
        #expect(s.map(\.spoken) == ["Open Settings.", "Tap General."])
    }

    @Test func flickerIsNotAStep() {
        // A half-second flash between two looks of the same screen.
        let f = frames([(0, 10), (2, 200), (2.5, 10), (4, 120)])
        let s = RecordingSteps.steps(frames: f, words: [])
        #expect(s.count == 2)
    }

    @Test func smallChangesAreIgnored() {
        var a = screen(50), b = screen(50)
        a[0] = 0; b[0] = 255
        #expect(RecordingSteps.difference(a, b) < RecordingSteps.changed)
    }
}

@Suite struct RecordingTapTests {
    let w = 20, h = 40
    func page(_ level: UInt8, press: (x: Range<Int>, y: Range<Int>)? = nil) -> [UInt8] {
        var p = [UInt8](repeating: level, count: w * h)
        // Some content so pages differ in structure.
        for y in stride(from: 2, to: h, by: 6) { for x in 2..<18 { p[y * w + x] = level &+ 90 } }
        if let press { for y in press.y { for x in press.x { p[y * w + x] = level &- 40 } } }
        return p
    }

    @Test func pressedRowIsTheTap() {
        // Still page, a row at y 10–12 lights up for 0.2 s, then a new page.
        var f: [RecordingSteps.Frame] = []
        var t = 0.0
        while t < 2.0 { f.append(.init(time: t, pixels: page(200))); t += 0.1 }
        f.append(.init(time: 2.0, pixels: page(200, press: (0..<20, 10..<13))))
        f.append(.init(time: 2.1, pixels: page(200, press: (0..<20, 10..<13))))
        t = 2.2
        while t < 4.0 { f.append(.init(time: t, pixels: page(60))); t += 0.1 }
        let s = RecordingSteps.steps(frames: f, words: [], width: w)
        #expect(s.count == 2)
        let tap = try! #require(s[0].tap)
        #expect(abs(tap.y - 11.5 / 40) < 0.03)
        #expect(s[1].tap == nil)
    }

    @Test func noPressNoGuess() {
        var f: [RecordingSteps.Frame] = []
        var t = 0.0
        while t < 2.0 { f.append(.init(time: t, pixels: page(200))); t += 0.1 }
        while t < 4.0 { f.append(.init(time: t, pixels: page(60))); t += 0.1 }
        let s = RecordingSteps.steps(frames: f, words: [], width: w)
        #expect(s.first?.tap == nil)
    }
}

@Suite struct TapByTitleTests {
    func line(_ text: String, _ y: CGFloat, h: CGFloat = 0.02, x: CGFloat = 0.1) -> ReadLine {
        ReadLine(words: [ReadWord(text, CGRect(x: x, y: y, width: 0.2, height: h))])
    }
    @Test func rowNamedByTheNextTitle() {
        let before = ShotText(lines: [line("Settings", 0.1, h: 0.04), line("General", 0.33), line("Accessibility", 0.38)])
        let after = ShotText(lines: [line("General", 0.06, h: 0.03), line("About", 0.42)])
        let tap = try! #require(RecordingSteps.tapByTitle(before: before, after: after))
        #expect(abs(tap.y - 0.34) < 0.01)
    }
    @Test func twoMatchesNoGuess() {
        let before = ShotText(lines: [line("Settings", 0.1, h: 0.04), line("Display", 0.33), line("Display", 0.5)])
        let after = ShotText(lines: [line("Display", 0.06, h: 0.03)])
        #expect(RecordingSteps.tapByTitle(before: before, after: after) == nil)
    }
}
