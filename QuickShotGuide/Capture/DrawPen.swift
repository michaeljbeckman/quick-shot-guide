import AppKit
import SwiftUI

/// Drawing on the screen while recording. Hold Control and Shift: the pointer becomes a pen. A clear overlay
/// takes the mouse while the keys are held, so dragging draws instead of acting on the app underneath. The
/// stroke shows as you draw and fades when you let go; the finished stroke is handed over (AppKit global
/// points) to become a mark. The keys are read by polling the modifier state: no key monitor, no event tap,
/// no permission.
@MainActor
final class DrawPen {
    /// Control and Shift held, nothing else: rarely used alone, and not VoiceOver's Control-Option.
    static let keys: NSEvent.ModifierFlags = [.control, .shift]

    private var timer: Timer?
    private var overlays: [PenOverlay] = []
    private var stroke: [CGPoint] = []
    private let onStroke: ([CGPoint]) -> Void

    init(onStroke: @escaping ([CGPoint]) -> Void) {
        self.onStroke = onStroke
    }

    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        hide()
    }

    var isDrawing: Bool { !overlays.isEmpty }

    private func poll() {
        let held = NSEvent.modifierFlags.intersection([.control, .shift, .option, .command]) == Self.keys
        if held && overlays.isEmpty { show() }
        if !held && !overlays.isEmpty { finish() }
    }

    private func show() {
        stroke = []
        for screen in NSScreen.screens {
            let o = PenOverlay(screen: screen) { [weak self] p in self?.stroke.append(p) }
            o.orderFrontRegardless()
            overlays.append(o)
        }
        NSCursor.crosshair.push()
    }

    private func finish() {
        let points = stroke
        stroke = []
        for o in overlays { o.fadeOut() }
        overlays = []
        NSCursor.pop()
        if points.count >= 2 { onStroke(points) }
    }

    private func hide() {
        if !overlays.isEmpty { NSCursor.pop() }
        for o in overlays { o.orderOut(nil) }
        overlays = []
        stroke = []
    }
}

/// One screen's clear drawing layer.
final class PenOverlay: NSPanel {
    private let model = PenStrokeModel()

    init(screen: NSScreen, onPoint: @escaping (CGPoint) -> Void) {
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        ignoresMouseEvents = false
        let origin = screen.frame.origin
        let view = PenCanvas(model: model, origin: origin) { local in
            onPoint(CGPoint(x: origin.x + local.x, y: origin.y + local.y))
        }
        contentView = view
    }

    override var canBecomeKey: Bool { false }

    func fadeOut() {
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.9
            animator().alphaValue = 0
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated { self?.orderOut(nil) }
        }
    }
}

final class PenStrokeModel {
    var points: [CGPoint] = []
}

/// Draws the stroke as it is made: a soft white glow under a bright line, smoothed.
final class PenCanvas: NSView {
    private let model: PenStrokeModel
    private let onPoint: (CGPoint) -> Void

    init(model: PenStrokeModel, origin: CGPoint, onPoint: @escaping (CGPoint) -> Void) {
        self.model = model
        self.onPoint = onPoint
        super.init(frame: .zero)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { nil }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) { add(event) }
    override func mouseDragged(with event: NSEvent) { add(event) }

    private func add(_ event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        model.points.append(p)
        onPoint(p)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard model.points.count > 1 else { return }
        let path = NSBezierPath()
        path.move(to: model.points[0])
        // Midpoint smoothing.
        for i in 1..<model.points.count {
            let a = model.points[i - 1], b = model.points[i]
            path.curve(to: CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), controlPoint1: a, controlPoint2: a)
        }
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        NSColor.white.withAlphaComponent(0.35).setStroke()
        path.lineWidth = 12
        path.stroke()
        NSColor.systemRed.setStroke()
        path.lineWidth = 4
        path.stroke()
    }
}
