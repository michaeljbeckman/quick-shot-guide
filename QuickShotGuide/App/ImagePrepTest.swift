import AppKit
import SwiftUI
import QuickShotGuideKit

/// `Quick Shot Guide --self-test imageprep`: how long the main thread is held when a screenshot is first put on
/// screen, for each way of handing it over. This is what decides how the step card is given its picture.
enum ImagePrepTest {
    static func describe(_ image: CGImage) -> String {
        let name = (image.colorSpace?.name as String?) ?? "unnamed"
        return "\(image.width)x\(image.height) bpc\(image.bitsPerComponent) bpp\(image.bitsPerPixel) alpha\(image.alphaInfo.rawValue) info\(image.bitmapInfo.rawValue) \(name)"
    }

    static func redraw(_ image: CGImage, space: CGColorSpace, info: UInt32) -> CGImage? {
        guard let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: space, bitmapInfo: info) else { return nil }
        ctx.interpolationQuality = .none
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return ctx.makeImage()
    }

    /// Milliseconds the main thread spends committing a layer whose contents is `image`.
    static func layerCommit(_ image: CGImage, on screen: NSScreen) async -> Double {
        let size = CGSize(width: CGFloat(image.width) / 2, height: CGFloat(image.height) / 2)
        let window = NSWindow(contentRect: CGRect(origin: screen.frame.origin, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        let view = NSView(frame: CGRect(origin: .zero, size: size))
        view.wantsLayer = true
        window.contentView = view
        window.alphaValue = 0.02
        window.orderFrontRegardless()
        try? await Task.sleep(for: .milliseconds(200))
        let t = DispatchTime.now().uptimeNanoseconds
        view.layer?.contents = image
        CATransaction.flush()
        let ms = Double(DispatchTime.now().uptimeNanoseconds - t) / 1e6
        try? await Task.sleep(for: .milliseconds(150))
        window.orderOut(nil)
        return (ms * 10).rounded() / 10
    }

    /// The worst main-thread hitch while a SwiftUI Image of `image` first appears.
    static func swiftUICommit(_ image: CGImage, on screen: NSScreen) async -> Double {
        let size = CGSize(width: CGFloat(image.width) / 2, height: CGFloat(image.height) / 2)
        let window = NSWindow(contentRect: CGRect(origin: screen.frame.origin, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.alphaValue = 0.02
        let dog = MainThreadWatchdog()
        dog.enter("show")
        window.contentView = NSHostingView(rootView: Image(decorative: image, scale: 2).resizable().frame(width: size.width, height: size.height))
        window.orderFrontRegardless()
        try? await Task.sleep(for: .milliseconds(400))
        let worst = dog.stop()["show"]?["worstMs"] ?? 0
        window.orderOut(nil)
        return worst
    }

    static func run() async -> [String: Any] {
        var out: [String: Any] = [:]
        guard CGPreflightScreenCaptureAccess(), let screen = NSScreen.main else { return ["pass": false, "reason": "no screen recording"] }
        ScreenCapturer.testScale = StressTest.number("--scale").map { CGFloat($0) }
        guard let shot = try? await ScreenCapturer.capture(rect: screen.visibleFrame, on: screen, showsCursor: false, content: nil) else {
            return ["pass": false, "reason": "capture failed"]
        }
        let raw = shot.image
        out["raw"] = describe(raw)
        out["screenSpace"] = (screen.colorSpace?.cgColorSpace?.name as String?) ?? (screen.colorSpace?.localizedName ?? "?")
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        let bgra = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        let bgrx = CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        let rgba = CGImageAlphaInfo.premultipliedLast.rawValue
        var variants: [(String, CGImage)] = [("raw", raw)]
        var t = Date()
        if let i = redraw(raw, space: srgb, info: bgra) { variants.append(("sRGB BGRA premultiplied", i)); out["redrawMs sRGB BGRA"] = Int(Date().timeIntervalSince(t) * 1000) }
        if let i = redraw(raw, space: srgb, info: bgrx) { variants.append(("sRGB BGRX opaque", i)) }
        if let i = redraw(raw, space: srgb, info: rgba) { variants.append(("sRGB RGBA premultiplied", i)) }
        t = Date()
        if let space = screen.colorSpace?.cgColorSpace, let i = redraw(raw, space: space, info: bgrx) {
            variants.append(("screen space BGRX", i)); out["redrawMs screen"] = Int(Date().timeIntervalSince(t) * 1000)
        }
        if let png = ImageProcessing.pngData(raw), let i = ImageProcessing.load(png) { variants.append(("read back from PNG", i)) }
        var rows: [[String: Any]] = []
        for (name, image) in variants {
            let layer1 = await layerCommit(image, on: screen)
            let layer2 = await layerCommit(image, on: screen)
            let ui = await swiftUICommit(image, on: screen)
            rows.append(["how": name, "format": describe(image), "layerFirstMs": layer1, "layerAgainMs": layer2, "swiftUIWorstHitchMs": ui])
        }
        out["rows"] = rows
        out["pass"] = true
        return out
    }
}
