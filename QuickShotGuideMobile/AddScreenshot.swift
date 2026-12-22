import AppIntents
import SwiftUI
import UIKit
import QuickShotGuideKit

/// "Add Screenshot to Quick Shot Guide": an action for Shortcuts, the Action button and Back Tap. Paired with Shortcuts'
/// own "Take Screenshot" it captures whatever is on screen and files it here without opening Quick Shot Guide: into
/// today's inbox guide (a guide of screenshots waiting to be talked through), with secrets blurred and the
/// screen's words read on the device. Nothing leaves the device.
struct AddScreenshotIntent: AppIntent {
    static let title: LocalizedStringResource = "Add Screenshot to Quick Shot Guide"
    static let description = IntentDescription("Files a screenshot in Quick Shot Guide, ready to talk through. Pair it with Take Screenshot on the Action button or Back Tap.")
    static let openAppWhenRun = false

    @Parameter(title: "Screenshot", supportedContentTypes: [.image])
    var screenshot: IntentFile

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let library = MobileLibrary()
        let count = await ScreenshotInbox.add([screenshot.data], library: library)
        guard count > 0 else { return .result(dialog: "That wasn’t an image Quick Shot Guide could read.") }
        let waiting = ScreenshotInbox.waitingCount(library: library)
        return .result(dialog: waiting == 1 ? "Added to Quick Shot Guide." : "Added to Quick Shot Guide. \(waiting) screenshots are waiting to be talked through.")
    }
}

/// Today's inbox: one guide that collects the day's screenshots until they are talked through.
@MainActor
enum ScreenshotInbox {
    static let key = "inboxGuideID"
    static let dayKey = "inboxGuideDay"

    /// Adds screenshots to today's inbox guide (a new one each day, or when the last was talked through).
    /// Returns how many were added.
    static func add(_ shots: [Data], library: MobileLibrary) async -> Int {
        let today = Calendar.current.startOfDay(for: .now).timeIntervalSince1970
        let defaults = UserDefaults.standard
        var inbox = defaults.string(forKey: key).flatMap(UUID.init(uuidString:))
        if defaults.double(forKey: dayKey) != today { inbox = nil }
        if let id = inbox, library.guide(id)?.needsWords != true { inbox = nil }
        let before = inbox.flatMap { library.guide($0)?.steps.count } ?? 0
        guard let id = await library.add(shots, to: inbox, scale: 3) else { return 0 }
        defaults.set(id.uuidString, forKey: key)
        defaults.set(today, forKey: dayKey)
        return (library.guide(id)?.steps.count ?? 0) - before
    }

    /// Screenshots in today's inbox still waiting for words.
    static func waitingCount(library: MobileLibrary) -> Int {
        guard let id = UserDefaults.standard.string(forKey: key).flatMap(UUID.init(uuidString:)), let g = library.guide(id) else { return 0 }
        return g.steps.filter { $0.caption(g.captionMode).isEmpty }.count
    }
}

/// How to put "Add Screenshot to Quick Shot Guide" on the Action button or Back Tap: three lines and a button.
struct CaptureSetupView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 22) {
                Text("Capture from anywhere")
                    .font(.title2.weight(.semibold))
                Text("One press takes a screenshot and files it in Quick Shot Guide, ready to talk through later.")
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 16) {
                    SetupLine(n: 1, text: "In Shortcuts, make a shortcut: **Take Screenshot**, then **Add Screenshot to Quick Shot Guide**.")
                    SetupLine(n: 2, text: "iPhone with an Action button: Settings › Action Button › Shortcut, and choose it.")
                    SetupLine(n: 3, text: "Any iPhone: Settings › Accessibility › Touch › Back Tap › Double Tap, and choose it.")
                    SetupLine(n: 4, text: "Control Center: touch and hold, Add a Control, **Shortcuts**, and choose it.")
                    SetupLine(n: 5, text: "From Photos or any app: Share › **Add Screenshot to Quick Shot Guide** (turn on Show in Share Sheet in the shortcut's details).")
                }
                Button {
                    if let url = URL(string: "shortcuts://create-shortcut") { openURL(url) }
                } label: {
                    Label("Open Shortcuts", systemImage: "square.2.layers.3d")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.large)
                Text("Screenshots stay on this iPhone. Private details are blurred as they arrive.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(24)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}

private struct SetupLine: View {
    let n: Int
    let text: LocalizedStringKey
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(n)")
                .font(.callout.weight(.semibold))
                .frame(width: 26, height: 26)
                .background(Circle().fill(.quaternary))
            Text(text)
        }
    }
}
