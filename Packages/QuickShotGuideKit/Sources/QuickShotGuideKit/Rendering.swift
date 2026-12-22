import Foundation
import CoreGraphics
import CoreText
import CoreImage
import ImageIO
import UniformTypeIdentifiers

/// Loading, blurring and downsampling screenshots for export and preview.
public enum ImageProcessing {
    public static func load(_ data: Data) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    public static func load(url: URL) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    public static func pngData(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }

    private static let ciContext = CIContext(options: [.cacheIntermediates: false])

    /// Burns blur boxes (unit rectangles, top-left origin) into the image so they can't be undone.
    public static func flattenBlurs(_ image: CGImage, blurs: [CGRect], style: BlurStyle = .soft) -> CGImage {
        guard !blurs.isEmpty else { return image }
        let w = CGFloat(image.width), h = CGFloat(image.height)
        let base = CIImage(cgImage: image)
        let scale = max(10, min(w, h) / 40)
        let obscured: CIImage
        switch style {
        case .soft:
            obscured = base.clampedToExtent()
                .applyingFilter("CIPixellate", parameters: [kCIInputScaleKey: scale, kCIInputCenterKey: CIVector(x: 0, y: 0)])
                .applyingGaussianBlur(sigma: Double(scale) * 0.8)
        case .pixels:
            obscured = base.clampedToExtent()
                .applyingFilter("CIPixellate", parameters: [kCIInputScaleKey: scale * 1.8, kCIInputCenterKey: CIVector(x: 0, y: 0)])
        case .bar:
            obscured = CIImage(color: CIColor(red: 0, green: 0, blue: 0))
        }
        var output = base
        for u in blurs {
            let r = CGRect(x: u.minX * w, y: (1 - u.maxY) * h, width: u.width * w, height: u.height * h)
                .intersection(base.extent)
            guard !r.isNull, r.width > 0, r.height > 0 else { continue }
            output = obscured.cropped(to: r).composited(over: output)
        }
        return ciContext.createCGImage(output.cropped(to: base.extent), from: base.extent) ?? image
    }

    /// Scales the image down so it is at most `maxPixels` (it is never enlarged).
    public static func downsample(_ image: CGImage, toFit maxPixels: CGSize) -> CGImage {
        let w = CGFloat(image.width), h = CGFloat(image.height)
        let s = min(1, maxPixels.width / w, maxPixels.height / h)
        guard s < 0.98 else { return image }
        let nw = max(1, Int((w * s).rounded())), nh = max(1, Int((h * s).rounded()))
        guard let ctx = CGContext(data: nil, width: nw, height: nh, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return image }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: nw, height: nh))
        return ctx.makeImage() ?? image
    }

    /// The image as it goes into an export: blur burned in, at most twice its placed size.
    public static func exportImage(_ original: CGImage, blurs: [CGRect], placed: CGSize, style: BlurStyle = .soft) -> CGImage {
        let flat = flattenBlurs(original, blurs: blurs, style: style)
        return downsample(flat, toFit: CGSize(width: placed.width * 2, height: placed.height * 2))
    }
}

/// Draws a laid-out page into any Core Graphics context (PDF, bitmap for the preview).
/// The context is expected in its default bottom-left orientation; the renderer flips it.
public enum PageRenderer {
    public static func draw(_ page: LaidOutPage, in ctx: CGContext,
                            image: (ImageBox) -> CGImage?, logo: CGImage?) {
        let h = page.size.height
        ctx.saveGState()
        ctx.translateBy(x: 0, y: h)
        ctx.scaleBy(x: 1, y: -1)
        ctx.setFillColor(page.background.cgColor)
        ctx.fill(CGRect(origin: .zero, size: page.size))

        for element in page.elements {
            switch element {
            case .rect(let r, let fill, let stroke, let lw, let radius):
                let path = CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil)
                if let fill { ctx.setFillColor(fill.cgColor); ctx.addPath(path); ctx.fillPath() }
                if let stroke, lw > 0 { ctx.setStrokeColor(stroke.cgColor); ctx.setLineWidth(lw); ctx.addPath(path); ctx.strokePath() }
            case .ellipse(let r, let fill, let stroke, let lw):
                if let fill { ctx.setFillColor(fill.cgColor); ctx.fillEllipse(in: r) }
                if let stroke, lw > 0 { ctx.setStrokeColor(stroke.cgColor); ctx.setLineWidth(lw); ctx.strokeEllipse(in: r) }
            case .line(let a, let b, let color, let width):
                ctx.setStrokeColor(color.cgColor)
                ctx.setLineWidth(width)
                ctx.move(to: a); ctx.addLine(to: b); ctx.strokePath()
            case .arrow(let a, let b, let color, let width):
                drawArrow(from: a, to: b, color: color, width: width, in: ctx)
            case .grid(let r, let color, let spacing):
                drawGrid(in: ctx, rect: r, color: color, spacing: spacing)
            case .text(let t):
                drawText(t, in: ctx)
            case .image(let box):
                let path = CGPath(roundedRect: box.frame, cornerWidth: box.cornerRadius, cornerHeight: box.cornerRadius, transform: nil)
                if let img = image(box) {
                    ctx.saveGState()
                    ctx.addPath(path); ctx.clip()
                    drawImageUpright(img, in: box.frame, ctx: ctx)
                    ctx.restoreGState()
                } else {
                    ctx.setFillColor(RGBA(r: 0.56, g: 0.56, b: 0.58, a: 0.2).cgColor)
                    ctx.addPath(path); ctx.fillPath()
                }
                if box.borderWidth > 0 {
                    let inset = box.frame.insetBy(dx: box.borderWidth / 2, dy: box.borderWidth / 2)
                    ctx.setStrokeColor(box.borderColor.cgColor)
                    ctx.setLineWidth(box.borderWidth)
                    ctx.addPath(CGPath(roundedRect: inset, cornerWidth: box.cornerRadius, cornerHeight: box.cornerRadius, transform: nil))
                    ctx.strokePath()
                }
            case .logo(let r):
                if let logo {
                    let fitted = LayoutEngine.fit(CGSize(width: logo.width, height: logo.height), maxWidth: r.width, maxHeight: r.height, allowEnlarge: true)
                    let fr = CGRect(x: r.maxX - fitted.width, y: r.minY, width: fitted.width, height: fitted.height)
                    drawImageUpright(logo, in: fr, ctx: ctx)
                }
            }
        }
        ctx.restoreGState()
    }

    /// A line with a filled triangular head at `b`, sized to the line width.
    static func drawArrow(from a: CGPoint, to b: CGPoint, color: RGBA, width w: CGFloat, in ctx: CGContext) {
        let len = hypot(b.x - a.x, b.y - a.y)
        guard len > 0.5 else { return }
        let ux = (b.x - a.x) / len, uy = (b.y - a.y) / len
        let head = min(len * 0.6, w * 4.5), half = w * 2.6
        let base = CGPoint(x: b.x - ux * head, y: b.y - uy * head)
        ctx.saveGState()
        ctx.setStrokeColor(color.cgColor); ctx.setFillColor(color.cgColor)
        ctx.setLineWidth(w); ctx.setLineCap(.round)
        ctx.move(to: a); ctx.addLine(to: CGPoint(x: base.x + ux * w * 0.5, y: base.y + uy * w * 0.5)); ctx.strokePath()
        ctx.move(to: b)
        ctx.addLine(to: CGPoint(x: base.x - uy * half, y: base.y + ux * half))
        ctx.addLine(to: CGPoint(x: base.x + uy * half, y: base.y - ux * half))
        ctx.closePath(); ctx.fillPath()
        ctx.restoreGState()
    }

    static func drawImageUpright(_ img: CGImage, in r: CGRect, ctx: CGContext) {
        ctx.saveGState()
        ctx.translateBy(x: r.minX, y: r.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.interpolationQuality = .high
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: r.width, height: r.height))
        ctx.restoreGState()
    }

    public static func drawGrid(in ctx: CGContext, rect: CGRect, color: RGBA, spacing: CGFloat) {
        guard spacing > 2 else { return }
        ctx.saveGState()
        ctx.setStrokeColor(color.cgColor)
        ctx.setLineWidth(0.5)
        var x = rect.minX + spacing
        while x < rect.maxX { ctx.move(to: CGPoint(x: x, y: rect.minY)); ctx.addLine(to: CGPoint(x: x, y: rect.maxY)); x += spacing }
        var y = rect.minY + spacing
        while y < rect.maxY { ctx.move(to: CGPoint(x: rect.minX, y: y)); ctx.addLine(to: CGPoint(x: rect.maxX, y: y)); y += spacing }
        ctx.strokePath()
        ctx.restoreGState()
    }

    static func drawText(_ t: TextBox, in ctx: CGContext) {
        guard !t.string.isEmpty else { return }
        let attr = Typography.attributedString(t.string, family: t.family, weight: t.weight, size: t.size,
                                               color: t.color, alignment: t.alignment)
        let setter = CTFramesetterCreateWithAttributedString(attr as CFAttributedString)
        var box = t.frame
        if t.centeredVertically {
            let needed = Typography.measure(t.string, family: t.family, weight: t.weight, size: t.size, width: box.width).height
            box = CGRect(x: box.minX, y: box.midY - needed / 2, width: box.width, height: needed)
        }
        ctx.saveGState()
        ctx.textMatrix = .identity
        ctx.translateBy(x: box.minX, y: box.maxY)
        ctx.scaleBy(x: 1, y: -1)
        // A little extra room at the bottom so rounding never drops the last line.
        let path = CGPath(rect: CGRect(x: 0, y: -4, width: box.width, height: box.height + 4), transform: nil)
        let frame = CTFramesetterCreateFrame(setter, CFRange(location: 0, length: 0), path, nil)
        CTFrameDraw(frame, ctx)
        ctx.restoreGState()
    }
}
