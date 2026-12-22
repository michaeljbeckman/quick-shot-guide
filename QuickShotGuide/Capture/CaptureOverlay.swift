import AppKit

/// A borderless panel that takes mouse and keyboard input without activating Quick Shot Guide,
/// so the app being documented stays frontmost.
final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// The selection overlay: one panel per display, crosshair, dimmed outside the selection,
/// and a size readout, like the system screenshot tool.
final class CaptureOverlay {
    static let minimumSize: CGFloat = 16

    private var panels: [OverlayPanel] = []
    private var onSelect: ((CGRect, NSScreen) -> Void)?
    private var onCancel: (() -> Void)?
    private var onDone: (() -> Void)?

    var isShowing: Bool { !panels.isEmpty }

    func show(onSelect: @escaping (CGRect, NSScreen) -> Void, onCancel: @escaping () -> Void, onDone: (() -> Void)? = nil) {
        hide()
        self.onSelect = onSelect
        self.onCancel = onCancel
        self.onDone = onDone
        for screen in NSScreen.screens {
            let panel = OverlayPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                                     backing: .buffered, defer: false)
            panel.level = .screenSaver
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.ignoresMouseEvents = false
            panel.acceptsMouseMovedEvents = true
            panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false
            panel.setAccessibilityLabel(String(localized: "Drag over the part of the screen to capture. Press Escape to cancel."))
            let view = SelectionView(frame: CGRect(origin: .zero, size: screen.frame.size))
            view.screen = screen
            view.onFinish = { [weak self] rect in self?.finish(rect, screen: screen) }
            view.onCancel = { [weak self] in self?.cancel() }
            view.onDone = { [weak self] in self?.done() }
            panel.contentView = view
            panel.setFrame(screen.frame, display: true)
            panel.orderFrontRegardless()
            panels.append(panel)
        }
        // Key on the display under the pointer so Esc works at once.
        let mouse = NSEvent.mouseLocation
        let key = panels.first { $0.frame.contains(mouse) } ?? panels.first
        key?.makeKey()
        key?.makeFirstResponder(key?.contentView)
        NSCursor.crosshair.push()
    }

    func hide() {
        if !panels.isEmpty { NSCursor.pop() }
        for p in panels { p.orderOut(nil) }
        panels.removeAll()
    }

    private func finish(_ rect: CGRect?, screen: NSScreen) {
        let select = onSelect, cancel = onCancel
        hide()
        if let rect, rect.width >= Self.minimumSize, rect.height >= Self.minimumSize {
            select?(rect, screen)
        } else {
            cancel?()
        }
    }

    private func cancel() {
        let cancel = onCancel
        hide()
        cancel?()
    }

    /// ⌘Return with the crosshair up: the guide is finished. Without a guide it is the same as Esc.
    private func done() {
        guard let done = onDone else { cancel(); return }
        hide()
        done()
    }
}

/// The selection being dragged. Drawn with plain layers the graphics card moves about, rather than by
/// repainting the whole screen for every movement of the mouse: on a Retina display that repaint is
/// millions of pixels each time, and the drag drags.
final class SelectionView: NSView {
    weak var screen: NSScreen?
    var onFinish: ((CGRect?) -> Void)?
    var onCancel: (() -> Void)?
    var onDone: (() -> Void)?
    private var start: NSPoint?
    private var current: NSPoint?
    /// The dim, as four bands round the selection (one band, the whole view, before a drag starts).
    private let bands = (0..<4).map { _ in CALayer() }
    private let edge = CALayer()
    private let readoutBack = CALayer()
    private let readout = CATextLayer()
    static let dim: CGFloat = 0.18
    private static let readoutFont = NSFont.monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        guard let layer else { return }
        for band in bands {
            band.backgroundColor = NSColor.black.withAlphaComponent(Self.dim).cgColor
            layer.addSublayer(band)
        }
        edge.borderColor = NSColor.white.withAlphaComponent(0.9).cgColor
        edge.borderWidth = 1
        edge.isHidden = true
        layer.addSublayer(edge)
        readoutBack.backgroundColor = NSColor.black.withAlphaComponent(0.72).cgColor
        readoutBack.cornerRadius = 4
        readoutBack.isHidden = true
        layer.addSublayer(readoutBack)
        readout.font = Self.readoutFont
        readout.fontSize = Self.readoutFont.pointSize
        readout.foregroundColor = NSColor.white.cgColor
        readout.alignmentMode = .center
        readoutBack.addSublayer(readout)
        update()
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var isFlipped: Bool { false }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        readout.contentsScale = window?.backingScaleFactor ?? 2
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }

    /// Selection in view coordinates.
    var selection: CGRect? {
        guard let start, let current else { return nil }
        return CGRect(x: min(start.x, current.x), y: min(start.y, current.y),
                      width: abs(start.x - current.x), height: abs(start.y - current.y))
    }

    /// The four dim bands round a selection: under it, over it, and to each side.
    static func bandFrames(around sel: CGRect, in bounds: CGRect) -> [CGRect] {
        [CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: max(0, sel.minY - bounds.minY)),
         CGRect(x: bounds.minX, y: sel.maxY, width: bounds.width, height: max(0, bounds.maxY - sel.maxY)),
         CGRect(x: bounds.minX, y: sel.minY, width: max(0, sel.minX - bounds.minX), height: sel.height),
         CGRect(x: sel.maxX, y: sel.minY, width: max(0, bounds.maxX - sel.maxX), height: sel.height)]
    }

    /// Moves the layers to match the selection. Nothing is repainted.
    private func update() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard let sel = selection, sel.width > 0, sel.height > 0 else {
            bands[0].frame = bounds
            for band in bands.dropFirst() { band.frame = .zero }
            edge.isHidden = true
            readoutBack.isHidden = true
            return
        }
        for (band, frame) in zip(bands, Self.bandFrames(around: sel, in: bounds)) { band.frame = frame }
        edge.frame = sel
        edge.isHidden = false
        let text = "\(Int(sel.width)) × \(Int(sel.height))"
        let size = (text as NSString).size(withAttributes: [.font: Self.readoutFont])
        let pad: CGFloat = 4
        let boxSize = CGSize(width: ceil(size.width) + pad * 2 + 2, height: ceil(size.height) + pad)
        var origin = CGPoint(x: (current?.x ?? sel.maxX) + 12, y: (current?.y ?? sel.minY) - boxSize.height - 12)
        origin.x = max(4, min(origin.x, bounds.maxX - boxSize.width - 4))
        origin.y = max(4, min(origin.y, bounds.maxY - boxSize.height - 4))
        readoutBack.frame = CGRect(origin: CGPoint(x: origin.x.rounded(), y: origin.y.rounded()), size: boxSize)
        readout.string = text
        readout.frame = CGRect(x: 0, y: (boxSize.height - ceil(size.height)) / 2 - 1, width: boxSize.width, height: ceil(size.height) + 2)
        readoutBack.isHidden = false
    }

    override func layout() {
        super.layout()
        update()
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeKey()
        start = convert(event.locationInWindow, from: nil)
        current = start
        update()
    }

    override func mouseDragged(with event: NSEvent) {
        var p = convert(event.locationInWindow, from: nil)
        // The selection stays on the display where the drag started.
        p.x = min(max(p.x, 0), bounds.maxX)
        p.y = min(max(p.y, 0), bounds.maxY)
        current = p
        NSCursor.crosshair.set()
        update()
    }

    override func mouseUp(with event: NSEvent) {
        guard let sel = selection, let window else { onFinish?(nil); return }
        // View → screen (AppKit global) coordinates.
        let global = window.convertToScreen(convert(sel, to: nil))
        onFinish?(global)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            onCancel?()
        } else if event.keyCode == 36, event.modifierFlags.contains(.command) {
            onDone?()
        } else {
            super.keyDown(with: event)
        }
    }

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }
}
