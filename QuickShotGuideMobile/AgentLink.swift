import SwiftUI
import QuickShotGuideKit

/// "Connect your agent once" on iPhone and iPad: a folder picked in Files, kept in step with the guides
/// switched on. A folder in iCloud Drive shows up on a Mac by itself, so a desktop agent can read it
/// with no server in between. Only folders Quick Shot Guide made itself are ever changed.
@MainActor
@Observable
final class MobileAgentLink {
    private(set) var guideIDs: [String]
    private(set) var folderName: String?
    private(set) var lastError: String?
    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private var busy = false
    @ObservationIgnored private var again = false

    init() {
        guideIDs = UserDefaults.standard.stringArray(forKey: "agentGuideIDs") ?? []
        folderName = folder?.lastPathComponent
    }

    /// The chosen folder, resolved from its bookmark, or nil.
    var folder: URL? {
        guard let data = defaults.data(forKey: "agentBookmark") else { return nil }
        var stale = false
        return try? URL(resolvingBookmarkData: data, bookmarkDataIsStale: &stale)
    }

    var isConnected: Bool { folderName != nil }

    /// Remembers the folder the person picked in Files.
    func connect(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? url.bookmarkData() else {
            lastError = String(localized: "Quick Shot Guide couldn’t keep access to that folder. Try another.")
            return
        }
        defaults.set(data, forKey: "agentBookmark")
        folderName = url.lastPathComponent
        lastError = nil
    }

    func isShared(_ id: UUID) -> Bool { guideIDs.contains(id.uuidString) }

    func setShared(_ on: Bool, _ id: UUID) {
        var ids = guideIDs.filter { $0 != id.uuidString }
        if on { ids.append(id.uuidString) }
        guideIDs = ids
        defaults.set(ids, forKey: "agentGuideIDs")
    }

    /// Makes the folder match the guides switched on.
    func sync(_ library: MobileLibrary) async {
        guard let folder else { return }
        if busy { again = true; return }
        busy = true
        defer { busy = false }
        repeat {
            again = false
            let live = guideIDs.filter { key in UUID(uuidString: key).flatMap { library.guide($0) } != nil }
            if live != guideIDs {
                guideIDs = live
                defaults.set(live, forKey: "agentGuideIDs")
            }
            let items = live.compactMap { key -> SkillSync.Item? in
                guard let id = UUID(uuidString: key), let guide = library.guide(id),
                      !guide.steps.isEmpty else { return nil }
                return SkillSync.Item(guide: guide, style: Styles.resolved(for: guide))
            }
            let store = library.store
            let result = await Task.detached(priority: .utility) {
                Result { try SkillSync.sync(items, store: store, into: folder) }
            }.value
            switch result {
            case .success: lastError = nil
            case .failure(let error): lastError = error.localizedDescription
            }
        } while again
    }
}
