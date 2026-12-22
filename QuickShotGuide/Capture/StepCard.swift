import AppKit
import SwiftUI
import QuickShotGuideKit

/// Where the pieces of the step card go. The card always sits in the middle of the screen, whatever part
/// of it was captured: the tool strip, the shot under it, the caption row under that. A shot too big to
/// fit is shown smaller; the saved screenshot is untouched.
struct StepCardPlan: Equatable {
    /// The whole card, in AppKit screen coordinates.
    var frame: CGRect
    /// The tool strip, inside the card (top-left origin); nil when the tools are switched off.
    var strip: CGRect?
    /// The shot, inside the card (top-left origin).
    var image: CGRect
    /// The caption row, inside the card (top-left origin).
    var caption: CGRect

    var imageSize: CGSize { image.size }

    /// The shot's place on screen (AppKit coordinates): where the screenshot lands when it lifts into the card.
    var imageOnScreen: CGRect {
        CGRect(x: frame.minX + image.minX, y: frame.maxY - image.maxY, width: image.width, height: image.height)
    }

    /// Between the strip and the shot.
    static let stripGap: CGFloat = 8
    /// Between the shot and the caption row.
    static let captionGap: CGFloat = 12
    /// Kept clear at the edges of the screen.
    static let margin: CGFloat = 24
    /// How much taller the caption row gets with a long caption (three lines and a status line). A big shot
    /// leaves this much room under the row, so the row never grows off the screen.
    static let captionGrowth: CGFloat = 56

    static func make(shot: CGSize, visible: CGRect, captionSize: CGSize, showsTools: Bool = true,
                     stripHeight: CGFloat = WorkbenchStrip.height, minStripWidth: CGFloat = 420) -> StepCardPlan {
        let stripSpace = showsTools ? stripHeight + stripGap : 0
        let roomWidth = max(120, visible.width - margin * 2)
        let roomHeight = max(80, visible.height - margin * 2 - stripSpace - captionGap - captionSize.height - captionGrowth)
        let w = max(shot.width, 1), h = max(shot.height, 1)
        // Never enlarged: a small shot stays the size it was taken.
        let scale = min(1, roomWidth / w, roomHeight / h)
        let imageSize = CGSize(width: max(1, (w * scale).rounded()), height: max(1, (h * scale).rounded()))
        let captionWidth = min(captionSize.width, roomWidth)
        let stripWidth = showsTools ? min(max(imageSize.width, minStripWidth), roomWidth) : 0
        let cardWidth = max(imageSize.width, captionWidth, stripWidth)
        let cardHeight = stripSpace + imageSize.height + captionGap + captionSize.height
        // Centred, but a card nearly as tall as the screen sits a little high, keeping the room under its caption row.
        let y = max(visible.midY - cardHeight / 2, min(visible.minY + margin + captionGrowth, visible.maxY - margin - cardHeight))
        let frame = CGRect(x: (visible.midX - cardWidth / 2).rounded(), y: y.rounded(), width: cardWidth, height: cardHeight)
        let strip = showsTools ? CGRect(x: ((cardWidth - stripWidth) / 2).rounded(), y: 0, width: stripWidth, height: stripHeight) : nil
        let image = CGRect(x: ((cardWidth - imageSize.width) / 2).rounded(), y: stripSpace,
                           width: imageSize.width, height: imageSize.height)
        let caption = CGRect(x: ((cardWidth - captionWidth) / 2).rounded(), y: image.maxY + captionGap,
                             width: captionWidth, height: captionSize.height)
        return StepCardPlan(frame: frame, strip: strip, image: image, caption: caption)
    }
}

/// One card for a step: the shot with its tools, and the caption row, in a single panel.
struct StepCardView: View {
    let workbench: WorkbenchModel
    let caption: CaptionBarModel
    let plan: StepCardPlan

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let strip = plan.strip {
                WorkbenchStrip(model: workbench)
                    .frame(width: strip.width, height: strip.height)
                    .offset(x: strip.minX, y: strip.minY)
            }
            WorkbenchCanvas(model: workbench, imageSize: plan.imageSize, tools: plan.strip != nil)
                .offset(x: plan.image.minX, y: plan.image.minY)
            // The row keeps its top edge and grows downward as a long caption wraps.
            CaptionBarView(model: caption)
                .frame(width: plan.caption.width)
                .frame(minHeight: plan.caption.height)
                .fixedSize(horizontal: false, vertical: true)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.white.opacity(0.12)))
                .shadow(color: .black.opacity(0.28), radius: 14, y: 6)
                .offset(x: plan.caption.minX, y: plan.caption.minY)
        }
        .frame(width: plan.frame.width, height: plan.frame.height, alignment: .topLeading)
    }
}

final class StepCardPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    let plan: StepCardPlan
    /// Room round the card inside the panel, so its shadows aren't cut off at the panel's edge and the
    /// caption row has somewhere to grow.
    static let bleed: CGFloat = 96

    private static var measuredCaptionHeight: CGFloat?

    /// The caption row has a fixed width and a measured height (one line; it grows by itself from there).
    /// Measured once: the measuring costs a few milliseconds, and every step card would pay it.
    static var captionSize: CGSize {
        if let h = measuredCaptionHeight { return CGSize(width: CaptionBarView.width, height: h) }
        let model = CaptionBarModel(stepNumber: 1, dictation: DictationService(), locale: .current, floating: true)
        let probe = NSHostingView(rootView: CaptionBarView(model: model).frame(width: CaptionBarView.width))
        let h = max(probe.fittingSize.height, 56)
        measuredCaptionHeight = h
        return CGSize(width: CaptionBarView.width, height: h)
    }

    /// `shot` is the screenshot's size in points; `visible` the usable part of the screen it was taken on.
    convenience init(workbench: WorkbenchModel, caption: CaptionBarModel, shot: CGSize, visible: CGRect, showsTools: Bool = true) {
        self.init(workbench: workbench, caption: caption,
                  plan: StepCardPlan.make(shot: shot, visible: visible, captionSize: Self.captionSize, showsTools: showsTools))
    }

    init(workbench: WorkbenchModel, caption: CaptionBarModel, plan: StepCardPlan) {
        self.plan = plan
        let frame = plan.frame.insetBy(dx: -Self.bleed, dy: -Self.bleed)
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .floating
        isFloatingPanel = true
        hidesOnDeactivate = false
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        let host = NSHostingView(rootView: StepCardView(workbench: workbench, caption: caption, plan: plan).padding(Self.bleed))
        host.sizingOptions = []   // the panel's size is the plan's, whatever the caption row grows to
        contentView = host
        setFrame(frame, display: true)
    }

    /// Builds a card that is never shown, so the pieces a real one needs are already loaded.
    static func warmUp() {
        let store = GuideStore(root: FileManager.default.temporaryDirectory.appending(path: "QuickShotGuideWarmUp"))
        let doc = GuideDocument(guide: Guide(), store: store)
        doc.isDeleted = true   // never written anywhere
        guard let ctx = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue),
              let image = ctx.makeImage() else { return }
        let caption = CaptionBarModel(stepNumber: 1, dictation: DictationService(), locale: .current, floating: true)
        let card = StepCardPanel(workbench: WorkbenchModel(doc: doc, stepID: UUID(), original: image), caption: caption,
                                 shot: CGSize(width: 400, height: 240), visible: CGRect(x: 0, y: 0, width: 1280, height: 800))
        card.contentView?.layoutSubtreeIfNeeded()
        card.close()
    }

    /// Puts the card in place and gives it the keyboard, still invisible: the screenshot is on its way
    /// to the middle of the screen, and typing or talking can start before it lands.
    func present() {
        alphaValue = 0
        orderFrontRegardless()
        makeKey()
    }

    /// Shows the card, once the screenshot has landed where the card's own copy of it sits.
    func reveal() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { alphaValue = 1; return }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.12
            animator().alphaValue = 1
        }
    }

    override func cancelOperation(_ sender: Any?) {
        // Esc is handled by the caption row.
    }
}

/// The saved shot shrinking into the menu bar glyph: the moment a step lands.
enum ShotFlight {
    static func fly(_ image: CGImage, from: CGRect, to target: CGRect?) {
        guard let target, from.width > 4, from.height > 4,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let window = NSWindow(contentRect: from, styleMask: .borderless, backing: .buffered, defer: false)
        window.level = .statusBar
        window.isOpaque = false
        window.backgroundColor = .clear
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        window.hasShadow = true
        // A layer, not an image view: the picture is stretched by the graphics card as the window shrinks,
        // rather than redrawn for every frame.
        let view = NSView(frame: CGRect(origin: .zero, size: from.size))
        view.wantsLayer = true
        view.layer?.contents = image
        view.layer?.contentsGravity = .resize
        view.layer?.cornerRadius = 6
        view.layer?.masksToBounds = true
        window.contentView = view
        window.orderFrontRegardless()
        let end = CGRect(x: target.midX - 11, y: target.midY - 8, width: 22, height: 16)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.36
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.5, 0, 0.2, 1)
            window.animator().setFrame(end, display: true)
            window.animator().alphaValue = 0.1
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(420))
            window.orderOut(nil)
        }
    }
}
