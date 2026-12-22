import Testing
import Foundation
@testable import QuickShotGuideKit

@Suite struct ModelTests {
    @Test func captionPrefersEditedThenModeThenSpoken() {
        var s = Step(imageFile: "a.png", pixelSize: CGSize(width: 10, height: 10), scale: 1, spoken: "um click it")
        #expect(s.caption(.short) == "um click it")
        s.short = "Click it."
        s.full = "Click it to continue."
        #expect(s.caption(.short) == "Click it.")
        #expect(s.caption(.full) == "Click it to continue.")
        s.edited = "Press it."
        #expect(s.caption(.short) == "Press it.")
        #expect(s.caption(.full) == "Press it.")
    }

    @Test func guideRemembersTheAppItWasMadeIn() throws {
        var g = Guide(title: "Send an invoice", appName: "Ledgerly")
        let back = try JSONDecoder().decode(Guide.self, from: try JSONEncoder().encode(g))
        #expect(back.appName == "Ledgerly")
        // Guides saved before the library filed by app have no appName and still load.
        g.appName = nil
        let json = String(decoding: try JSONEncoder().encode(g), as: UTF8.self)
        #expect(!json.contains("appName"))
        #expect(try JSONDecoder().decode(Guide.self, from: Data(json.utf8)).appName == nil)
    }

    @Test func marksCarryTheirOwnColourAndStepsTheirBlurStyle() throws {
        var step = Step(imageFile: "a.png", pixelSize: CGSize(width: 100, height: 50), scale: 1)
        step.marks = [Mark(kind: .arrow, start: CGPoint(x: 0.1, y: 0.1), end: CGPoint(x: 0.8, y: 0.8), color: "0A84FF"),
                      Mark(kind: .box, start: CGPoint(x: 0.2, y: 0.2), end: CGPoint(x: 0.6, y: 0.6))]
        step.blurStyle = .bar
        let back = try JSONDecoder().decode(Step.self, from: try JSONEncoder().encode(step))
        #expect(back == step)
        #expect(back.blurStyle == .bar && back.marks[0].color == "0A84FF" && back.marks[1].color == nil)
        // The coloured mark is drawn in its own colour; the other takes the look's.
        let look = RGBA(hex: "FF3B30")
        let drawn = LayoutEngine.markElements(step.marks, in: CGRect(x: 0, y: 0, width: 400, height: 200), color: look, font: .inter)
        var arrow: RGBA?, box: RGBA?
        for e in drawn {
            if case .arrow(_, _, let c, _) = e { arrow = c }
            if case .rect(_, _, let stroke, _, _) = e, let stroke { box = stroke }
        }
        #expect(arrow == RGBA(hex: "0A84FF"))
        #expect(box == look)
        // Steps saved before blur styles existed load as soft.
        let old = """
        {"id":"9E0B4C4C-6C5E-4E8B-9D2A-1B2C3D4E5F60","imageFile":"a.png","pixelSize":[100,50],"scale":2,"spoken":"Click it","blurs":[]}
        """
        #expect(try JSONDecoder().decode(Step.self, from: Data(old.utf8)).blurStyle == nil)
    }

    @Test func lookAndLayoutAreChosenSeparately() {
        func step(_ w: CGFloat, _ h: CGFloat) -> Step { Step(imageFile: "a.png", pixelSize: CGSize(width: w, height: h), scale: 1) }
        // Old guides: the style decides both, exactly as before.
        let old = Guide(steps: [step(800, 400)], styleID: StyleID.checklist)
        #expect(Styles.resolved(for: old) == Styles.checklist)
        #expect(Styles.layout(for: old) == .checklist && Styles.lookID(for: old) == StyleID.clean)
        // New guides: any look with any layout.
        let mixed = Guide(steps: [step(800, 400)], styleID: StyleID.midnight, layout: GuideLayout.checklist.rawValue)
        let def = Styles.resolved(for: mixed)
        #expect(def.layout == .checklist && def.page == Styles.midnight.page)
        // Auto: fitted per step, unless the guide is mostly small crops, which go two up.
        let wide = Guide(steps: [step(900, 300), step(300, 700)], layout: "auto")
        #expect(Styles.resolved(for: wide).layout == .auto)
        let crops = Guide(steps: [step(300, 120), step(260, 90), step(320, 140), step(900, 500)], layout: "auto")
        #expect(Styles.resolved(for: crops).layout == .cheatSheet)
    }

    @Test func autoLayoutPutsTallShotsBesideTheirWordsAndKeepsEveryStep() {
        func step(_ w: CGFloat, _ h: CGFloat, _ words: String) -> Step {
            Step(imageFile: "a.png", pixelSize: CGSize(width: w, height: h), scale: 1, spoken: words)
        }
        let guide = Guide(title: "Mixed", steps: [step(900, 300, "Click New."), step(300, 700, "Pick the customer.")], layout: "auto")
        let pages = LayoutEngine.pages(for: guide, paper: .usLetter, options: LayoutOptions(style: Styles.resolved(for: guide), footer: ""))
        #expect(pages.flatMap(\.stepIndices).sorted() == [0, 1])
        let boxes = pages.flatMap(\.elements).compactMap { e -> ImageBox? in if case .image(let b) = e { b } else { nil } }
        let wide = boxes.first { $0.stepIndex == 0 }!, tall = boxes.first { $0.stepIndex == 1 }!
        #expect(wide.frame.minX < 80)        // full width: starts at the margin
        #expect(tall.frame.minX > 200)       // beside its words: starts well to the right
    }

    @Test func autoLayoutSetsPhoneScreenshotsTwoToAPage() {
        var guide = Guide(title: "Approve a Time-Off Request", styleID: StyleID.clean, layout: GuideLayout.auto.rawValue)
        for (i, shot) in FixtureFactory.phoneShots.enumerated() {
            guide.steps.append(Step(imageFile: "sample-\(i).png", pixelSize: shot.pixelSize, scale: shot.scale, spoken: shot.spoken,
                                    short: CaptionRules.clean(shot.spoken), full: StepText.structure(shot.spoken)))
        }
        let pages = LayoutEngine.pages(for: guide, paper: .usLetter, options: LayoutOptions(style: Styles.resolved(for: guide), footer: ""))
        #expect(pages.flatMap(\.stepIndices).sorted() == [0, 1, 2, 3])
        #expect(pages.count == 2)
        let bottom = PaperSize.usLetter.size.height - LayoutEngine.margin
        for page in pages {
            let boxes = page.images.sorted { $0.frame.minX < $1.frame.minX }
            #expect(boxes.count == 2)
            #expect(boxes[0].frame.minY == boxes[1].frame.minY)      // side by side
            #expect(boxes[1].frame.minX > boxes[0].frame.maxX)
            for box in boxes {
                #expect(box.frame.height >= 430)                     // big enough to read
                #expect(box.frame.maxY <= bottom + 0.01)
            }
        }
    }

    @Test func snapPicksTheThingYouMeant() {
        let button = CGRect(x: 0.70, y: 0.10, width: 0.12, height: 0.05)
        let row = CGRect(x: 0.05, y: 0.30, width: 0.90, height: 0.06)
        let found = [button, row]
        // A rough box round the button snaps to it; a box in empty space is left alone.
        #expect(SnapGeometry.snap(CGRect(x: 0.68, y: 0.08, width: 0.16, height: 0.09), to: found) == button)
        #expect(SnapGeometry.snap(CGRect(x: 0.10, y: 0.60, width: 0.20, height: 0.20), to: found) == nil)
        // A plain click means the smallest thing under the pointer.
        #expect(SnapGeometry.hit(CGPoint(x: 0.75, y: 0.12), in: found + [CGRect(x: 0, y: 0, width: 1, height: 1)]) == button)
        #expect(SnapGeometry.hit(CGPoint(x: 0.5, y: 0.9), in: found) == nil)
        #expect(SnapGeometry.padded(CGRect(x: 0, y: 0, width: 0.1, height: 0.1)).minX == 0)
    }

    @Test func guidesSavedBeforeMarkupStillLoad() throws {
        let old = """
        {"id":"9E0B4C4C-6C5E-4E8B-9D2A-1B2C3D4E5F60","imageFile":"a.png","pixelSize":[100,50],"scale":2,
         "spoken":"Click it","short":"Click it.","blurs":[[[0.1,0.1],[0.2,0.2]]]}
        """
        let step = try JSONDecoder().decode(Step.self, from: Data(old.utf8))
        #expect(step.marks.isEmpty)
        #expect(step.blurs.count == 1)
        var marked = step
        marked.marks = [Mark(kind: .arrow, start: CGPoint(x: 0.1, y: 0.1), end: CGPoint(x: 0.5, y: 0.6)),
                        Mark(kind: .number, start: CGPoint(x: 0.3, y: 0.3), number: 2)]
        let back = try JSONDecoder().decode(Step.self, from: try JSONEncoder().encode(marked))
        #expect(back == marked)
        #expect(back.nextMarkNumber == 3)
    }

    @Test func pointSizeUsesScale() {
        let s = Step(imageFile: "a.png", pixelSize: CGSize(width: 400, height: 200), scale: 2)
        #expect(s.pointSize == CGSize(width: 200, height: 100))
    }

    @Test func untitledGuide() {
        #expect(Guide(title: "  ").displayTitle == "Untitled Guide")
    }
}

@Suite struct StoreTests {
    func tempStore() -> GuideStore {
        GuideStore(root: FileManager.default.temporaryDirectory.appending(path: "mw-tests-\(UUID().uuidString)"))
    }

    @Test func roundTrip() throws {
        let store = tempStore()
        var g = Guide(title: "Rename a File")
        let png = Data([0x89, 0x50, 0x4E, 0x47])
        let file = try store.writeImage(png, guideID: g.id)
        g.steps.append(Step(imageFile: file, pixelSize: CGSize(width: 100, height: 50), scale: 2, spoken: "click rename",
                            blurs: [CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4)]))
        try store.save(g)
        let loaded = try store.load(g.id)
        #expect(loaded.title == g.title)
        #expect(loaded.steps == g.steps)
        #expect(abs(loaded.createdAt.timeIntervalSince(g.createdAt)) < 1)
        #expect(store.imageData(loaded, loaded.steps[0]) == png)
    }

    @Test func crashSafeSaveKeepsLastGoodCopy() throws {
        let store = tempStore()
        var g = Guide(title: "First")
        try store.save(g)
        // A crash mid-write leaves a stray temporary file beside guide.json, never a half-written guide.json.
        try Data("{ not json".utf8).write(to: store.directory(for: g.id).appending(path: ".guide.json.tmp-crash"))
        #expect(try store.load(g.id).title == "First")
        g.title = "Second"
        try store.save(g)
        #expect(try store.load(g.id).title == "Second")
        #expect(store.loadAll().count == 1)
    }

    @Test func unreadableGuidesAreSkipped() throws {
        let store = tempStore()
        let good = Guide(title: "Good")
        try store.save(good)
        let bad = UUID()
        try FileManager.default.createDirectory(at: store.directory(for: bad), withIntermediateDirectories: true)
        try Data("garbage".utf8).write(to: store.jsonURL(for: bad))
        #expect(store.loadAll().map(\.title) == ["Good"])
        #expect(throws: GuideStoreError.unreadable(bad)) { try store.load(bad) }
    }

    @Test func recentIsNewestFirst() throws {
        let store = tempStore()
        for i in 0..<7 {
            try store.save(Guide(title: "G\(i)", updatedAt: Date(timeIntervalSince1970: Double(1000 + i))))
        }
        #expect(store.recent().map(\.title) == ["G6", "G5", "G4", "G3", "G2"])
    }

    @Test func duplicateCopiesImagesAndDeleteRemoves() throws {
        let store = tempStore()
        let original = try FixtureFactory.install(into: store, stepCount: 3)
        let copy = try store.duplicate(original, title: "Copy")
        #expect(copy.id != original.id)
        #expect(copy.steps.count == 3)
        for step in copy.steps {
            #expect(FileManager.default.fileExists(atPath: store.imageURL(copy, step).path))
        }
        try store.delete(original.id)
        #expect(store.loadAll().map(\.title) == ["Copy"])
    }

    @Test func orphanImagesAreRemoved() throws {
        let store = tempStore()
        var g = try FixtureFactory.install(into: store, stepCount: 3)
        g.steps.removeLast()
        try store.save(g)
        #expect(store.removeOrphanImages(g) == 1)
    }
}

@Suite struct BrandTests {
    @Test func brandBadgeContrast() {
        #expect(Styles.brand(Brand(accent: RGBA(hex: "FFD60A"))).badgeNumber == RGBA(hex: "000000"))
        #expect(Styles.brand(Brand(accent: RGBA(hex: "1F2A6B"))).badgeNumber == RGBA(hex: "FFFFFF"))
    }
}
