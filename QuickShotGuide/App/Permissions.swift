import AppKit
import AVFoundation
import CoreGraphics
import ScreenCaptureKit

/// Screen Recording and Microphone. Quick Shot Guide asks at the moment it needs each one,
/// and the Welcome window shows both.
enum Permissions {
    enum State { case allowed, notAsked, denied }

    static var screenRecording: State {
        CGPreflightScreenCaptureAccess() ? .allowed : .notAsked
    }

    static var microphone: State {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: .allowed
        case .notDetermined: .notAsked
        default: .denied
        }
    }

    static var hasMicrophone: Bool {
        AVCaptureDevice.default(for: .audio) != nil
    }

    /// Whether macOS's own Screen Recording request has been shown (CGPreflight can't tell "not asked" from "no").
    static var askedScreenRecording: Bool {
        get { UserDefaults.standard.bool(forKey: "askedScreenRecording") }
        set { UserDefaults.standard.set(newValue, forKey: "askedScreenRecording") }
    }

    /// App Review 5.1.1: the first thing anyone sees about Screen Recording is macOS's own request, shown the first
    /// time a feature needs it. Only after that does Quick Shot Guide show its own note (with a way to System Settings).
    /// Returns true when capture can go ahead now.
    static func screenRecordingForFirstUse() -> Bool {
        if CGPreflightScreenCaptureAccess() { return true }
        if !askedScreenRecording {
            requestScreenRecording()
            return false
        }
        alertScreenRecordingMissing()
        return false
    }

    /// Shows macOS's own Screen Recording request (once); afterwards the user grants it in System Settings.
    @discardableResult
    static func requestScreenRecording() -> Bool {
        askedScreenRecording = true
        let granted = CGRequestScreenCaptureAccess()
        if !granted {
            // On macOS 27 the request alone doesn't list the app in System Settings;
            // asking ScreenCaptureKit for content does.
            Task { _ = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) }
        }
        return granted
    }

    static func requestMicrophone() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .audio)
    }

    static func openScreenRecordingSettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
    }

    static func openMicrophoneSettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")
    }

    private static func open(_ string: String) {
        if let url = URL(string: string) { NSWorkspace.shared.open(url) }
    }

    /// The standard alert when Screen Recording is missing at the moment of capture.
    static func alertScreenRecordingMissing() {
        let alert = NSAlert()
        alert.messageText = String(localized: "Quick Shot Guide needs Screen Recording")
        alert.informativeText = String(localized: "Allow Quick Shot Guide in System Settings > Privacy & Security > Screen & System Audio Recording. macOS may ask you to quit and reopen Quick Shot Guide afterwards.")
        alert.addButton(withTitle: String(localized: "Open System Settings"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        NSApp.activate()
        if alert.runModal() == .alertFirstButtonReturn {
            requestScreenRecording()
            openScreenRecordingSettings()
        }
    }

    static func alertMicrophoneDenied() {
        let alert = NSAlert()
        alert.messageText = String(localized: "Microphone is off for Quick Shot Guide")
        alert.informativeText = String(localized: "You can type captions instead, or allow the microphone in System Settings.")
        alert.addButton(withTitle: String(localized: "Open System Settings"))
        alert.addButton(withTitle: String(localized: "Type Instead"))
        NSApp.activate()
        if alert.runModal() == .alertFirstButtonReturn { openMicrophoneSettings() }
    }

    /// Quits and opens Quick Shot Guide again (macOS applies a new Screen Recording grant on relaunch).
    static func relaunch() {
        let url = Bundle.main.bundleURL
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: url, configuration: config) { _, _ in
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }
}
