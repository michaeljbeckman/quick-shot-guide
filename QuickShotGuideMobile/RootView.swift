import SwiftUI
import PhotosUI
import UIKit
import QuickShotGuideKit

/// The whole app in one adaptive container. On iPad the guides stay in the sidebar next to the open guide;
/// on iPhone the same list is the root and a guide pushes on top of it.
struct RootView: View {
    @Environment(MobileLibrary.self) private var library
    @Environment(ScreenshotStack.self) private var stack
    @Environment(\.displayScale) private var displayScale
    @Environment(\.scenePhase) private var scenePhase
    @State private var selection: UUID?
    @State private var walking = false
    @State private var compactColumn: NavigationSplitViewColumn = .sidebar
    @State private var picks: [PhotosPickerItem] = []
    @State private var bringingIn = false

    var body: some View {
        NavigationSplitView(preferredCompactColumn: $compactColumn) {
            GuideList(selection: Binding(get: { selection }, set: { open($0) }),
                      picks: $picks, bringingIn: bringingIn,
                      dictate: { Task { await dictateStack() } },
                      drop: { shots in Task { await add(shots) } },
                      close: { open(nil) })
                .navigationSplitViewColumnWidth(min: 320, ideal: 360, max: 420)
        } detail: {
            NavigationStack {
                if let selection, library.guide(selection) != nil {
                    GuideDetail(guideID: selection, walking: $walking) { open(nil) }
                        .id(selection)
                } else {
                    ContentUnavailableView {
                        Label {
                            Text("No guide open")
                        } icon: {
                            AppMark().frame(width: 52, height: 52)
                        }
                    } description: {
                        Text("Start a stack, or pick a guide.")
                    }
                }
            }
        }
        .task {
            Demo.fillStack(stack)
            // Test switch: `-demo recording <path>` makes a guide from a screen recording file.
            if Demo.mode == "recording", let path = ProcessInfo.processInfo.arguments.last {
                let copy = URL.temporaryDirectory.appending(path: "demo-recording.mov")
                try? FileManager.default.removeItem(at: copy)
                try? FileManager.default.copyItem(at: URL(fileURLWithPath: path), to: copy)
                let made = await RecordingImport.make(from: copy, library: library, scale: displayScale)
                let g = made.guideID.flatMap { library.guide($0) }
                print("RECORDING steps=\(made.steps) words=\(made.heardWords) title=\(g?.title ?? "-") captions=\(g?.steps.map { $0.caption(.short) } ?? []) taps=\(g?.steps.map { s in s.marks.first(where: { $0.kind == .click }).map { String(format: "%.3f,%.3f", $0.start.x, $0.start.y) } ?? "none" } ?? [])")
                open(made.guideID)
            }
            // Test switch: `-demo inbox` files two screenshots the way the Action button does, one run at a time.
            if Demo.mode == "inbox" {
                for (i, color) in [UIColor.systemBlue, UIColor.systemOrange].enumerated() {
                    let png = UIGraphicsImageRenderer(size: CGSize(width: 440, height: 956)).pngData { ctx in
                        color.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 440, height: 956))
                        ("Screen \(i + 1)" as NSString).draw(at: CGPoint(x: 40, y: 120), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 44), .foregroundColor: UIColor.white])
                    }
                    _ = await ScreenshotInbox.add([png], library: library)
                }
                library.reload()
                print("INBOX guides=\(library.guides.count) steps=\(library.guides.first?.steps.count ?? 0) waiting=\(ScreenshotInbox.waitingCount(library: library))")
                open(library.guides.first?.id)
            }
            if let id = Demo.open(library) { open(id) }
            if Demo.film {
                // Every take starts the same: no guides yet.
                for g in library.guides { library.delete(g.id) }
                try? await Task.sleep(for: .seconds(2.4))
                await dictateStack()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            // Screenshots added from the Action button or Back Tap arrive while Quick Shot Guide is closed.
            if phase == .active { stack.refresh(); library.reload(); Task { await stack.askIfStartedOutside() } }
        }
        .onChange(of: picks) { _, items in
            guard !items.isEmpty else { return }
            Task { await bringIn(items) }
        }
    }

    private func add(_ shots: [Data]) async {
        if let id = await library.add(shots, to: nil, scale: displayScale) { open(id) }
    }

    /// Opens a guide: on the steps that still need words if there are any, otherwise on the finished page.
    private func open(_ id: UUID?) {
        selection = id
        walking = id.flatMap { library.guide($0)?.needsWords } ?? false
        compactColumn = id == nil ? .sidebar : .detail
    }

    private func bringIn(_ items: [PhotosPickerItem]) async {
        guard !bringingIn else { return }
        bringingIn = true
        var shots: [Data] = []
        for item in items {
            if let data = try? await item.loadTransferable(type: Data.self) { shots.append(data) }
        }
        picks = []
        if let id = await library.add(shots, to: nil, scale: displayScale) { open(id) }
        bringingIn = false
    }

    /// Turns the whole stack into a guide, in the order the screenshots were taken, and starts talking.
    private func dictateStack() async {
        guard !bringingIn else { return }
        bringingIn = true
        let items = stack.items
        let shots = await stack.data(for: items)
        if let id = await library.add(shots, to: nil, scale: displayScale) {
            stack.used(items)
            open(id)
        }
        bringingIn = false
    }
}
