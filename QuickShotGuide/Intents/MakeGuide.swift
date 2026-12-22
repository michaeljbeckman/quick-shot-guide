import AppIntents
import Foundation
import UniformTypeIdentifiers
import QuickShotGuideKit

/// Builds a guide from pictures and words that already exist, with no screen capture. This is how a
/// shortcut, a script or an AI agent hands Quick Shot Guide its work and gets a finished guide back.
enum GuideFactory {
    enum Failure: Error { case noImages }

    /// Writes the guide into the store. Captions are used as written; a missing caption is left empty.
    @discardableResult
    static func make(title: String, images: [Data], captions: [String], store: GuideStore) throws -> Guide {
        var guide = Guide(title: title.trimmingCharacters(in: .whitespacesAndNewlines), layout: GuideLayout.auto.rawValue)
        for (i, data) in images.enumerated() {
            guard let image = ImageProcessing.load(data), let png = ImageProcessing.pngData(image) else { continue }
            let file = try store.writeImage(png, guideID: guide.id)
            // Pictures this wide almost always come from a Retina screen.
            var step = Step(imageFile: file, pixelSize: CGSize(width: image.width, height: image.height),
                            scale: image.width >= 1600 ? 2 : 1)
            let words = captions.indices.contains(i) ? captions[i].trimmingCharacters(in: .whitespacesAndNewlines) : ""
            step.spoken = words
            if !words.isEmpty { step.edited = words }
            guide.steps.append(step)
        }
        guard !guide.steps.isEmpty else { throw Failure.noImages }
        try store.save(guide)
        return guide
    }
}

struct MakeGuideIntent: AppIntent {
    static let title: LocalizedStringResource = "Make a Guide from Images"
    static let description = IntentDescription("Turns a list of images and a caption for each into a Quick Shot guide, and returns it as a PDF. Nothing is captured from the screen.")
    static let openAppWhenRun = false

    @Parameter(title: "Title")
    var guideTitle: String

    @Parameter(title: "Images", supportedContentTypes: [.image])
    var images: [IntentFile]

    @Parameter(title: "Captions", default: [])
    var captions: [String]

    static var parameterSummary: some ParameterSummary {
        Summary("Make a guide called \(\.$guideTitle) from \(\.$images) with \(\.$captions)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
        guard let app = AppModel.shared else { throw IntentFailure.noGuides }
        let guide: Guide
        do {
            guide = try GuideFactory.make(title: guideTitle, images: images.map(\.data), captions: captions, store: app.library.store)
        } catch {
            throw IntentFailure.noImages
        }
        app.library.refresh()
        guard let doc = app.library.document(for: guide.id) else { throw IntentFailure.noGuides }
        let dir = FileManager.default.temporaryDirectory.appending(path: "Intent-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appending(path: ExportPanel.safeFileName(doc.guide.displayTitle) + ".pdf")
        try PDFExporter.write(app.exportInput(for: doc), paper: app.settings.paperSize, to: url)
        app.autoSaver.guideChanged(doc)
        return .result(value: IntentFile(fileURL: url, filename: url.lastPathComponent, type: .pdf))
    }
}
