// Renders one page of a PDF to PNG at 2.5x. Usage: swift Tools/render-pdf-page.swift <in.pdf> <out.png> [page]
import PDFKit
import AppKit
let doc = PDFDocument(url: URL(fileURLWithPath: CommandLine.arguments[1]))!
let page = doc.page(at: Int(CommandLine.arguments[3]) ?? 0)!
let b = page.bounds(for: .mediaBox), s: CGFloat = 2.5
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(b.width*s), pixelsHigh: Int(b.height*s), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let ctx = NSGraphicsContext.current!.cgContext
ctx.setFillColor(.white); ctx.fill(CGRect(x: 0, y: 0, width: b.width*s, height: b.height*s)); ctx.scaleBy(x: s, y: s)
page.draw(with: .mediaBox, to: ctx); NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
