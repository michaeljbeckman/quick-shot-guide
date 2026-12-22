import AppKit
import QuickShotGuideKit

/// "Connect your agent once." Keeps the agent's skills folder in step with the guides switched on:
/// each becomes a skill folder, rewritten a moment after the guide changes and removed when it is
/// switched off or deleted. Only folders Quick Shot Guide made itself are ever changed.
@MainActor
final class AgentLink {
    private unowned let app: AppModel
    private var pending: Task<Void, Never>?
    private var busy = false
    private var again = false
    /// Last outcome, for Settings and tests.
    private(set) var lastOutcome: SkillSync.Outcome?
    private(set) var lastError: String?

    private var reviewTimer: Timer?
    private var activeObserver: NSObjectProtocol?

    init(app: AppModel) {
        self.app = app
        // An agent can leave a note at any time: look when Quick Shot Guide comes to the front, and every two minutes.
        activeObserver = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkReviews() }
        }
        reviewTimer = Timer.scheduledTimer(withTimeInterval: 120, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkReviews() }
        }
    }

    private func checkReviews() {
        guard !app.settings.agentGuideIDs.isEmpty, let folder else { return }
        readReviews(in: folder)
    }

    // MARK: Folder

    /// The chosen folder, resolved from its security-scoped bookmark, or nil.
    var folder: URL? {
        guard let data = app.settings.agentBookmark else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &stale) else { return nil }
        if stale, let fresh = try? url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil) {
            app.settings.agentBookmark = fresh
        }
        return url
    }

    /// Asks for the agent's skills folder. Returns false if the person cancels.
    @discardableResult
    func chooseFolder(message: String? = nil) -> Bool {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        panel.prompt = String(localized: "Use This Folder")
        panel.message = message ?? String(localized: "Choose your agent’s skills folder. Quick Shot Guide adds one folder for each guide you switch on, and only changes folders it made.")
        panel.directoryURL = Self.suggestedFolder
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url,
              let data = try? url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil) else { return false }
        app.settings.agentBookmark = data
        syncSoon()
        return true
    }

    /// Where Claude Code keeps personal skills. The sandbox can't see whether it exists; the panel falls back by itself.
    static var suggestedFolder: URL? {
        guard let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir else { return nil }
        return URL(fileURLWithPath: String(cString: dir), isDirectory: true).appending(path: ".claude/skills", directoryHint: .isDirectory)
    }

    /// Takes Quick Shot Guide's skills out of the folder and forgets it. The switches are remembered.
    func disconnect() async {
        pending?.cancel()
        if let folder { _ = await run([], in: folder) }
        app.settings.agentBookmark = nil
        lastOutcome = nil
    }

    // MARK: Guides

    func isShared(_ id: UUID) -> Bool { app.settings.agentAllGuides || app.settings.agentGuideIDs.contains(id.uuidString) }

    /// How many guides Claude can use now (the ones with steps).
    var usableCount: Int {
        let ids = app.settings.agentAllGuides ? app.library.guides.map(\.id) : app.settings.agentGuideIDs.compactMap(UUID.init)
        return app.library.guides.filter { ids.contains($0.id) && !$0.steps.isEmpty }.count
    }

    /// Use with Claude, one button: asks once for Claude's skills folder (already suggested), then shares every
    /// guide, and every guide made later. Returns false if the person cancels.
    @discardableResult
    func useAllWithClaude() -> Bool {
        app.settings.agentAllGuides = true
        if folder == nil && !chooseFolder(message: String(localized: "macOS asks you to confirm the folder your assistant reads. It’s already selected: click Use This Folder. Quick Shot Guide only changes what it adds there.")) { return false }
        app.settings.agentAllGuides = true
        syncSoon()
        return true
    }

    /// Stops sharing: takes Quick Shot Guide's skills out of the folder.
    func stopUsingWithClaude() async {
        app.settings.agentAllGuides = false
        app.settings.agentGuideIDs = []
        await disconnect()
    }

    /// Switches a guide on or off for the agent. The first time, asks for the folder. Returns the new state.
    @discardableResult
    func setShared(_ on: Bool, _ guide: Guide) -> Bool {
        if on {
            if folder == nil && !chooseFolder() { return false }
        }
        var ids = app.settings.agentGuideIDs.filter { $0 != guide.id.uuidString }
        if on { ids.append(guide.id.uuidString) }
        app.settings.agentGuideIDs = ids
        syncSoon()
        return on
    }

    /// Called after every change to a guide.
    func guideChanged(_ doc: GuideDocument) {
        guard isShared(doc.id), app.settings.agentBookmark != nil else { return }
        syncSoon(after: 2)
    }

    func guideRemoved(_ id: UUID) {
        guard isShared(id) else { return }
        app.settings.agentGuideIDs.removeAll { $0 == id.uuidString }
        syncSoon()
    }

    // MARK: Sync

    /// Syncs shortly, so a burst of edits writes once.
    func syncSoon(after seconds: Double = 0.3) {
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self else { return }
            await self.sync()
        }
    }

    /// Makes the folder match the guides switched on, now.
    @discardableResult
    func sync() async -> SkillSync.Outcome? {
        let shared = app.settings.agentAllGuides ? Self.sharedFolder : nil
        guard folder != nil || shared != nil else { lastError = nil; return nil }
        if busy { again = true; return nil }
        busy = true
        defer {
            busy = false
            if again { again = false; syncSoon() }
        }
        let store = app.library.store
        var items: [SkillSync.Item] = []
        var kept: [String] = []
        let keys = app.settings.agentAllGuides ? app.library.guides.map(\.id.uuidString) : app.settings.agentGuideIDs
        for key in keys {
            guard let id = UUID(uuidString: key), let guide = try? store.load(id) else { continue }
            kept.append(key)
            guard !guide.steps.isEmpty else { continue }
            items.append(SkillSync.Item(guide: guide, style: app.style(for: guide)))
        }
        if !app.settings.agentAllGuides, kept != app.settings.agentGuideIDs { app.settings.agentGuideIDs = kept }
        // The folder Quick Shot Guide shares with its own guide helper (which Claude, Cursor or VS Code start).
        var outcome: SkillSync.Outcome?
        if let shared {
            do { try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true) }
            catch { lastError = error.localizedDescription }
            outcome = await run(items, in: shared)
        }
        // Claude Code's skills folder, if the person chose it.
        if let folder {
            readReviews(in: folder)
            outcome = await run(items, in: folder)
        }
        return outcome
    }

    /// The app group folder the guide helper reads. No permission, no folder to pick.
    static var sharedFolder: URL? {
        guard let teamID else { return nil }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "\(teamID).com.lunarpebble.quickshotguide")?
            .appending(path: "Guides for assistants", directoryHint: .isDirectory)
    }

    /// The team this build was signed by, read from its own signature. Nil when it is signed to run locally.
    private static let teamID: String? = {
        var code: SecCode?, still: SecStaticCode?, info: CFDictionary?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, [], &still) == errSecSuccess, let still,
              SecCodeCopySigningInformation(still, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess else { return nil }
        return (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String
    }()

    /// The helper assistants start, inside this app.
    static var helperPath: String {
        Bundle.main.bundleURL.appending(path: "Contents/MacOS/quick-shot-guide-helper").path
    }

    /// Turns sharing with assistants on: every guide, kept current, in the shared folder. No dialog.
    func shareWithAssistants() {
        app.settings.agentAllGuides = true
        syncSoon()
    }

    /// Turns it off and empties the shared folder.
    func stopSharing() async {
        app.settings.agentAllGuides = false
        if let shared = Self.sharedFolder { _ = await run([], in: shared) }
    }

    /// Notes the agent left with the connector's report_stale: each marks its step "Needs review" and is then
    /// removed. Only notes for guides Quick Shot Guide put in the folder count (the folder's manifest says which).
    func readReviews(in folder: URL) {
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        let dir = folder.appending(path: AgentReview.folderName)
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: dir.path) else { return }
        let owned = SkillSync.manifest(in: folder).folders
        for name in names where name.hasSuffix(".json") {
            let url = dir.appending(path: name)
            defer { try? fm.removeItem(at: url) }
            guard let data = try? Data(contentsOf: url), data.count < 64_000, let review = AgentReview.parse(data),
                  let id = owned[review.guide], let doc = app.library.document(for: id),
                  doc.guide.steps.indices.contains(review.step - 1) else { continue }
            // 1.1 shows no "Needs review" labels; the note is read and put away.
            guard Features.checkGuide else { continue }
            doc.setReview(review.stepReview, for: doc.guide.steps[review.step - 1].id)
        }
    }

    private func run(_ items: [SkillSync.Item], in folder: URL) async -> SkillSync.Outcome? {
        let store = app.library.store
        let result = await Task.detached(priority: .utility) {
            Result { try SkillSync.sync(items, store: store, into: folder) }
        }.value
        switch result {
        case .success(let outcome):
            lastOutcome = outcome
            lastError = nil
            return outcome
        case .failure(let error):
            lastError = error.localizedDescription
            return nil
        }
    }
}
