import SwiftUI
import Combine
import AVFoundation

/// The last page of the welcome tour: what the two permissions are for. App Review 5.1.1: nothing here asks for a
/// permission. macOS shows its own request the first time Record (or a drag) needs it; this page has no button
/// before that request. Only once macOS has asked and the answer was no is there a way to System Settings.
struct WelcomePermissionsPage: View {
    let app: AppModel
    @State private var screen = Permissions.screenRecording
    @State private var mic = Permissions.microphone
    @State private var askedScreen = Permissions.askedScreenRecording
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            GroupBox {
                VStack(alignment: .leading, spacing: 12) {
                LabeledContent {
                    if screen == .allowed {
                        Label(String(localized: "On"), systemImage: "checkmark").foregroundStyle(.secondary)
                    } else if askedScreen {
                        HStack {
                            Button(String(localized: "Quit and Reopen")) { Permissions.relaunch() }
                            Button(String(localized: "Open Settings…")) { Permissions.openScreenRecordingSettings() }
                        }
                    } else {
                        Text("Asked when you first record").font(.callout).foregroundStyle(.secondary)
                    }
                } label: {
                    Text("Screen Recording")
                    Text("Lets Quick Shot Guide take a picture of the window you click. It stays on this Mac.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Divider()
                LabeledContent {
                    switch mic {
                    case .allowed:
                        Label(String(localized: "On"), systemImage: "checkmark").foregroundStyle(.secondary)
                    case .notAsked:
                        Text("Asked when you first record").font(.callout).foregroundStyle(.secondary)
                    case .denied:
                        Button(String(localized: "Open Settings…")) { Permissions.openMicrophoneSettings() }
                    }
                } label: {
                    Text("Microphone")
                    Text("Optional. Lets you talk instead of typing. Speech becomes text on this Mac.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                }
                .labeledContentStyle(PermissionRowStyle())
                .padding(8)
            }
            Text("Nothing you capture or say leaves this Mac. Quick Shot Guide has no account and no server.")
                .font(.callout)
                .foregroundStyle(.secondary)
            Text("Press Record and just work. Every click becomes a step.")
                .font(.callout.weight(.medium))
            HStack {
                Text("Record with \(Shortcut.record.displayString), or drag over one part of the screen with \(app.settings.shortcut.displayString).")
                    .foregroundStyle(.secondary)
                Spacer()
                Button(String(localized: "Record")) {
                    app.settings.hasSeenWelcome = true
                    app.windows.closeWelcome()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { app.capture.toggleRecord() }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .onReceive(timer) { _ in
            screen = Permissions.screenRecording
            mic = Permissions.microphone
            askedScreen = Permissions.askedScreenRecording
        }
        .onDisappear { app.settings.hasSeenWelcome = true }
    }
}

/// Label on the left, control on the right, across the full width.
struct PermissionRowStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) { configuration.label }
            Spacer(minLength: 12)
            configuration.content
        }
    }
}
