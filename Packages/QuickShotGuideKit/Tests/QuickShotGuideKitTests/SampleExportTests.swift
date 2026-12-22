import Testing
import Foundation
import CoreGraphics
@testable import QuickShotGuideKit

/// Writes the fixture guide in every style and format to $QUICKSHOTGUIDE_SAMPLE_DIR so a person
/// (or `Tools/check-pptx.sh`) can open them. Does nothing when the variable isn't set.
@Suite struct SampleExportTests {
    @Test func writeSamples() throws {
        guard let dir = ProcessInfo.processInfo.environment["QUICKSHOTGUIDE_SAMPLE_DIR"] else { return }
        let out = URL(fileURLWithPath: dir)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let logo = FixtureFactory.image(FixtureFactory.shots[4])
        for id in StyleID.all {
            for mode in CaptionMode.allCases {
                let (guide, images) = FixtureFactory.guide(stepCount: 10, captionMode: mode, styleID: id)
                let input = ExportInput(guide: guide, images: images, style: Styles.definition(id),
                                        footer: id == StyleID.clean ? "Quick Shot Guide" : "",
                                        logo: id == StyleID.brand ? logo : nil)
                try PDFExporter.write(input, paper: .usLetter, to: out.appending(path: "fixture-\(id)-\(mode.rawValue)-letter.pdf"))
                try PDFExporter.write(input, paper: .a4, to: out.appending(path: "fixture-\(id)-\(mode.rawValue)-a4.pdf"))
                try PPTXExporter.write(input, to: out.appending(path: "fixture-\(id)-\(mode.rawValue).pptx"))
                var wide = input
                wide.landscape = true
                try PDFExporter.write(wide, paper: .usLetter, to: out.appending(path: "fixture-\(id)-\(mode.rawValue)-letter-landscape.pdf"))
            }
        }
    }

    /// Draws contact sheets to $QUICKSHOTGUIDE_SHEET_DIR so a person can look at every look in every layout at once:
    /// one sheet per look (the six layouts), one of slides, one of a phone guide. Does nothing when unset.
    @Test func writeLookSheets() throws {
        guard let dir = ProcessInfo.processInfo.environment["QUICKSHOTGUIDE_SHEET_DIR"] else { return }
        let out = URL(fileURLWithPath: dir)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let looks = [("clean", StyleID.clean), ("manual", StyleID.slate), ("midnight", StyleID.midnight),
                     ("notebook", StyleID.paper), ("poster", StyleID.pop), ("blueprint", StyleID.blueprint)]

        func sheet(_ images: [CGImage], columns: Int, cell: CGSize, to name: String) throws {
            guard !images.isEmpty else { return }
            let pad: CGFloat = 16
            let rows = Int((Double(images.count) / Double(columns)).rounded(.up))
            let w = Int(CGFloat(columns) * (cell.width + pad) + pad), h = Int(CGFloat(rows) * (cell.height + pad) + pad)
            guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            ctx.setFillColor(CGColor(gray: 0.35, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            for (i, image) in images.enumerated() {
                let col = i % columns, row = i / columns
                let x = pad + CGFloat(col) * (cell.width + pad)
                let y = CGFloat(h) - pad - cell.height - CGFloat(row) * (cell.height + pad)
                ctx.draw(image, in: CGRect(x: x, y: y, width: cell.width, height: cell.height))
            }
            if let made = ctx.makeImage(), let png = ImageProcessing.pngData(made) {
                try png.write(to: out.appending(path: name))
            }
        }
        func render(_ page: LaidOutPage, _ input: ExportInput) -> CGImage? {
            PageImage.render(page, scale: 1, image: { input.exportImage($0) }, logo: nil)
        }

        var slides: [CGImage] = [], phone: [CGImage] = []
        for (name, id) in looks {
            var pages: [CGImage] = []
            for layout in GuideLayout.allCases {
                var (guide, images) = FixtureFactory.guide(stepCount: 6, styleID: id)
                guide.layout = layout.rawValue
                let input = ExportInput(guide: guide, images: images, style: Styles.resolved(for: guide), footer: "Quick Shot Guide")
                if let page = LayoutEngine.pages(for: guide, paper: .usLetter, options: input.layoutOptions).first,
                   let image = render(page, input) { pages.append(image) }
                if layout == .auto, LayoutEngine.slides(for: guide, options: input.layoutOptions).count > 1,
                   let image = render(LayoutEngine.slides(for: guide, options: input.layoutOptions)[1], input) { slides.append(image) }
            }
            try sheet(pages, columns: 3, cell: CGSize(width: 612, height: 792), to: "look-\(name)-layouts.png")

            var guide = Guide(title: "Approve a Time-Off Request", styleID: id, layout: GuideLayout.auto.rawValue)
            var images: [Int: CGImage] = [:]
            for (i, shot) in FixtureFactory.phoneShots.enumerated() {
                guide.steps.append(Step(imageFile: "sample-\(i).png", pixelSize: shot.pixelSize, scale: shot.scale, spoken: shot.spoken,
                                        short: CaptionRules.clean(shot.spoken), full: StepText.structure(shot.spoken)))
                if let image = FixtureFactory.image(shot) { images[i] = image }
            }
            let input = ExportInput(guide: guide, images: images, style: Styles.resolved(for: guide), footer: "Quick Shot Guide")
            if let page = LayoutEngine.pages(for: guide, paper: .usLetter, options: input.layoutOptions).first,
               let image = render(page, input) { phone.append(image) }
            // The first page of the phone and tablet sample guides at twice the size, for the store pictures.
            for (device, set) in [("phone", FixtureFactory.phoneShots), ("tablet", FixtureFactory.tabletShots)] {
                var g = Guide(title: "Approve a Time-Off Request", styleID: id, layout: GuideLayout.auto.rawValue)
                var shots: [Int: CGImage] = [:]
                for (i, shot) in set.enumerated() {
                    g.steps.append(Step(imageFile: "sample-\(i).png", pixelSize: shot.pixelSize, scale: shot.scale, spoken: shot.spoken,
                                        short: CaptionRules.clean(shot.spoken), full: StepText.structure(shot.spoken)))
                    if let image = FixtureFactory.image(shot) { shots[i] = image }
                }
                let big = ExportInput(guide: g, images: shots, style: Styles.resolved(for: g), footer: "Quick Shot Guide")
                if let page = LayoutEngine.pages(for: g, paper: .usLetter, options: big.layoutOptions).first,
                   let image = PageImage.render(page, scale: 2, image: { big.exportImage($0) }, logo: nil),
                   let png = ImageProcessing.pngData(image) {
                    try png.write(to: out.appending(path: "page-\(device)-\(name).png"))
                }
            }
        }
        // The sample screenshots themselves, as drawn.
        for (name, set) in [("mac", FixtureFactory.shots), ("phone", FixtureFactory.phoneShots), ("tablet", FixtureFactory.tabletShots)] {
            for (i, shot) in set.enumerated() {
                if let image = FixtureFactory.image(shot), let png = ImageProcessing.pngData(image) {
                    try png.write(to: out.appending(path: "shot-\(name)-\(i).png"))
                }
            }
        }
        try sheet(slides, columns: 3, cell: CGSize(width: 640, height: 360), to: "slides.png")
        try sheet(phone, columns: 3, cell: CGSize(width: 612, height: 792), to: "phone-guide.png")
    }
}
