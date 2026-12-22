import Foundation

public enum GuideStoreError: Error, Equatable {
    case notFound(UUID)
    case unreadable(UUID)
}

/// The guide library: `<root>/Guides/<guide id>/guide.json` plus one PNG per step.
/// Every write is atomic (written to a temporary file, then renamed), so a crash
/// mid-save leaves the previous guide.json intact.
public struct GuideStore: Sendable {
    public let root: URL

    public init(root: URL) {
        self.root = root
    }

    /// The default library inside the app's container.
    public static func appDefault() throws -> GuideStore {
        let base = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                               appropriateFor: nil, create: true)
        return GuideStore(root: base)
    }

    public var guidesDirectory: URL { root.appending(path: "Guides", directoryHint: .isDirectory) }

    public func directory(for id: UUID) -> URL {
        guidesDirectory.appending(path: id.uuidString, directoryHint: .isDirectory)
    }

    public func jsonURL(for id: UUID) -> URL {
        directory(for: id).appending(path: "guide.json")
    }

    public func imageURL(guideID: UUID, file: String) -> URL {
        directory(for: guideID).appending(path: file)
    }

    public func imageURL(_ guide: Guide, _ step: Step) -> URL {
        imageURL(guideID: guide.id, file: step.imageFile)
    }

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    // MARK: Writing

    public func save(_ guide: Guide) throws {
        let dir = directory(for: guide.id)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let data = try Self.encoder.encode(guide)
        try data.write(to: jsonURL(for: guide.id), options: .atomic)
    }

    /// A file name for a new step's screenshot. The name can go into the guide before the PNG is on disk.
    public func newImageName() -> String {
        "step-\(UUID().uuidString.prefix(8).lowercased()).png"
    }

    /// Writes PNG data under a name from `newImageName()`.
    public func writeImage(_ png: Data, named name: String, guideID: UUID) throws {
        let dir = directory(for: guideID)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try png.write(to: dir.appending(path: name), options: .atomic)
    }

    /// Writes PNG data for a new step and returns its file name.
    public func writeImage(_ png: Data, guideID: UUID) throws -> String {
        let name = newImageName()
        try writeImage(png, named: name, guideID: guideID)
        return name
    }

    /// Removes one screenshot (a step dropped before it was kept). Other files are left alone.
    public func removeImage(named name: String, guideID: UUID) {
        try? FileManager.default.removeItem(at: directory(for: guideID).appending(path: name))
    }

    public func delete(_ id: UUID) throws {
        let dir = directory(for: id)
        if FileManager.default.fileExists(atPath: dir.path) {
            try FileManager.default.removeItem(at: dir)
        }
    }

    /// Copies a guide and its images under a new id.
    public func duplicate(_ guide: Guide, title: String) throws -> Guide {
        var copy = guide
        copy.id = UUID()
        copy.title = title
        copy.createdAt = .now
        copy.updatedAt = .now
        copy.steps = guide.steps.map { var s = $0; s.id = UUID(); return s }
        let dir = directory(for: copy.id)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for step in guide.steps {
            let src = imageURL(guide, step)
            let dst = dir.appending(path: step.imageFile)
            if FileManager.default.fileExists(atPath: src.path) {
                try FileManager.default.copyItem(at: src, to: dst)
            }
        }
        try save(copy)
        return copy
    }

    /// Removes PNGs no step points to (left behind by deleted or retaken steps).
    @discardableResult
    public func removeOrphanImages(_ guide: Guide) -> Int {
        let dir = directory(for: guide.id)
        let used = Set(guide.steps.map(\.imageFile) + (guide.skipped ?? []).map(\.step.imageFile))
        let files = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        var removed = 0
        for f in files where f.hasSuffix(".png") && !used.contains(f) {
            if (try? FileManager.default.removeItem(at: dir.appending(path: f))) != nil { removed += 1 }
        }
        return removed
    }

    // MARK: Reading

    public func load(_ id: UUID) throws -> Guide {
        let url = jsonURL(for: id)
        guard FileManager.default.fileExists(atPath: url.path) else { throw GuideStoreError.notFound(id) }
        do {
            return try Self.decoder.decode(Guide.self, from: Data(contentsOf: url))
        } catch {
            throw GuideStoreError.unreadable(id)
        }
    }

    /// Every readable guide, most recently changed first. Unreadable folders are skipped.
    public func loadAll() -> [Guide] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: guidesDirectory.path)) ?? []
        return names.compactMap(UUID.init(uuidString:))
            .compactMap { try? load($0) }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    public func recent(limit: Int = 5) -> [Guide] {
        Array(loadAll().prefix(limit))
    }

    public func imageData(_ guide: Guide, _ step: Step) -> Data? {
        try? Data(contentsOf: imageURL(guide, step))
    }
}
