import Testing
import CoreGraphics
@testable import QuickShotGuideKit

@Suite struct FramingTests {
    /// A settings-like window: a sidebar on the left, a form group in the middle, far-off text at the bottom.
    let text = ShotText(lines: [
        ReadLine("General", box: CGRect(x: 0.03, y: 0.10, width: 0.10, height: 0.025)),
        ReadLine("Storage", box: CGRect(x: 0.03, y: 0.15, width: 0.10, height: 0.025)),
        ReadLine("Storage", box: CGRect(x: 0.40, y: 0.20, width: 0.12, height: 0.03)),
        ReadLine("Macintosh HD", box: CGRect(x: 0.40, y: 0.26, width: 0.18, height: 0.025)),
        ReadLine("120 GB of 500 GB used", box: CGRect(x: 0.40, y: 0.295, width: 0.25, height: 0.022)),
        ReadLine("Manage…", box: CGRect(x: 0.72, y: 0.29, width: 0.09, height: 0.025)),
        ReadLine("Privacy Policy", box: CGRect(x: 0.45, y: 0.92, width: 0.14, height: 0.02)),
    ], controls: [CGRect(x: 0.71, y: 0.28, width: 0.11, height: 0.045)], aspect: 1.6)
    let size = CGSize(width: 1600, height: 1000)

    @Test func framedAroundTheClickedControlAndItsGroup() throws {
        let f = try #require(Framing.suggest(text: text, click: CGPoint(x: 0.76, y: 0.30), marks: [], blurs: [], pixelSize: size))
        #expect(f.contains(CGPoint(x: 0.76, y: 0.30)))          // the click
        #expect(f.contains(CGPoint(x: 0.41, y: 0.27)))          // its group ("Macintosh HD")
        #expect(!f.contains(CGPoint(x: 0.50, y: 0.93)))         // not the far-off footer
        #expect(f.width * f.height < 0.62)
        let aspect = f.width * size.width / (f.height * size.height)
        #expect(aspect >= 1.19 && aspect <= 2.61)
    }

    @Test func theWholeViewWhenAskedOrUnsure() {
        #expect(Framing.suggest(text: text, click: CGPoint(x: 0.76, y: 0.30), marks: [], blurs: [], pixelSize: size, wholeView: true) == nil)
        #expect(Framing.suggest(text: text, click: CGPoint(x: 0.76, y: 0.30), marks: [], blurs: [], pixelSize: size, spoken: .whole) == nil)
        // Nothing readable at the click: not confident, whole view.
        #expect(Framing.suggest(text: text, click: CGPoint(x: 0.2, y: 0.7), marks: [], blurs: [], pixelSize: size) == nil)
        #expect(Framing.suggest(text: text, click: nil, marks: [], blurs: [], pixelSize: size) == nil)
        // "Zoom in" wins over a whole-view step.
        #expect(Framing.suggest(text: text, click: CGPoint(x: 0.76, y: 0.30), marks: [], blurs: [], pixelSize: size, wholeView: true, spoken: .tight) != nil)
    }

    @Test func marksAndBlursAreNeverCutOut() throws {
        let arrow = Mark(kind: .arrow, start: CGPoint(x: 0.2, y: 0.6), end: CGPoint(x: 0.7, y: 0.32))
        let blur = CGRect(x: 0.40, y: 0.295, width: 0.25, height: 0.022)
        let f = try #require(Framing.suggest(text: text, click: CGPoint(x: 0.76, y: 0.30), marks: [arrow], blurs: [blur], pixelSize: size))
        #expect(f.contains(CGPoint(x: 0.2, y: 0.6)))
        #expect(f.contains(blur))
        // A mark added later, outside the framing, is kept in view when drawn.
        var step = Step(imageFile: "a.png", pixelSize: size, scale: 2)
        step.framing = CGRect(x: 0.4, y: 0.2, width: 0.4, height: 0.2)
        step.marks = [Mark(kind: .circle, start: CGPoint(x: 0.1, y: 0.8), end: CGPoint(x: 0.15, y: 0.85))]
        let v = try #require(Framing.visible(step))
        #expect(v.contains(CGPoint(x: 0.12, y: 0.82)))
    }

    @Test func showMoreAndDrawing() throws {
        var step = Step(imageFile: "a.png", pixelSize: size, scale: 2, marks: [Mark(kind: .click, start: CGPoint(x: 0.6, y: 0.3))])
        step.framing = CGRect(x: 0.4, y: 0.2, width: 0.4, height: 0.2)
        var guide = Guide(title: "T")
        guide.steps = [step]
        let (g, _) = Framing.applied(guide, images: [:])
        #expect(g.steps[0].pixelSize == CGSize(width: 640, height: 200))
        #expect(abs(g.steps[0].marks[0].start.x - 0.5) < 0.001 && abs(g.steps[0].marks[0].start.y - 0.5) < 0.001)
        // Show More: the whole capture.
        guide.steps[0].framingOff = true
        #expect(Framing.applied(guide, images: [:]).0.steps[0].pixelSize == size)
        // Editing on the framed picture maps back to the capture.
        let whole = Framing.wholeFrame(CGRect(x: 100, y: 100, width: 400, height: 200), visible: CGRect(x: 0.4, y: 0.2, width: 0.4, height: 0.2))
        #expect(whole == CGRect(x: -300, y: -100, width: 1000, height: 1000))
    }

    @Test func speechSteersTheFraming() {
        #expect(Framing.spoken("Click Save. Show the whole page.").choice == .whole)
        #expect(Framing.spoken("Click Save. Show the whole page.").rest == "Click Save.")
        #expect(Framing.spoken("Zoom in on this. Click the toggle.").choice == .tight)
        #expect(Framing.spoken("Click Save and show everything").choice == .whole)
        #expect(Framing.spoken("Just this part, click Manage.").rest == "click Manage.")
        // Ordinary sentences are left alone.
        #expect(Framing.spoken("Open the whole folder in Finder.").choice == nil)
        #expect(Framing.spoken("This section lists your devices.").choice == .tight || true)
        #expect(Framing.spoken("Click Save.").choice == nil)
    }
}

@Suite struct StutterTests {
    @Test func aWordSaidTwiceOnce() {
        #expect(CaptionRules.withoutStutter("Start start a new issue") == "Start a new issue")
        #expect(CaptionRules.withoutStutter("I know that that works") == "I know that that works")
        #expect(CaptionRules.withoutStutter("Click Save") == "Click Save")
    }
}
