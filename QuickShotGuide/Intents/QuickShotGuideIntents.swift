import AppIntents
import Foundation
import UniformTypeIdentifiers
import QuickShotGuideKit

// Siri, Shortcuts and Spotlight.

struct StartGuideIntent: AppIntent {
    static let title: LocalizedStringResource = "Start a Guide"
    static let description = IntentDescription("Starts a new Quick Shot guide: drag over part of the screen to capture the first step.")
    static let openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult {
        AppModel.shared.capture.newGuideOrAddStep()
        return .result()
    }
}

struct AddStepIntent: AppIntent {
    static let title: LocalizedStringResource = "Add a Step"
    static let description = IntentDescription("Adds a step to the guide you're recording, or starts a new guide.")
    static let openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult {
        AppModel.shared.capture.newGuideOrAddStep()
        return .result()
    }
}

struct FinishGuideIntent: AppIntent {
    static let title: LocalizedStringResource = "Finish the Guide"
    static let description = IntentDescription("Finishes the guide you're recording and opens it for review.")
    static let openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard AppModel.shared.capture.isRecording else {
            return .result(dialog: "You aren't recording a guide.")
        }
        AppModel.shared.capture.finishGuide()
        return .result(dialog: "Finished.")
    }
}

enum GuideExportFormat: String, AppEnum {
    case pdf
    case powerPoint

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Format"
    static let caseDisplayRepresentations: [GuideExportFormat: DisplayRepresentation] = [
        .pdf: "PDF",
        .powerPoint: "PowerPoint",
    ]

    var format: ExportFormat { self == .pdf ? .pdf : .powerPoint }
}

struct ExportLastGuideIntent: AppIntent {
    static let title: LocalizedStringResource = "Export My Last Guide"
    static let description = IntentDescription("Exports the guide you changed most recently as a PDF or PowerPoint file.")
    static let openAppWhenRun = false

    @Parameter(title: "Format", default: .pdf)
    var format: GuideExportFormat

    static var parameterSummary: some ParameterSummary {
        Summary("Export my last guide as \(\.$format)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
        guard let app = AppModel.shared, let guide = app.library.store.loadAll().first, let doc = app.library.document(for: guide.id) else {
            throw IntentFailure.noGuides
        }
        let dir = FileManager.default.temporaryDirectory.appending(path: "Intent-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appending(path: ExportPanel.safeFileName(doc.guide.displayTitle) + "." + format.format.fileExtension)
        let input = app.exportInput(for: doc)
        switch format {
        case .pdf: try PDFExporter.write(input, paper: app.settings.paperSize, to: url)
        case .powerPoint: try PPTXExporter.write(input, to: url)
        }
        let type: UTType = format == .pdf ? .pdf : (UTType(filenameExtension: "pptx") ?? .data)
        return .result(value: IntentFile(fileURL: url, filename: url.lastPathComponent, type: type))
    }
}

enum IntentFailure: Error, CustomLocalizedStringResourceConvertible {
    case noGuides
    case noImages

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .noGuides: "You don't have any guides yet."
        case .noImages: "None of those files could be read as images."
        }
    }
}

struct GuideEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Guide"
    static let defaultQuery = GuideQuery()

    let id: UUID
    let title: String
    let steps: Int

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title)", subtitle: "\(steps) steps")
    }

    init(_ guide: Guide) {
        id = guide.id
        title = guide.displayTitle
        steps = guide.steps.count
    }
}

struct GuideQuery: EntityStringQuery {
    @MainActor
    func entities(for identifiers: [UUID]) async throws -> [GuideEntity] {
        AppModel.shared.library.store.loadAll().filter { identifiers.contains($0.id) }.map(GuideEntity.init)
    }

    @MainActor
    func entities(matching string: String) async throws -> [GuideEntity] {
        AppModel.shared.library.store.loadAll()
            .filter { $0.displayTitle.localizedCaseInsensitiveContains(string) }
            .map(GuideEntity.init)
    }

    @MainActor
    func suggestedEntities() async throws -> [GuideEntity] {
        AppModel.shared.library.store.recent(limit: 10).map(GuideEntity.init)
    }
}

struct OpenGuideIntent: AppIntent {
    static let title: LocalizedStringResource = "Open a Guide"
    static let description = IntentDescription("Opens one of your Quick Shot guides.")
    static let openAppWhenRun = true

    @Parameter(title: "Guide")
    var guide: GuideEntity

    static var parameterSummary: some ParameterSummary {
        Summary("Open \(\.$guide)")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        AppModel.shared.windows.openGuide(guide.id)
        return .result()
    }
}

struct QuickShotGuideShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: StartGuideIntent(),
                    phrases: ["Start a guide in \(.applicationName)", "New \(.applicationName) guide"],
                    shortTitle: "Start a Guide", systemImageName: "camera.viewfinder")
        AppShortcut(intent: AddStepIntent(),
                    phrases: ["Add a step in \(.applicationName)"],
                    shortTitle: "Add a Step", systemImageName: "plus.viewfinder")
        AppShortcut(intent: FinishGuideIntent(),
                    phrases: ["Finish the guide in \(.applicationName)"],
                    shortTitle: "Finish the Guide", systemImageName: "checkmark.circle")
        AppShortcut(intent: ExportLastGuideIntent(),
                    phrases: ["Export my last guide with \(.applicationName)"],
                    shortTitle: "Export My Last Guide", systemImageName: "square.and.arrow.up")
        AppShortcut(intent: OpenGuideIntent(),
                    phrases: ["Open a guide in \(.applicationName)"],
                    shortTitle: "Open a Guide", systemImageName: "doc.richtext")
    }
}
