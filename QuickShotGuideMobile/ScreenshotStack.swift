import SwiftUI
import Photos
import AppIntents
import QuickShotGuideKit

/// The screenshot stack: every screenshot taken since the stack started (or in the last two hours, if none was
/// started) that hasn't gone into a guide yet. Opening Quick Shot Guide shows them stacked, ready to dictate through,
/// so a whole task can be captured in other apps without coming back between steps.
@Observable
final class ScreenshotStack {
    struct Item: Identifiable, Equatable {
        let id: String          // the photo's identifier, or a sample's name
        let taken: Date
    }

    enum Access: Equatable { case unknown, allowed, limited, denied }

    private(set) var items: [Item] = []
    private(set) var access: Access = .unknown
    /// When the person last tapped Start a Stack (or started one from Siri, Shortcuts or the Action Button).
    private(set) var startedAt: Date?

    /// How far back an unstarted stack looks.
    static let window: TimeInterval = 2 * 60 * 60

    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private var samples: [String: Data] = [:]

    init() {
        startedAt = defaults.object(forKey: Keys.started) as? Date
        access = Self.access(PHPhotoLibrary.authorizationStatus(for: .readWrite))
    }

    var isCollecting: Bool { startedAt != nil }

    /// Starts a new stack from now: earlier screenshots are left out.
    func start() {
        let now = Date.now
        startedAt = now
        defaults.set(now, forKey: Keys.started)
        defaults.set(now, forKey: Keys.cleared)
        items = []
    }

    /// Puts the stack away without making a guide: these screenshots won't be offered again.
    func clear() {
        startedAt = nil
        defaults.removeObject(forKey: Keys.started)
        defaults.set(Date.now, forKey: Keys.cleared)
        items = []
    }

    /// A stack started outside the app before Photos was ever asked: ask with Apple's own prompt, nothing of ours
    /// first (App Review 5.1.1(iv)). Called when the list appears and whenever Quick Shot Guide comes to the front.
    func askIfStartedOutside() async {
        if isCollecting, access == .unknown, samples.isEmpty { await requestAccess() }
    }

    func requestAccess() async {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        access = Self.access(status)
        refresh()
    }

    /// Looks for screenshots taken since the stack started, or since it was last cleared, at most two hours back.
    func refresh() {
        if !samples.isEmpty { return }
        // A stack started from Siri, Shortcuts or the Action Button while Quick Shot Guide was in the background.
        startedAt = defaults.object(forKey: Keys.started) as? Date
        access = Self.access(PHPhotoLibrary.authorizationStatus(for: .readWrite))
        guard access == .allowed || access == .limited else { items = []; return }
        let cleared = defaults.object(forKey: Keys.cleared) as? Date ?? .distantPast
        let since = max(startedAt ?? .distantPast, cleared, Date.now.addingTimeInterval(-Self.window))
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "mediaType == %d AND (mediaSubtypes & %d) != 0 AND creationDate > %@",
                                        PHAssetMediaType.image.rawValue, PHAssetMediaSubtype.photoScreenshot.rawValue, since as NSDate)
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        let result = PHAsset.fetchAssets(with: options)
        var found: [Item] = []
        result.enumerateObjects { asset, _, _ in
            found.append(Item(id: asset.localIdentifier, taken: asset.creationDate ?? .now))
        }
        items = found
    }

    /// The screenshots' pixels, in the order they were taken.
    func data(for items: [Item]) async -> [Data] {
        var out: [Data] = []
        for item in items {
            if let d = samples[item.id] { out.append(d); continue }
            guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [item.id], options: nil).firstObject else { continue }
            if let d = await Self.imageData(asset) { out.append(d) }
        }
        return out
    }

    /// A small copy of one screenshot for the stack on the home screen.
    func thumbnail(_ item: Item, size: CGSize) async -> UIImage? {
        if let d = samples[item.id] { return UIImage(data: d)?.preparingThumbnail(of: size) }
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [item.id], options: nil).firstObject else { return nil }
        return await withCheckedContinuation { done in
            let options = PHImageRequestOptions()
            options.deliveryMode = .highQualityFormat
            options.isNetworkAccessAllowed = true
            PHImageManager.default().requestImage(for: asset, targetSize: size, contentMode: .aspectFill, options: options) { image, _ in
                done.resume(returning: image)
            }
        }
    }

    /// The stack has gone into a guide: start afresh after the newest of them.
    func used(_ taken: [Item]) {
        if let newest = taken.map(\.taken).max() { defaults.set(newest, forKey: Keys.cleared) }
        startedAt = nil
        defaults.removeObject(forKey: Keys.started)
        items.removeAll { taken.contains($0) }
    }

    /// For drawing the app in the simulator: a stack made of sample screenshots.
    func useSamples(_ images: [(String, Data)]) {
        samples = Dictionary(uniqueKeysWithValues: images)
        access = .allowed
        items = images.enumerated().map { Item(id: $0.element.0, taken: Date.now.addingTimeInterval(Double($0.offset - images.count) * 40)) }
    }

    private static func imageData(_ asset: PHAsset) async -> Data? {
        await withCheckedContinuation { done in
            let options = PHImageRequestOptions()
            options.version = .current
            options.deliveryMode = .highQualityFormat
            options.isNetworkAccessAllowed = true
            PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { data, _, _, _ in
                done.resume(returning: data)
            }
        }
    }

    private static func access(_ status: PHAuthorizationStatus) -> Access {
        switch status {
        case .authorized: .allowed
        case .limited: .limited
        case .denied, .restricted: .denied
        default: .unknown
        }
    }

    private enum Keys {
        static let started = "stack.started"
        static let cleared = "stack.cleared"
    }
}

// MARK: Start a stack without opening the app (Siri, Shortcuts, the Action Button)

struct StartStackIntent: AppIntent {
    static let title: LocalizedStringResource = "Start a Screenshot Stack"
    static let description = IntentDescription("Collects every screenshot you take from now on, ready to dictate through in Quick Shot Guide.")
    static let openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        UserDefaults.standard.set(Date.now, forKey: "stack.started")
        UserDefaults.standard.set(Date.now, forKey: "stack.cleared")
        return .result(dialog: "Stack started. Take your screenshots, then open Quick Shot Guide.")
    }
}

struct QuickShotGuideShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: StartStackIntent(),
                    phrases: ["Start a stack in \(.applicationName)", "Start a \(.applicationName) stack"],
                    shortTitle: "Start a Stack", systemImageName: "square.stack.3d.up")
        AppShortcut(intent: AddScreenshotIntent(),
                    phrases: ["Add screenshot to \(.applicationName)", "Send screenshot to \(.applicationName)"],
                    shortTitle: "Add Screenshot", systemImageName: "camera.viewfinder")
    }
}

// MARK: The stack on the home screen

/// The waiting screenshots, fanned like a deck, with the one button that matters.
struct StackCard: View {
    @Environment(ScreenshotStack.self) private var stack
    let dictate: () -> Void

    var body: some View {
        VStack(spacing: 18) {
            Fan(items: Array(stack.items.suffix(4)))
                .frame(height: 230)
            VStack(spacing: 4) {
                Text(stack.items.count == 1 ? String(localized: "1 screenshot ready")
                                            : String(localized: "\(stack.items.count) screenshots ready"))
                    .font(.title2.weight(.bold))
                Text("Say what to do on each one.").foregroundStyle(.secondary)
            }
            Button(action: dictate) { PrimaryLabel(title: "Dictate Through Them") }
                .buttonStyle(.plain)
            Button { stack.clear() } label: {
                Text("Not Now").font(.body.weight(.medium)).foregroundStyle(.white.opacity(0.8))
                    .padding(.horizontal, 20).padding(.vertical, 8).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(22)
        .frame(maxWidth: 520)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .padding(.horizontal, 16)
    }
}

/// Up to four screenshots fanned out, the newest on top.
struct Fan: View {
    let items: [ScreenshotStack.Item]

    var body: some View {
        ZStack {
            ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                let fromTop = items.count - 1 - i
                StackThumb(item: item)
                    .rotationEffect(.degrees(Double(fromTop) * -7 + (fromTop == 0 ? 0 : 2)))
                    .offset(x: CGFloat(fromTop) * -16, y: CGFloat(fromTop) * 6)
                    .shadow(color: .black.opacity(0.5), radius: 10, y: 4)
            }
        }
        .animation(.spring(duration: 0.4), value: items)
    }
}

struct StackThumb: View {
    @Environment(ScreenshotStack.self) private var stack
    let item: ScreenshotStack.Item
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(white: 0.2))
            if let image { Image(uiImage: image).resizable().scaledToFill() }
        }
        .frame(width: 112, height: 220)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(.white.opacity(0.25), lineWidth: 1))
        .task(id: item.id) { image = await stack.thumbnail(item, size: CGSize(width: 420, height: 630)) }
    }
}

/// Before Quick Shot Guide can see the screenshots, or while a stack is collecting.
struct StackPrompt: View {
    @Environment(ScreenshotStack.self) private var stack

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch stack.access {
            case .allowed, .limited:
                Label("Stack started", systemImage: "square.stack.3d.up.fill").font(.headline)
                Text("Leave Quick Shot Guide and do the task. Take a screenshot at each step (side button and volume up). They’ll be stacked here when you come back.")
                    .foregroundStyle(.secondary)
                if stack.access == .limited {
                    Text("Photos access is limited, so only screenshots you’ve shared with Quick Shot Guide will show up.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            case .denied:
                Label("Quick Shot Guide can’t see your screenshots", systemImage: "photo.badge.exclamationmark").font(.headline)
                Text("Turn on Photos for Quick Shot Guide in Settings to stack screenshots automatically. Choosing them by hand still works.")
                    .foregroundStyle(.secondary)
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
                .buttonStyle(.glass)
            case .unknown:
                // No button here (App Review 5.1.1(iv)): nothing of ours may stand before Apple's Photos prompt.
                // A stack started from Siri, Shortcuts or the Action Button before Photos was ever asked gets
                // Apple's own prompt straight away (GuideList's .onAppear); this text only shows behind it.
                Label("Stack screenshots as you go", systemImage: "square.stack.3d.up").font(.headline)
                Text("Take screenshots in any app. When you open Quick Shot Guide they’re already in order, ready to talk through. Quick Shot Guide only reads screenshots, and nothing leaves this device.")
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(22)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .frame(maxWidth: 520)
        .padding(.horizontal, 16)
    }
}

/// The one white button on a dark card: black words on solid white, so it reads the same on glass, in a list
/// row and under any tint.
struct PrimaryLabel: View {
    let title: LocalizedStringKey

    var body: some View {
        Text(title)
            .font(.headline)
            .foregroundStyle(.black)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 15)
            .background(.white, in: Capsule())
            .contentShape(Capsule())
    }
}
