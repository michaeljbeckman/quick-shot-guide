import AppKit
import QuartzCore

/// The screen between letting go of the mouse and the step card. The dim from the crosshair stays, the
/// selection is held with a white edge while the screenshot is taken, and when the screenshot arrives it
/// lifts from where it was taken and settles in the middle of the screen, where the card takes over.
///
/// Everything here is a layer animated by the system's compositor, so it keeps moving smoothly even if
/// Quick Shot Guide itself is busy for a moment. Clicks pass straight through it, and like all of Quick Shot Guide's
/// windows it never appears in a screenshot.
final class CaptureStage {
    private let panel: NSPanel
    private let dim = CALayer()
    private let hold = CALayer()
    private let shot = CALayer()
    private let picture = CALayer()
    private let origin: CGPoint
    private var gone = false

    /// The dim while the crosshair is up; the stage starts at the same strength so nothing flickers.
    static let restDim = Float(SelectionView.dim)
    /// The dim behind the step card. Deep enough that the copy of the screenshot in the card can't be
    /// mistaken for the page underneath it.
    static let cardDim: Float = 0.5
    static let liftDuration: CFTimeInterval = 0.3
    /// The same rounding as the shot in the step card.
    static let corner: CGFloat = 8

    private static var still: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// `selection` is in AppKit screen coordinates.
    init(screen: NSScreen, selection: CGRect) {
        origin = screen.frame.origin
        panel = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        // Above the app being documented, below the step card.
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue - 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        let view = NSView(frame: CGRect(origin: .zero, size: screen.frame.size))
        view.wantsLayer = true
        panel.contentView = view
        panel.setFrame(screen.frame, display: false)
        guard let root = view.layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dim.frame = root.bounds
        dim.backgroundColor = NSColor.black.cgColor
        dim.opacity = Self.restDim
        root.addSublayer(dim)
        hold.frame = local(selection)
        hold.borderColor = NSColor.white.withAlphaComponent(0.9).cgColor
        hold.borderWidth = 1
        // The selection itself stays clear, as it was under the crosshair: what you chose is what is lit.
        let hole = CAShapeLayer()
        let path = CGMutablePath()
        path.addRect(root.bounds)
        path.addRect(local(selection))
        hole.path = path
        hole.fillRule = .evenOdd
        dim.mask = hole
        root.addSublayer(hold)
        shot.isHidden = true
        shot.shadowColor = NSColor.black.cgColor
        shot.shadowOffset = CGSize(width: 0, height: -10)
        shot.shadowRadius = 22
        shot.shadowOpacity = 0
        picture.contentsGravity = .resize
        picture.cornerRadius = Self.corner
        picture.masksToBounds = true
        shot.addSublayer(picture)
        root.addSublayer(shot)
        CATransaction.commit()
    }

    private func local(_ r: CGRect) -> CGRect {
        CGRect(x: r.minX - origin.x, y: r.minY - origin.y, width: r.width, height: r.height)
    }

    func show() {
        panel.orderFrontRegardless()
    }

    /// The screenshot lifts from `selection` and settles at `target` (AppKit screen coordinates), then `landed` runs.
    /// With Reduce Motion on nothing travels: the dim deepens and `landed` runs at once.
    func lift(_ image: CGImage, from selection: CGRect, to target: CGRect, landed: @escaping () -> Void) {
        guard !gone else { landed(); return }
        let from = local(selection), to = local(target)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dim.mask = nil
        hold.isHidden = true
        dim.opacity = Self.cardDim
        guard !Self.still, to.width > 0, to.height > 0 else {
            CATransaction.commit()
            landed()
            return
        }
        // The shadow lives on `shot`; the picture inside it has the rounded corners.
        shot.frame = to
        shot.shadowPath = CGPath(roundedRect: shot.bounds, cornerWidth: Self.corner, cornerHeight: Self.corner, transform: nil)
        shot.shadowOpacity = 0.4
        picture.frame = shot.bounds
        picture.contents = image
        shot.isHidden = false
        CATransaction.commit()

        // One transform carries the whole thing from where it was taken to where it lands.
        var start = CATransform3DMakeTranslation(from.midX - to.midX, from.midY - to.midY, 0)
        start = CATransform3DScale(start, from.width / to.width, from.height / to.height, 1)
        let timing = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1)
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            landed()
            // The card fades in over its own copy of the picture; then this one goes.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
                guard let self else { return }
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                self.shot.isHidden = true
                self.picture.contents = nil
                CATransaction.commit()
            }
        }
        let move = CABasicAnimation(keyPath: "transform")
        move.fromValue = NSValue(caTransform3D: start)
        move.toValue = NSValue(caTransform3D: CATransform3DIdentity)
        move.duration = Self.liftDuration
        move.timingFunction = timing
        shot.add(move, forKey: "lift")
        let shadow = CABasicAnimation(keyPath: "shadowOpacity")
        shadow.fromValue = 0
        shadow.toValue = 0.4
        shadow.duration = Self.liftDuration
        shot.add(shadow, forKey: "shadow")
        let deepen = CABasicAnimation(keyPath: "opacity")
        deepen.fromValue = Self.restDim
        deepen.toValue = Self.cardDim
        deepen.duration = Self.liftDuration
        dim.add(deepen, forKey: "deepen")
        CATransaction.commit()
    }

    /// Takes the stage away. Not animated when the crosshair is about to come straight back with its own dim.
    func dismiss(animated: Bool) {
        guard !gone else { return }
        gone = true
        guard animated, !Self.still else { panel.orderOut(nil); return }
        let panel = self.panel
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.18
            panel.animator().alphaValue = 0
        }, completionHandler: {
            MainActor.assumeIsolated { panel.orderOut(nil) }
        })
    }
}
