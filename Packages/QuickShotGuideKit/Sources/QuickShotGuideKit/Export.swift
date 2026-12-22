import Foundation
import CoreGraphics

/// Everything an export needs: the guide, its screenshots and the look.
public struct ExportInput: Sendable {
    public var guide: Guide
    /// The original screenshot for each step, by index. Missing images export as an empty frame.
    public var images: [Int: CGImage]
    public var style: StyleDefinition
    public var footer: String
    public var logo: CGImage?
    public var date: Date
    /// Landscape pages for the PDF (slides are always wide).
    public var landscape = false

    /// Each framed step is drawn cut to its framing (`Framing`); pass `framed: false` for the whole captures.
    public init(guide: Guide, images: [Int: CGImage], style: StyleDefinition, footer: String, logo: CGImage? = nil, date: Date = .now,
                framed: Bool = true) {
        let (g, imgs) = framed ? Framing.applied(guide, images: images) : (guide, images)
        self.guide = g
        self.images = imgs
        self.style = style
        self.footer = footer
        self.logo = logo
        self.date = date
    }

    /// Loads every screenshot of a stored guide.
    public static func load(_ guide: Guide, store: GuideStore, style: StyleDefinition, footer: String,
                            logo: CGImage? = nil, date: Date = .now) -> ExportInput {
        var images: [Int: CGImage] = [:]
        for (i, step) in guide.steps.enumerated() {
            if let img = ImageProcessing.load(url: store.imageURL(guide, step)) { images[i] = img }
        }
        return ExportInput(guide: guide, images: images, style: style, footer: footer, logo: logo, date: date)
    }

    public var layoutOptions: LayoutOptions {
        LayoutOptions(style: style, footer: footer,
                      logoSize: logo.map { CGSize(width: $0.width, height: $0.height) }, date: date, landscape: landscape)
    }

    public func exportImage(_ box: ImageBox) -> CGImage? {
        guard let original = images[box.stepIndex], guide.steps.indices.contains(box.stepIndex) else { return nil }
        let step = guide.steps[box.stepIndex]
        return ImageProcessing.exportImage(original, blurs: step.blurs, placed: box.frame.size, style: step.blurStyle ?? .soft)
    }
}

public enum PDFExporter {
    public enum Failure: Error { case contextCreation }

    public static func pages(_ input: ExportInput, paper: PaperSize) -> [LaidOutPage] {
        LayoutEngine.pages(for: input.guide, paper: paper, options: input.layoutOptions)
    }

    /// The finished PDF. Title is the guide title; creator is "Quick Shot Guide".
    public static func data(_ input: ExportInput, paper: PaperSize) throws -> Data {
        let pages = pages(input, paper: paper)
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data as CFMutableData) else { throw Failure.contextCreation }
        var media = CGRect(origin: .zero, size: paper.size(landscape: input.landscape))
        let info: [CFString: Any] = [
            kCGPDFContextTitle: input.guide.displayTitle,
            kCGPDFContextCreator: "Quick Shot Guide",
        ]
        guard let ctx = CGContext(consumer: consumer, mediaBox: &media, info as CFDictionary) else { throw Failure.contextCreation }
        for page in pages {
            ctx.beginPDFPage([kCGPDFContextMediaBox: CGRect(origin: .zero, size: page.size)] as CFDictionary)
            PageRenderer.draw(page, in: ctx, image: { input.exportImage($0) }, logo: input.logo)
            ctx.endPDFPage()
        }
        ctx.closePDF()
        return data as Data
    }

    public static func write(_ input: ExportInput, paper: PaperSize, to url: URL) throws {
        try data(input, paper: paper).write(to: url, options: .atomic)
    }
}

public enum AnnotatedImage {
    /// The step's screenshot at full resolution with its blurs burned in and its markup drawn on top,
    /// in the style's mark colour. Used for Copy Image.
    public static func render(_ original: CGImage, step: Step, style: StyleDefinition) -> CGImage {
        let flat = ImageProcessing.flattenBlurs(original, blurs: step.blurs, style: step.blurStyle ?? .soft)
        guard !step.marks.isEmpty else { return flat }
        let size = step.pointSize.width > 0 ? step.pointSize : CGSize(width: original.width, height: original.height)
        let frame = CGRect(origin: .zero, size: size)
        var page = LaidOutPage(size: size, background: RGBA(hex: "FFFFFF"), elements: [], stepIndices: [0])
        page.elements = [.image(ImageBox(frame: frame, stepIndex: 0, cornerRadius: 0, borderColor: RGBA(hex: "FFFFFF"), borderWidth: 0))]
            + LayoutEngine.markElements(step.marks, in: frame, color: style.mark, font: style.headingFont)
        return PageImage.render(page, scale: CGFloat(original.width) / size.width, image: { _ in flat }, logo: nil) ?? flat
    }
}

/// Renders one laid-out page to a bitmap (the live preview and Copy Page use this).
public enum PageImage {
    public static func render(_ page: LaidOutPage, scale: CGFloat, image: (ImageBox) -> CGImage?, logo: CGImage?) -> CGImage? {
        let w = Int(page.size.width * scale), h = Int(page.size.height * scale)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        PageRenderer.draw(page, in: ctx, image: image, logo: logo)
        return ctx.makeImage()
    }
}
