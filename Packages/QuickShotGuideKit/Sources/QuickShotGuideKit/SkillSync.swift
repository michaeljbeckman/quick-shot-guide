import Foundation

/// Keeps a folder of agent skills in step with the guides a person has switched on:
/// "connect your agent once", with no export step. It only ever changes folders it made
/// itself, which it remembers in a small manifest beside them.
public enum SkillSync {
    public static let manifestName = ".quick-shot-guide-skills.json"

    public struct Manifest: Codable, Equatable, Sendable {
        /// Skill folder name → the guide it was made from.
        public var folders: [String: UUID] = [:]
        public init(folders: [String: UUID] = [:]) { self.folders = folders }
    }

    public struct Outcome: Equatable, Sendable {
        public var written: [String] = []
        public var removed: [String] = []
        /// Left out because a folder of that name is already there and is not Quick Shot Guide's.
        public var skipped: [String] = []
    }

    public static func manifest(in directory: URL) -> Manifest {
        guard let data = try? Data(contentsOf: directory.appending(path: manifestName)),
              let found = try? JSONDecoder().decode(Manifest.self, from: data) else { return Manifest() }
        return found
    }

    /// Makes `directory` hold one skill folder for each guide given, rewrites the ones that were there,
    /// and removes Quick Shot Guide's folders for guides no longer given. Other folders are never touched.
    @discardableResult
    public static func sync(_ inputs: [ExportInput], options: SkillExporter.Options = SkillExporter.Options(),
                            into directory: URL) throws -> Outcome {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let old = manifest(in: directory)
        var next = Manifest()
        var outcome = Outcome()
        var taken = Set<String>()

        for input in inputs {
            let base = SkillExporter.name(for: input.guide.displayTitle)
            var name = base
            var n = 2
            while taken.contains(name) {
                name = numbered(base, n)
                n += 1
            }
            taken.insert(name)
            let folder = directory.appending(path: name)
            let exists = fm.fileExists(atPath: folder.path)
            if exists && old.folders[name] == nil {
                outcome.skipped.append(name)
                continue
            }
            if exists { try fm.removeItem(at: folder) }
            for file in SkillExporter.files(input, options: options, name: name) {
                let url = directory.appending(path: file.path)
                try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try file.data.write(to: url, options: .atomic)
            }
            next.folders[name] = input.guide.id
            outcome.written.append(name)
        }

        for name in old.folders.keys.sorted() where next.folders[name] == nil {
            let folder = directory.appending(path: name)
            if fm.fileExists(atPath: folder.path) { try fm.removeItem(at: folder) }
            outcome.removed.append(name)
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(next).write(to: directory.appending(path: manifestName), options: .atomic)
        return outcome
    }

    /// A guide to share and the look its screenshots' markup is drawn in.
    public struct Item: Sendable {
        public var guide: Guide
        public var style: StyleDefinition
        public init(guide: Guide, style: StyleDefinition) {
            self.guide = guide
            self.style = style
        }
    }

    /// Loads each guide's screenshots from the library and syncs, holding the folder's security scope while it works.
    @discardableResult
    public static func sync(_ items: [Item], store: GuideStore, into folder: URL) throws -> Outcome {
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        let inputs = items.map { ExportInput.load($0.guide, store: store, style: $0.style, footer: "") }
        return try sync(inputs, into: folder)
    }

    /// "name-2", "name-3"… kept inside the 64-character limit.
    static func numbered(_ base: String, _ n: Int) -> String {
        let suffix = "-\(n)"
        var stem = String(base.prefix(SkillExporter.maxNameLength - suffix.count))
        while stem.hasSuffix("-") { stem.removeLast() }
        return stem + suffix
    }
}
