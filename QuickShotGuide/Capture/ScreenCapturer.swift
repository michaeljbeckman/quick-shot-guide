import AppKit
import ScreenCaptureKit
import QuickShotGuideKit

/// Takes the screenshot for a step with ScreenCaptureKit, leaving out Quick Shot Guide's own windows.
enum ScreenCapturer {
    struct Shot {
        let image: CGImage
        let scale: CGFloat
    }

    enum Failure: LocalizedError {
        case noPermission
        case noDisplay
        var errorDescription: String? {
            switch self {
            case .noPermission: String(localized: "Quick Shot Guide doesn’t have Screen Recording permission.")
            case .noDisplay: String(localized: "That display isn’t available any more.")
            }
        }
    }

    /// The stress test takes screenshots at this many pixels per point, to stand in for a Retina display.
    static var testScale: CGFloat?

    static func displayID(of screen: NSScreen) -> CGDirectDisplayID? {
        screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    }

    /// AppKit global coordinates (bottom-left origin) → the display's own point space (top-left origin),
    /// which is what `SCStreamConfiguration.sourceRect` expects.
    static func displayLocalRect(_ rect: CGRect, screenFrame: CGRect) -> CGRect {
        let clipped = rect.intersection(screenFrame)
        return CGRect(x: clipped.minX - screenFrame.minX,
                      y: screenFrame.maxY - clipped.maxY,
                      width: clipped.width, height: clipped.height).integral
    }

    /// Fetches shareable content early (when the overlay appears) so the capture itself is fast.
    static func prefetchContent() -> ContentPrefetch { ContentPrefetch() }

    /// Captures `rect` (AppKit global coordinates) on `screen` at the display's native scale.
    /// With `window`, only that window is captured, whole and without its shadow, so nothing in front of it
    /// (another app, a notification) is in the step; `rect` is then that window's frame.
    static func capture(rect: CGRect, on screen: NSScreen, showsCursor: Bool,
                        content prefetched: SCShareableContent?, window windowID: CGWindowID? = nil) async throws -> Shot {
        guard CGPreflightScreenCaptureAccess() else { throw Failure.noPermission }
        guard let id = displayID(of: screen) else { throw Failure.noDisplay }
        var content: SCShareableContent
        if let prefetched {
            content = prefetched
        } else {
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        }
        // A listing from a moment ago may not know a display that has just been plugged in: ask again.
        if prefetched != nil, !content.displays.contains(where: { $0.displayID == id }) {
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        }
        guard let display = content.displays.first(where: { $0.displayID == id }) else {
            throw Failure.noDisplay
        }
        if let windowID {
            // A window opened a moment ago may not be in an earlier listing.
            if !content.windows.contains(where: { $0.windowID == windowID }) {
                content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            }
            if let window = content.windows.first(where: { $0.windowID == windowID }) {
                let scale = testScale ?? screen.backingScaleFactor
                let config = SCStreamConfiguration()
                config.width = max(1, Int(window.frame.width * scale))
                config.height = max(1, Int(window.frame.height * scale))
                config.showsCursor = showsCursor
                config.ignoreShadowsSingleWindow = true
                config.captureResolution = .best
                config.colorSpaceName = CGColorSpace.sRGB
                let image = try await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: window),
                                                                        configuration: config)
                return Shot(image: image, scale: scale)
            }
        }
        let pid = ProcessInfo.processInfo.processIdentifier
        let me = content.applications.filter { $0.processID == pid }
        let filter: SCContentFilter
        if me.isEmpty {
            let mine = content.windows.filter { $0.owningApplication?.processID == pid }
            filter = SCContentFilter(display: display, excludingWindows: mine)
        } else {
            filter = SCContentFilter(display: display, excludingApplications: me, exceptingWindows: [])
        }
        let scale = testScale ?? screen.backingScaleFactor
        let local = displayLocalRect(rect, screenFrame: screen.frame)
        let config = SCStreamConfiguration()
        config.sourceRect = local
        config.width = max(1, Int(local.width * scale))
        config.height = max(1, Int(local.height * scale))
        config.showsCursor = showsCursor
        config.captureResolution = .best
        config.colorSpaceName = CGColorSpace.sRGB
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        return Shot(image: image, scale: scale)
    }
}

/// The list of displays and apps a screenshot needs, fetched while the person is still dragging.
final class ContentPrefetch {
    /// The most recent list. A capture needs only the display and Quick Shot Guide itself from it, and those
    /// don't change from one step to the next, so a quick drag never waits for a new list.
    private static var last: SCShareableContent?
    private var content: SCShareableContent?
    private var task: Task<Void, Never>?

    init() {
        task = Task { [weak self] in
            let c = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            self?.content = c
            if let c { Self.last = c }
        }
    }

    /// The list is in hand (now or from an earlier capture). False while macOS is still asking the person.
    var isReady: Bool { content != nil || Self.last != nil }

    func value() async -> SCShareableContent? {
        if let content { return content }
        if let last = Self.last { return last }
        await task?.value
        return content
    }
}

/// A copy of a screenshot made ready for the screen it will be shown on: no larger than it will appear,
/// and already in that display's own colours. Handed a screenshot as it comes, the system converts it on
/// the main thread at the moment it first appears, and a Retina screenshot is big enough for that to be
/// felt as a hitch (measured: 24 to 60 ms for a full screen at Retina size, against 0.2 ms for a copy made
/// this way). The copy is made off the main thread; the saved screenshot is untouched.
nonisolated enum DisplayImage {
    static func prepare(_ image: CGImage, pixels: CGSize, space: CGColorSpace?) -> CGImage {
        let w = min(image.width, max(1, Int(pixels.width.rounded())))
        let h = min(image.height, max(1, Int(pixels.height.rounded())))
        let info = CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        func context(_ space: CGColorSpace) -> CGContext? {
            CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: info)
        }
        var ctx: CGContext?
        if let space, space.model == .rgb { ctx = context(space) }
        if ctx == nil, let srgb = CGColorSpace(name: CGColorSpace.sRGB) { ctx = context(srgb) }
        guard let ctx else { return image }
        ctx.interpolationQuality = (w == image.width && h == image.height) ? .none : .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage() ?? image
    }
}

/// Screenshots on their way to disk. Turning a Retina screenshot into a PNG takes long enough to feel,
/// so it never happens on the main thread.
nonisolated enum ImageWrites {
    /// Every write in flight, so quitting can wait for them.
    static let inFlight = DispatchGroup()

    /// Starts writing `image` as `file`. The task's value is the error, or nil when the PNG is on disk.
    static func start(_ image: CGImage, as file: String, in store: GuideStore, guideID: UUID) -> Task<Error?, Never> {
        inFlight.enter()
        return Task.detached(priority: .userInitiated) { () -> Error? in
            defer { inFlight.leave() }
            guard let png = ImageProcessing.pngData(image) else { return CocoaError(.fileWriteUnknown) }
            do {
                try store.writeImage(png, named: file, guideID: guideID)
                return nil
            } catch {
                return error
            }
        }
    }

    /// Writes `image` and returns its file name: for steps with no card to show first (Shoot on Every Click, Retake).
    static func write(_ image: CGImage, in store: GuideStore, guideID: UUID) async throws -> String {
        let file = store.newImageName()
        if let error = await start(image, as: file, in: store, guideID: guideID).value { throw error }
        return file
    }
}
