import Testing
import Foundation
import CoreGraphics
import PDFKit
@testable import QuickShotGuideKit

@Suite struct TypographyTests {
    @Test(arguments: FontFamily.allCases)
    func bundledFontsLoad(family: FontFamily) {
        for w in [FontWeight.regular, .semibold, .bold] {
            #expect(Typography.resolvedName(family, w) == family.postScriptName(w))
        }
    }
}

@Suite struct LayoutTests {
    func options(_ style: StyleDefinition = Styles.clean, footer: String = "Quick Shot Guide") -> LayoutOptions {
        LayoutOptions(style: style, footer: footer, date: Date(timeIntervalSince1970: 1_794_960_000))
    }

    @Test func meta() {
        #expect(LayoutEngine.meta(stepCount: 1, date: Date(timeIntervalSince1970: 1_794_960_000)).hasPrefix("1 step · "))
        #expect(LayoutEngine.meta(stepCount: 4, date: Date(timeIntervalSince1970: 1_794_960_000)).hasPrefix("4 steps · "))
    }

    @Test func fitNeverEnlarges() {
        #expect(LayoutEngine.fit(CGSize(width: 100, height: 50), maxWidth: 500, maxHeight: 300) == CGSize(width: 100, height: 50))
        #expect(LayoutEngine.fit(CGSize(width: 1000, height: 500), maxWidth: 500, maxHeight: 300) == CGSize(width: 500, height: 250))
        #expect(LayoutEngine.fit(CGSize(width: 100, height: 1000), maxWidth: 500, maxHeight: 300) == CGSize(width: 30, height: 300))
    }

    @Test(arguments: PaperSize.allCases, [CaptionMode.short, .full])
    func paginationKeepsStepsWholeAndInsideMargins(paper: PaperSize, mode: CaptionMode) {
        let (guide, _) = FixtureFactory.guide(stepCount: 50, captionMode: mode)
        let pages = LayoutEngine.pages(for: guide, paper: paper, options: options())
        #expect(pages.count > 5)
        // Every step appears exactly once.
        #expect(pages.flatMap(\.stepIndices) == Array(0..<50))
        for page in pages {
            #expect(page.size == paper.size)
            for img in page.images {
                // Inside the margins; no step image crosses the bottom margin.
                #expect(img.frame.minX >= LayoutEngine.margin - 0.01)
                #expect(img.frame.maxX <= paper.size.width - LayoutEngine.margin + 0.01)
                #expect(img.frame.maxY <= paper.size.height - LayoutEngine.margin + 0.01)
                // Under its words a shot is at most 300 pt high; a tall one beside its words may be 430.
                #expect(img.frame.height <= (img.frame.minX > 200 ? 430 : LayoutEngine.imageMaxHeight) + 0.01)
                // A step never splits: its image is on the page its number is on.
                #expect(page.stepIndices.contains(img.stepIndex))
            }
            #expect(page.texts.contains { $0.role == .pageNumber })
            #expect(page.texts.filter { $0.role == .badgeNumber }.count == page.stepIndices.count)
        }
    }

    @Test func tallAndWideImages() {
        let (guide, _) = FixtureFactory.guide(stepCount: 5)
        let pages = LayoutEngine.pages(for: guide, paper: .usLetter, options: options())
        let images = pages.flatMap(\.images)
        let contentWidth = PaperSize.usLetter.size.width - 2 * LayoutEngine.margin
        // Step 3 is tall and narrow (250 x 700 pt). Under its words it would fill a fifth of the width, so it
        // sits beside them, up to 430 pt high, shape kept.
        let tall = images.first { $0.stepIndex == 2 }!
        #expect(tall.frame.height == 430)
        #expect(tall.frame.minX > 200)
        #expect(abs(tall.frame.width / tall.frame.height - 250.0 / 700.0) < 0.01)
        // Step 4 is wide (1400 x 180 pt): capped at the content width.
        let wide = images.first { $0.stepIndex == 3 }!
        #expect(wide.frame.width == contentWidth)
        // Step 5 is small (150 x 100 pt): it may grow, never past half as big again, keeps its shape,
        // and starts at the left margin like every other shot, with no panel round it.
        let small = images.first { $0.stepIndex == 4 }!
        #expect(small.frame.width >= 150 && small.frame.width <= 225)
        #expect(abs(small.frame.width / small.frame.height - 1.5) < 0.02)
        #expect(abs(small.frame.minX - wide.frame.minX) <= 1)
        #expect(!pages.flatMap(\.elements).contains { if case .rect(let r, let fill, _, _, _) = $0 { fill != nil && r.width > small.frame.width + 40 && r.intersects(small.frame) } else { false } })
    }

    @Test func titleOnlyOnFirstPage() {
        let (guide, _) = FixtureFactory.guide(stepCount: 20)
        let pages = LayoutEngine.pages(for: guide, paper: .a4, options: options())
        #expect(pages[0].texts.contains { $0.role == .title })
        #expect(!pages[1].texts.contains { $0.role == .title })
    }

    @Test func noFooterTextWhenEmpty() {
        let (guide, _) = FixtureFactory.guide(stepCount: 2)
        let pages = LayoutEngine.pages(for: guide, paper: .usLetter, options: options(footer: ""))
        #expect(!pages[0].texts.contains { $0.role == .footer })
        let free = LayoutEngine.pages(for: guide, paper: .usLetter, options: options())
        #expect(free[0].texts.contains { $0.role == .footer && $0.string == "Quick Shot Guide" })
    }

    @Test func slides() {
        let (guide, _) = FixtureFactory.guide(stepCount: 10)
        let slides = LayoutEngine.slides(for: guide, options: options(Styles.midnight, footer: ""))
        #expect(slides.count == 11)
        #expect(slides[0].texts.contains { $0.role == .title })
        for (i, s) in slides.dropFirst().enumerated() {
            #expect(s.size == LayoutEngine.slideSize)
            #expect(s.texts.contains { $0.string == "Step \(i + 1) of 10" })
            for img in s.images {
                #expect(CGRect(origin: .zero, size: LayoutEngine.slideSize).contains(img.frame))
            }
        }
        // Tall screenshot: caption on the left, image on the right.
        let tall = slides[3]
        let cap = tall.texts.first { $0.role == .caption }!
        #expect(tall.images[0].frame.minX > cap.frame.maxX)
    }

    @Test(arguments: PaperSize.allCases, [CaptionMode.short, .full])
    func longCaptionFlowsOntoNextPageAndNeverCrossesTheFooter(paper: PaperSize, mode: CaptionMode) {
        var (guide, _) = FixtureFactory.guide(stepCount: 4, captionMode: mode)
        let paragraph = String(repeating: "Click the button and then wait for the page to load before you continue. ", count: 60)
        guide.steps[1].edited = paragraph
        guide.steps[2].edited = "Supercalifragilistic" + String(repeating: "x", count: 3000)
        let pages = LayoutEngine.pages(for: guide, paper: paper, options: options())
        let bottom = paper.size.height - LayoutEngine.margin
        for page in pages {
            for t in page.texts where t.role == .caption {
                #expect(t.frame.maxY <= bottom + 0.5, "caption crosses the bottom margin")
            }
            for img in page.images { #expect(img.frame.maxY <= bottom + 0.01) }
        }
        // Every word of the paragraph is still there, in order, across pages.
        let captions = pages.flatMap(\.texts).filter { $0.role == .caption }.map(\.string)
        let joined = captions.joined(separator: " ")
        #expect(joined.contains(paragraph.trimmingCharacters(in: .whitespaces).components(separatedBy: " ").suffix(12).joined(separator: " ")))
        // Each step gets one badge and one image.
        #expect(pages.flatMap(\.texts).filter { $0.role == .badgeNumber }.count == 4)
        #expect(pages.flatMap(\.images).map(\.stepIndex) == [0, 1, 2, 3])
    }

    @Test(arguments: [StyleID.clean, StyleID.checklist, StyleID.cheatSheet, StyleID.handbook, StyleID.bigType],
          [PaperSize.usLetter, .a4])
    func everyLayoutShowsEveryStepInsideTheMargins(styleID: String, paper: PaperSize) {
        var (guide, _) = FixtureFactory.guide(stepCount: 13)
        guide.steps[4].edited = String(repeating: "Wait for the green light, then press the big button. ", count: 70)
        guide.steps[7].edited = ""
        let style = Styles.definition(styleID)
        let pages = LayoutEngine.pages(for: guide, paper: paper, options: options(style))
        let bottom = paper.size.height - LayoutEngine.margin
        // Each step's screenshot appears exactly once, in order.
        #expect(pages.flatMap(\.images).map(\.stepIndex) == Array(0..<13))
        for page in pages {
            for e in page.elements {
                if case .grid = e { continue }
                if case .rect(let r, _, _, _, _) = e, r.minX == 0, r.minY == 0 { continue }   // Poster's title band runs edge to edge
                if case .text(let t) = e, t.role == .footer || t.role == .pageNumber { continue }
                #expect(e.frame.minX >= LayoutEngine.margin - 0.5, "\(styleID): element left of the margin")
                #expect(e.frame.maxX <= paper.size.width - LayoutEngine.margin + 0.5, "\(styleID): element right of the margin")
                #expect(e.frame.maxY <= bottom + 0.5, "\(styleID): element below the bottom margin")
            }
            for img in page.images { #expect(page.stepIndices.contains(img.stepIndex)) }
        }
        switch style.layout {
        case .bigType: #expect(pages.allSatisfy { Set($0.images.map(\.stepIndex)).count <= 1 })
        case .cheatSheet: #expect(pages.count < LayoutEngine.pages(for: guide, paper: paper, options: options()).count)
        case .checklist:
            #expect(pages.flatMap(\.texts).filter { $0.role == .badgeNumber }.isEmpty)
            #expect(pages.last!.texts.contains { $0.string == "Date" })
        default: break
        }
    }

    @Test(arguments: StyleID.all, [PaperSize.usLetter, .a4])
    func landscapePagesAreWideAndKeepEverythingInside(styleID: String, paper: PaperSize) throws {
        var (guide, images) = FixtureFactory.guide(stepCount: 9, captionMode: .full)
        guide.steps[3].edited = String(repeating: "Wait for the page to finish loading before you go on. ", count: 30)
        let style = Styles.definition(styleID)
        var opts = options(style)
        opts.landscape = true
        let pages = LayoutEngine.pages(for: guide, paper: paper, options: opts)
        let size = paper.size(landscape: true)
        #expect(size.width > size.height)
        #expect(pages.flatMap(\.images).map(\.stepIndex) == Array(0..<9))
        for page in pages {
            #expect(page.size == size)
            for e in page.elements {
                if case .grid = e { continue }
                if case .rect(let r, _, _, _, _) = e, r.minX == 0, r.minY == 0 { continue }   // Poster's title band runs edge to edge
                if case .text(let t) = e, t.role == .footer || t.role == .pageNumber { continue }
                #expect(e.frame.maxY <= size.height - LayoutEngine.margin + 0.5, "\(styleID): below the margin")
                #expect(e.frame.maxX <= size.width - LayoutEngine.margin + 0.5, "\(styleID): right of the margin")
            }
        }
        if style.layout == .bigType {
            // One screenshot per page at most (the long caption on step 4 adds pages of text of its own),
            // and a short step's screenshot sits on the same page as its text.
            #expect(pages.allSatisfy { $0.images.count <= 1 })
            let firstPage = try #require(pages.first)
            #expect(firstPage.images.map(\.stepIndex) == [0])
        }
        var input = ExportInput(guide: guide, images: images, style: style, footer: "x")
        input.landscape = true
        let data = try PDFExporter.data(input, paper: paper)
        let pdf = try #require(PDFDocument(data: data))
        let box = try #require(pdf.page(at: 0)).bounds(for: .mediaBox)
        #expect(box.width > box.height)
    }

    @Test(arguments: [StyleID.checklist, StyleID.cheatSheet, StyleID.handbook, StyleID.bigType])
    func layoutSlidesStayOnTheSlide(styleID: String) throws {
        var (guide, images) = FixtureFactory.guide(stepCount: 9)
        guide.steps[2].edited = String(repeating: "x", count: 900)
        let slides = LayoutEngine.slides(for: guide, options: options(Styles.definition(styleID)))
        let bounds = CGRect(origin: .zero, size: LayoutEngine.slideSize)
        #expect(slides.flatMap(\.images).map(\.stepIndex) == Array(0..<9))
        if styleID == StyleID.cheatSheet { #expect(slides.count == 1 + 3) }
        for s in slides {
            for e in s.elements { if case .grid = e { continue }; #expect(bounds.insetBy(dx: -0.5, dy: -0.5).contains(e.frame)) }
        }
        let data = try PPTXExporter.data(ExportInput(guide: guide, images: images, style: Styles.definition(styleID), footer: "x"))
        #expect(PPTXValidator.validate(data).isValid)
    }

    @Test(arguments: StyleID.all)
    func markupSitsOnItsScreenshotInEveryStyle(styleID: String) {
        let (guide, _) = FixtureFactory.guide(stepCount: 6)
        let style = Styles.definition(styleID)
        for pages in [LayoutEngine.pages(for: guide, paper: .usLetter, options: options(style)),
                      LayoutEngine.slides(for: guide, options: options(style))] {
            var arrows = 0, numbers = 0
            for page in pages {
                var current: CGRect?
                for e in page.elements {
                    if case .image(let b) = e { current = b.frame; continue }
                    switch e {
                    case .arrow: arrows += 1
                    case .text(let t) where t.role == .markNumber: numbers += 1
                    default: break
                    }
                    if case .arrow = e, let f = current { #expect(f.insetBy(dx: -0.5, dy: -0.5).contains(e.frame)) }
                    if case .text(let t) = e, t.role == .markNumber, let f = current { #expect(f.insetBy(dx: -0.5, dy: -0.5).contains(t.frame)) }
                }
            }
            #expect(arrows == 1)
            #expect(numbers == 1)
        }
    }

    @Test func markupIsDrawnAsEditableShapesInPowerPoint() throws {
        let (guide, images) = FixtureFactory.guide(stepCount: 6)
        let data = try PPTXExporter.data(ExportInput(guide: guide, images: images, style: Styles.clean, footer: ""))
        #expect(PPTXValidator.validate(data).isValid)
        let entries = try ZipReader.entries(data)
        let all = entries.filter { $0.key.hasPrefix("ppt/slides/slide") }.values.compactMap { String(data: $0, encoding: .utf8) }.joined()
        #expect(all.contains("prst=\"straightConnector1\""))
        #expect(all.contains("<a:tailEnd type=\"triangle\""))
        #expect(all.contains("<a:alpha val=\"22000\"/>"))   // click marker halo stays see-through
        // The sample arrow points up and left, so it must be flipped both ways.
        #expect(all.contains("flipH=\"1\" flipV=\"1\""))
    }

    @Test func copyImageCarriesTheMarkupAtFullResolution() throws {
        let (guide, images) = FixtureFactory.guide(stepCount: 1)
        let step = guide.steps[0]
        let original = try #require(images[0])
        let out = AnnotatedImage.render(original, step: step, style: Styles.clean)
        #expect(out.width == original.width && out.height == original.height)
        // The click marker's centre dot is mark-red.
        let c = step.marks[0].start
        let ctx = try #require(CGContext(data: nil, width: out.width, height: out.height, bitsPerComponent: 8, bytesPerRow: out.width * 4,
                                         space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.draw(out, in: CGRect(x: 0, y: 0, width: out.width, height: out.height))
        let data = try #require(ctx.data).assumingMemoryBound(to: UInt8.self)
        let x = Int(c.x * CGFloat(out.width)), y = Int(c.y * CGFloat(out.height))   // memory rows run top-down
        let px = data + (y * out.width + x) * 4
        #expect(px[0] > 200 && px[1] < 120 && px[2] < 120, "expected red at the click marker, got \(px[0]),\(px[1]),\(px[2])")
    }

    @Test func spotlightDimsOnlyOutsideItsBoxAndDrawsUnderOtherMarks() {
        let frame = CGRect(x: 0, y: 0, width: 400, height: 200)
        let marks = [Mark(kind: .arrow, start: CGPoint(x: 0.1, y: 0.1), end: CGPoint(x: 0.5, y: 0.5)),
                     Mark(kind: .spotlight, start: CGPoint(x: 0.25, y: 0.25), end: CGPoint(x: 0.75, y: 0.75))]
        let els = LayoutEngine.markElements(marks, in: frame, color: RGBA(hex: "FF3B30"), font: .inter)
        let hole = CGRect(x: 100, y: 50, width: 200, height: 100)
        let dims = els.compactMap { if case .rect(let r, let fill?, nil, _, _) = $0, fill.a < 1 { r } else { nil } }
        #expect(dims.count == 4)
        #expect(dims.allSatisfy { !$0.intersects(hole.insetBy(dx: 0.5, dy: 0.5)) })
        let area = dims.reduce(0) { $0 + $1.width * $1.height }
        #expect(abs(area - (frame.width * frame.height - hole.width * hole.height)) < 1)
        // The arrow is drawn after (on top of) the dimming.
        if case .arrow = els.last {} else { Issue.record("arrow should be last") }
    }

    @Test func marksStayInsideTinyAndHugeScreenshots() {
        let marks = [Mark(kind: .number, start: CGPoint(x: 1.4, y: -0.3), number: 12), Mark(kind: .click, start: CGPoint(x: 0, y: 0)),
                     Mark(kind: .arrow, start: CGPoint(x: 0.5, y: 0.5), end: CGPoint(x: 0.5, y: 0.5)),
                     Mark(kind: .box, start: CGPoint(x: 0.9, y: 0.9), end: CGPoint(x: 0.1, y: 0.2)),
                     Mark(kind: .circle, start: CGPoint(x: 0.2, y: 0.2), end: CGPoint(x: 0.6, y: 0.5)),
                     Mark(kind: .highlight, start: CGPoint(x: 0.1, y: 0.1), end: CGPoint(x: 0.9, y: 0.3)),
                     Mark(kind: .spotlight, start: CGPoint(x: 0.3, y: 0.3), end: CGPoint(x: 0.7, y: 0.7)),
                     Mark(kind: .text, start: CGPoint(x: 0.95, y: 0.95), text: "Click here to continue to the next screen")]
        for frame in [CGRect(x: 10, y: 10, width: 40, height: 30), CGRect(x: 0, y: 0, width: 900, height: 500)] {
            let els = LayoutEngine.markElements(marks, in: frame, color: RGBA(hex: "FF3B30"), font: .inter)
            #expect(!els.contains { if case .arrow = $0 { true } else { false } })   // zero-length arrow dropped
            for e in els { #expect(frame.insetBy(dx: -2, dy: -2).contains(e.frame)) }
        }
        #expect(LayoutEngine.markElements(marks, in: CGRect(x: 0, y: 0, width: 3, height: 3), color: RGBA(hex: "FF3B30"), font: .inter).isEmpty)
    }

    @Test func splitKeepsWordsAndEmojiWhole() {
        let text = "Tap the 👩‍🚀 button then wait " + String(repeating: "word ", count: 200)
        let (head, tail) = Typography.split(text, family: .inter, weight: .regular, size: 12, width: 200, maxHeight: 60)
        #expect(!head.isEmpty && !tail.isEmpty)
        #expect(head + " " + tail == text.trimmingCharacters(in: .whitespaces))
        #expect(Typography.measure(head, family: .inter, weight: .regular, size: 12, width: 200).height <= 60)
    }

    @Test func slideCaptionCutsOneHugeWord() {
        let word = String(repeating: "x", count: 600)
        let fitted = LayoutEngine.fitCaption(word, family: .inter, weight: .semibold, width: 860, maxLines: 2)
        #expect(fitted.text.hasSuffix("…"))
        #expect(Typography.lineCount(fitted.text, family: .inter, weight: .semibold, size: fitted.size, width: 860) <= 2)
    }

    @Test func slideCaptionShrinksThenTruncates() {
        let short = LayoutEngine.fitCaption("Click Send.", family: .inter, weight: .semibold, width: 864, maxLines: 2)
        #expect(short.size == 24)
        let long = String(repeating: "Click the button that says continue and then wait. ", count: 6)
        let fitted = LayoutEngine.fitCaption(long, family: .inter, weight: .semibold, width: 864, maxLines: 2)
        #expect(fitted.size == 18)
        #expect(fitted.text.hasSuffix("…"))
        #expect(Typography.lineCount(fitted.text, family: .inter, weight: .semibold, size: 18, width: 864) <= 2)
    }

    @Test(arguments: StyleID.all)
    func everyStyleLaysOut(styleID: String) {
        let (guide, _) = FixtureFactory.guide(stepCount: 3)
        let style = Styles.definition(styleID)
        let pages = LayoutEngine.pages(for: guide, paper: .usLetter, options: options(style))
        #expect(pages[0].background == style.page)
        if style.grid != nil { #expect(pages[0].elements.contains { if case .grid = $0 { true } else { false } }) }
    }
}

@Suite struct PDFTests {
    @Test func pdfHasPagesTextAndTitle() throws {
        let (guide, images) = FixtureFactory.guide(stepCount: 10)
        let input = ExportInput(guide: guide, images: images, style: Styles.clean, footer: "Quick Shot Guide")
        let data = try PDFExporter.data(input, paper: .usLetter)
        let doc = try #require(PDFDocument(data: data))
        #expect(doc.pageCount == PDFExporter.pages(input, paper: .usLetter).count)
        let text = (0..<doc.pageCount).compactMap { doc.page(at: $0)?.string }.joined(separator: " ")
        #expect(text.contains("Send an Invoice from Ledgerly"))
        #expect(text.contains("Quick Shot Guide"))
        #expect(text.contains(guide.steps[0].caption(.short).prefix(20)))
        #expect(doc.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String == "Send an Invoice from Ledgerly")
        #expect(doc.documentAttributes?[PDFDocumentAttribute.creatorAttribute] as? String == "Quick Shot Guide")
        let size = try #require(doc.page(at: 0)?.bounds(for: .mediaBox).size)
        #expect(size == CGSize(width: 612, height: 792))
    }

    @Test func a4PaperSize() throws {
        let (guide, images) = FixtureFactory.guide(stepCount: 2)
        let data = try PDFExporter.data(ExportInput(guide: guide, images: images, style: Styles.blueprint, footer: ""), paper: .a4)
        let doc = try #require(PDFDocument(data: data))
        #expect(doc.page(at: 0)?.bounds(for: .mediaBox).size == CGSize(width: 595, height: 842))
    }

    @Test func tenStepsUnderFiveMegabytesAndThreeSeconds() throws {
        let (guide, images) = FixtureFactory.guide(stepCount: 10)
        let start = Date()
        let data = try PDFExporter.data(ExportInput(guide: guide, images: images, style: Styles.midnight, footer: ""), paper: .usLetter)
        let elapsed = Date().timeIntervalSince(start)
        #expect(data.count < 5_000_000)
        #expect(elapsed < 3)
    }

    @Test func blurIsBurnedIn() throws {
        let (guide, images) = FixtureFactory.guide(stepCount: 2)
        let original = try #require(images[1])
        let flat = ImageProcessing.flattenBlurs(original, blurs: guide.steps[1].blurs)
        #expect(flat.width == original.width && flat.height == original.height)
        #expect(ImageProcessing.pngData(flat) != ImageProcessing.pngData(original))
        // Outside the blur box nothing changes.
        let same = ImageProcessing.flattenBlurs(original, blurs: [])
        #expect(same === original)
    }

    @Test func downsampleCapsAtTwicePlacedSize() {
        let (_, images) = FixtureFactory.guide(stepCount: 1)
        let img = ImageProcessing.exportImage(images[0]!, blurs: [], placed: CGSize(width: 200, height: 100))
        #expect(img.width <= 400 && img.height <= 200)
    }
}

@Suite struct PPTXTests {
    func export(_ styleID: String, steps: Int = 10, logo: Bool = false) throws -> Data {
        let (guide, images) = FixtureFactory.guide(stepCount: steps, styleID: styleID)
        let logoImage = logo ? FixtureFactory.image(FixtureFactory.shots[4]) : nil
        let input = ExportInput(guide: guide, images: images, style: Styles.definition(styleID), footer: "", logo: logoImage)
        return try PPTXExporter.data(input)
    }

    @Test(arguments: StyleID.all)
    func packageIsValid(styleID: String) throws {
        let data = try export(styleID, logo: styleID == StyleID.brand)
        let report = PPTXValidator.validate(data)
        #expect(report.problems.isEmpty, "\(report.problems)")
        // Title slide plus one per step; Cheat Sheet fits four steps on a slide.
        #expect(report.slideCount == (styleID == StyleID.cheatSheet ? 1 + 3 : 11))
        #expect(report.parts.contains("ppt/media/image1.png"))
    }

    @Test func slidesCarryRealText() throws {
        let data = try export(StyleID.clean)
        let entries = try ZipReader.entries(data)
        let title = PPTXValidator.texts(inSlide: try #require(entries["ppt/slides/slide1.xml"]))
        #expect(title.contains("Send an Invoice from Ledgerly"))
        let step1 = PPTXValidator.texts(inSlide: try #require(entries["ppt/slides/slide2.xml"]))
        #expect(step1.contains("Step 1 of 10"))
        #expect(step1.contains("1"))
        let presentation = String(decoding: try #require(entries["ppt/presentation.xml"]), as: UTF8.self)
        #expect(presentation.contains("cx=\"12192000\" cy=\"6858000\""))
    }

    @Test func escapesAwkwardText() throws {
        var (guide, images) = FixtureFactory.guide(stepCount: 1)
        guide.title = "Tom & Jerry's <Guide> \u{0001}"
        guide.steps[0].edited = "Click \"OK\" & wait"
        let data = try PPTXExporter.data(ExportInput(guide: guide, images: images, style: Styles.clean, footer: ""))
        #expect(PPTXValidator.validate(data).problems.isEmpty)
        let entries = try ZipReader.entries(data)
        #expect(PPTXValidator.texts(inSlide: entries["ppt/slides/slide2.xml"]!).contains("Click \"OK\" & wait"))
    }

    @Test func validatorCatchesBrokenPackages() {
        var zip = ZipWriter()
        zip.add("[Content_Types].xml", "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"x\"/></Types>")
        zip.add("_rels/.rels", "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"t\" Target=\"ppt/presentation.xml\"/></Relationships>")
        zip.add("ppt/broken.xml", "<a><b></a>")
        let report = PPTXValidator.validate(zip.finish())
        #expect(report.problems.contains { $0.contains("ppt/broken.xml does not parse") })
        #expect(report.problems.contains { $0.contains("ppt/broken.xml has no content type") })
        #expect(report.problems.contains { $0.contains("points to missing ppt/presentation.xml") })
    }

    @Test func zipRoundTrip() throws {
        var zip = ZipWriter()
        zip.add("a.txt", "hello")
        zip.add("dir/b.bin", Data([0, 1, 2, 255]))
        let entries = try ZipReader.entries(zip.finish())
        #expect(entries["a.txt"] == Data("hello".utf8))
        #expect(entries["dir/b.bin"] == Data([0, 1, 2, 255]))
    }

    @Test func resolvesRelativeTargets() {
        #expect(PPTXValidator.resolve("../media/image1.png", from: "ppt/slides") == "ppt/media/image1.png")
        #expect(PPTXValidator.resolve("ppt/presentation.xml", from: "") == "ppt/presentation.xml")
    }
}
