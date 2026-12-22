import AppKit
import QuickShotGuideKit

/// Keeps a PDF of every guide in a folder the person picked once, and beside it a Markdown file per guide
/// (with its screenshots, blurs burned in) so the folder opens as an Obsidian vault. A guide's PDF is written a moment
/// after it changes (so a burst of edits writes once), named after the guide, and renamed when the
/// title changes. Only files Quick Shot Guide wrote itself are ever replaced.
@MainActor
final class AutoSaver {
    private unowned let app: AppModel
    private var pending: [UUID: Task<Void, Never>] = [:]
    /// The file each guide was last saved as, by guide ID (relative to the folder).
    private var files: [String: String] {
        get { app.settings.defaults.dictionary(forKey: "autoSaveFiles") as? [String: String] ?? [:] }
        set { app.settings.defaults.set(newValue, forKey: "autoSaveFiles") }
    }
    /// Last outcome, for Settings and tests.
    private(set) var lastSaved: URL?
    private(set) var lastError: String?

    init(app: AppModel) { self.app = app }

    // MARK: Folder

    /// Self-tests only: a folder to use instead of the chosen one (inside the app's container).
    var testFolder: URL?

    /// The chosen folder, resolved from its security-scoped bookmark, or nil.
    var folder: URL? {
        if let testFolder { return testFolder }
        guard let data = app.settings.autoSaveBookmark else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &stale) else { return nil }
        if stale, let fresh = try? url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil) {
            app.settings.autoSaveBookmark = fresh
        }
        return url
    }

    /// Asks for a folder. Returns false if the person cancels.
    @discardableResult
    func chooseFolder() -> Bool {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = String(localized: "Use This Folder")
        panel.message = String(localized: "Choose where Quick Shot Guide keeps your finished guides as PDFs. A folder called Quick Shot Guide in Documents works well.")
        panel.directoryURL = Self.userDocuments
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url,
              let data = try? url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil) else { return false }
        app.settings.autoSaveBookmark = data
        files = [:]
        return true
    }

    /// The person's real Documents folder (the sandbox's own home is the app container).
    static var userDocuments: URL? {
        guard let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir else { return nil }
        return URL(fileURLWithPath: String(cString: dir), isDirectory: true).appending(path: "Documents", directoryHint: .isDirectory)
    }

    // MARK: Saving

    /// Called after every change to a guide. Writes its PDF shortly afterwards, but not in the middle
    /// of a walk: drawing every page is work, and the crosshair and the step card come first. The PDF
    /// is written when the guide is finished, or a moment after any later edit.
    func guideChanged(_ doc: GuideDocument) {
        guard app.settings.autoSave, !doc.guide.steps.isEmpty, !doc.isDeleted else { return }
        pending[doc.id]?.cancel()
        pending[doc.id] = Task { [weak self, weak doc] in
            try? await Task.sleep(for: .seconds(1.5))
            while !Task.isCancelled, let self, let doc, self.app.capture.guideID == doc.id {
                try? await Task.sleep(for: .seconds(0.5))
            }
            guard !Task.isCancelled, let self, let doc, !doc.isDeleted else { return }
            self.pending[doc.id] = nil
            await self.save(doc)
        }
    }

    /// Everything one save needs, gathered on the main thread.
    private struct Job: Sendable {
        let folder: URL
        let input: ExportInput
        let paper: PaperSize
        let key: String
        let name: String
        let old: String?
        /// The Markdown vault: the guide's .md and its images, beside the PDF, so the folder opens in Obsidian.
        let vaultName: String
        let vaultOld: String?
        let related: [String]
    }

    /// The .md each guide was last written as (its base name, without ".md"), by guide ID.
    private var vaultFiles: [String: String] {
        get { app.settings.defaults.dictionary(forKey: "autoSaveVaultFiles") as? [String: String] ?? [:] }
        set { app.settings.defaults.set(newValue, forKey: "autoSaveVaultFiles") }
    }

    private func prepare(_ doc: GuideDocument) -> Job? {
        guard let folder else { lastError = String(localized: "Choose a folder for PDFs in Settings."); return nil }
        let ok = folder.startAccessingSecurityScopedResource()
        defer { if ok { folder.stopAccessingSecurityScopedResource() } }
        let key = doc.id.uuidString
        // Names held by guides that were deleted since are free again.
        let live = Set(app.library.guides.map(\.id.uuidString))
        let map = files.filter { $0.key == key || live.contains($0.key) }
        let name = Self.fileName(for: doc.guide, in: folder, ownedBy: key, map: map)
        let all = app.library.guides.map { $0.id == doc.id ? doc.guide : $0 }
        let ids = Knowledge.links(of: doc.guide, in: all) + Knowledge.backlinks(to: doc.id, in: all)
        var related: [String] = []
        for id in ids { if let g = all.first(where: { $0.id == id }), !related.contains(g.displayTitle) { related.append(g.displayTitle) } }
        let vault = vaultFiles
        // Two guides with one title get different file names; the guide that has a name keeps it.
        var vaultName = MarkdownVault.fileName(for: doc.guide.displayTitle)
        // Only guides that still exist: a deleted guide's old name is free again (build 43 stress test found a
        // renamed guide written as "Title (315C)" because a deleted guide once had that title).
        let others = Set(vault.filter { $0.key != key && live.contains($0.key) }.values)
        if others.contains(vaultName) { vaultName += " (\(key.prefix(4)))" }
        return Job(folder: folder, input: app.exportInput(for: doc), paper: app.settings.paperSize, key: key, name: name, old: map[key],
                   vaultName: vaultName, vaultOld: vault[key], related: related)
    }

    /// Draws the PDF and writes it. Safe on any thread.
    nonisolated private static func write(_ job: Job) -> Result<URL, Error> {
        let ok = job.folder.startAccessingSecurityScopedResource()
        defer { if ok { job.folder.stopAccessingSecurityScopedResource() } }
        do {
            let data = try PDFExporter.data(job.input, paper: job.paper)
            let url = job.folder.appending(path: job.name)
            try data.write(to: url, options: .atomic)
            // Renamed guide: remove the PDF Quick Shot Guide wrote under the old name.
            if let old = job.old, old != job.name {
                let oldURL = job.folder.appending(path: old)
                if FileManager.default.fileExists(atPath: oldURL.path) { try? FileManager.default.removeItem(at: oldURL) }
            }
            // The Markdown vault. Images are the drawn ones, blurs burned in; never the original screenshots.
            // Steps may have been deleted since: Quick Shot Guide's own step images go first (nothing else in the folder).
            Self.removeStepImages(in: job.folder.appending(path: "\(job.vaultName) images"))
            for file in MarkdownVault.files(job.input, related: job.related, name: job.vaultName) {
                let fileURL = job.folder.appending(path: file.path)
                try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try file.data.write(to: fileURL, options: .atomic)
            }
            if let old = job.vaultOld, old != job.vaultName {
                let oldMD = job.folder.appending(path: "\(old).md")
                if FileManager.default.fileExists(atPath: oldMD.path) { try? FileManager.default.removeItem(at: oldMD) }
                Self.removeStepImages(in: job.folder.appending(path: "\(old) images"))
            }
            return .success(url)
        } catch {
            return .failure(error)
        }
    }

    /// Removes the step-NN.png files Quick Shot Guide wrote in a vault images folder, and the folder if that leaves it empty.
    /// Anything else in it is the person's and stays.
    nonisolated private static func removeStepImages(in dir: URL) {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: dir.path) else { return }
        for n in names where n.range(of: #"^step-\d{2,3}\.png$"#, options: .regularExpression) != nil {
            try? fm.removeItem(at: dir.appending(path: n))
        }
        if (try? fm.contentsOfDirectory(atPath: dir.path))?.isEmpty == true { try? fm.removeItem(at: dir) }
    }

    private func finish(_ job: Job, _ result: Result<URL, Error>) -> URL? {
        switch result {
        case .success(let url):
            var map = files
            map[job.key] = job.name
            files = map
            var vault = vaultFiles
            vault[job.key] = job.vaultName
            vaultFiles = vault
            lastSaved = url
            lastError = nil
            return url
        case .failure(let error):
            lastError = error.localizedDescription
            return nil
        }
    }

    /// Writes the guide's PDF now, without holding the app up.
    @discardableResult
    func save(_ doc: GuideDocument) async -> URL? {
        guard let job = prepare(doc) else { return nil }
        let result = await Task.detached(priority: .userInitiated) { Self.write(job) }.value
        return finish(job, result)
    }

    /// The same, finished before it returns.
    @discardableResult
    func saveNow(_ doc: GuideDocument) -> URL? {
        guard let job = prepare(doc) else { return nil }
        return finish(job, Self.write(job))
    }

    /// A copy of a saved PDF in the app's own temporary folder, for Share and Copy.
    func temporaryCopy(of url: URL) -> URL? {
        guard let folder else { return nil }
        let ok = folder.startAccessingSecurityScopedResource()
        defer { if ok { folder.stopAccessingSecurityScopedResource() } }
        let dir = FileManager.default.temporaryDirectory.appending(path: "Share-\(UUID().uuidString)")
        let copy = dir.appending(path: url.lastPathComponent)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: url, to: copy)
            return copy
        } catch {
            return nil
        }
    }

    /// The PDF last saved for a guide, if it's still there.
    func savedFile(for doc: GuideDocument) -> URL? {
        guard let folder, let name = files[doc.id.uuidString] else { return nil }
        let url = folder.appending(path: name)
        let ok = folder.startAccessingSecurityScopedResource()
        defer { if ok { folder.stopAccessingSecurityScopedResource() } }
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// "Title.pdf", made safe for a file name; "Title 2.pdf" and so on if another guide already uses it.
    static func fileName(for guide: Guide, in folder: URL, ownedBy key: String, map: [String: String]) -> String {
        let base = Self.safeName(guide.displayTitle)
        let others = Set(map.filter { $0.key != key }.values)
        var name = base + ".pdf"
        var n = 2
        while others.contains(name) || (map[key] != name && FileManager.default.fileExists(atPath: folder.appending(path: name).path)) {
            name = "\(base) \(n).pdf"
            n += 1
        }
        return name
    }

    static func safeName(_ title: String) -> String {
        let bad = CharacterSet(charactersIn: "/:\\?%*|\"<>").union(.newlines).union(.controlCharacters)
        let cleaned = title.components(separatedBy: bad).joined(separator: " ")
            .trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ".")))
        let short = String(cleaned.prefix(120))
        return short.isEmpty ? CaptionRules.untitled : short
    }
}
