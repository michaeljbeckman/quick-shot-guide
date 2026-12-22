import AppKit
import Carbon.HIToolbox

/// A global shortcut through Carbon's RegisterEventHotKey, which works in a sandboxed app without the
/// Accessibility permission. Each instance has its own id, so several can be registered at once.
final class HotKey {
    private var ref: EventHotKeyRef?
    private let action: () -> Void
    private let id: UInt32
    private static var all: [UInt32: HotKey] = [:]
    private static var handler: EventHandlerRef?

    init(id: UInt32 = 1, action: @escaping () -> Void) {
        self.id = id
        self.action = action
    }

    /// Registers the shortcut, replacing any earlier one for this id. Returns false if macOS refused it.
    @discardableResult
    func register(_ shortcut: Shortcut) -> Bool {
        unregister()
        HotKey.all[id] = self
        if HotKey.handler == nil {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), hotKeyHandler, 1, &spec, nil, &HotKey.handler)
        }
        let hotID = EventHotKeyID(signature: OSType(0x51534744), id: id) // "QSGD"
        let status = RegisterEventHotKey(shortcut.keyCode, shortcut.carbonModifiers, hotID, GetApplicationEventTarget(), 0, &ref)
        return status == noErr
    }

    func unregister() {
        if let ref { UnregisterEventHotKey(ref) }
        ref = nil
        if HotKey.all[id] === self { HotKey.all[id] = nil }
    }

    fileprivate static func fire(_ id: UInt32) {
        all[id]?.action()
    }
}

nonisolated private func hotKeyHandler(_ next: EventHandlerCallRef?, _ event: EventRef?, _ data: UnsafeMutableRawPointer?) -> OSStatus {
    var hotID = EventHotKeyID()
    let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                   MemoryLayout<EventHotKeyID>.size, nil, &hotID)
    let id = status == noErr ? hotID.id : 1
    MainActor.assumeIsolated { HotKey.fire(id) }
    return noErr
}

extension Shortcut {
    /// Converts AppKit modifier flags to Carbon's.
    init?(event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        var carbon: UInt32 = 0
        if flags.contains(.command) { carbon |= UInt32(cmdKey) }
        if flags.contains(.option) { carbon |= UInt32(optionKey) }
        if flags.contains(.shift) { carbon |= UInt32(shiftKey) }
        if flags.contains(.control) { carbon |= UInt32(controlKey) }
        // A global shortcut needs Command, Option or Control.
        guard carbon & UInt32(cmdKey | optionKey | controlKey) != 0 else { return nil }
        self.init(keyCode: UInt32(event.keyCode), carbonModifiers: carbon)
    }

    var menuModifiers: NSEvent.ModifierFlags {
        var f: NSEvent.ModifierFlags = []
        if carbonModifiers & UInt32(cmdKey) != 0 { f.insert(.command) }
        if carbonModifiers & UInt32(optionKey) != 0 { f.insert(.option) }
        if carbonModifiers & UInt32(shiftKey) != 0 { f.insert(.shift) }
        if carbonModifiers & UInt32(controlKey) != 0 { f.insert(.control) }
        return f
    }
}
