// Draws the app icon (a capture frame around two numbered steps) at every size, in Core Graphics.
// Usage, from the project folder: swift Tools/make-icon.swift
import AppKit

func rgb(_ hex: UInt32) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
}

/// The same drawing as `AppMarkShape` in QuickShotGuideKit.
func mark() -> CGPath {
    let p = CGMutablePath()
    for x in [false, true] {
        for y in [false, true] {
            let t = CGAffineTransform(a: x ? -1 : 1, b: 0, c: 0, d: y ? -1 : 1, tx: x ? 512 : 0, ty: y ? 512 : 0)
            let corner = CGMutablePath()
            corner.move(to: CGPoint(x: 68, y: 176))
            corner.addLine(to: CGPoint(x: 68, y: 116))
            corner.addArc(tangent1End: CGPoint(x: 68, y: 68), tangent2End: CGPoint(x: 116, y: 68), radius: 48)
            corner.addLine(to: CGPoint(x: 176, y: 68))
            p.addPath(corner.copy(strokingWithWidth: 48, lineCap: .round, lineJoin: .round, miterLimit: 10), transform: t)
        }
    }
    for y in [202, 310] as [CGFloat] {
        p.addEllipse(in: CGRect(x: 140, y: y - 28, width: 56, height: 56))
        p.addRoundedRect(in: CGRect(x: 226, y: y - 22, width: 146, height: 44), cornerWidth: 22, cornerHeight: 22)
    }
    return p
}

/// `mac`: a rounded square on the macOS icon grid. Otherwise the full square iOS rounds itself.
func icon(_ px: Int, mac: Bool) -> Data {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let info = mac ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast
    let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: info.rawValue)!
    let s = CGFloat(px)
    let body = CGRect(x: 0, y: 0, width: s, height: s).insetBy(dx: mac ? s * 100 / 1024 : 0, dy: mac ? s * 100 / 1024 : 0)
    if mac {
        ctx.addPath(CGPath(roundedRect: body, cornerWidth: body.width * 0.225, cornerHeight: body.width * 0.225, transform: nil))
        ctx.clip()
    }
    let fill = CGGradient(colorsSpace: space, colors: [rgb(0x17A398), rgb(0x0B5F6B)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(fill, start: CGPoint(x: 0, y: body.maxY), end: CGPoint(x: 0, y: body.minY), options: [])
    let side = body.width * 0.72
    ctx.translateBy(x: s / 2 - side / 2, y: s / 2 + side / 2)
    ctx.scaleBy(x: side / 512, y: -side / 512)
    ctx.addPath(mark()); ctx.setFillColor(rgb(0xFFFFFF)); ctx.fillPath()
    return NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!
}

let macSet = URL(fileURLWithPath: "QuickShotGuide/Resources/Assets.xcassets/AppIcon.appiconset")
for size in [16, 32, 128, 256, 512] {
    try! icon(size, mac: true).write(to: macSet.appending(path: "icon_\(size)x\(size).png"))
    try! icon(size * 2, mac: true).write(to: macSet.appending(path: "icon_\(size)x\(size)@2x.png"))
}
try! icon(1024, mac: false).write(to: URL(fileURLWithPath: "QuickShotGuideMobile/Assets.xcassets/AppIcon.appiconset/icon-1024.png"))
