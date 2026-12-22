import AppKit
import SwiftUI
import UniformTypeIdentifiers
import QuickShotGuideKit

/// The standard save panel as a sheet, with Format and Paper Size in an accessory row.
@Observable
final class ExportOptions {
    var format: ExportFormat
    var paper: PaperSize
    init(format: ExportFormat, paper: PaperSize) {
        self.format = format
        self.paper = paper
    }
}

struct ExportAccessory: View {
    @Bindable var options: ExportOptions
    let onFormatChange: (ExportFormat) -> Void

    var body: some View {
        HStack(spacing: 16) {
            Picker(String(localized: "Format:"), selection: $options.format) {
                Text("PDF").tag(ExportFormat.pdf)
                Text("PowerPoint").tag(ExportFormat.powerPoint)
            }
            .fixedSize()
            .onChange(of: options.format) { _, f in onFormatChange(f) }
            Picker(String(localized: "Paper Size:"), selection: $options.paper) {
                ForEach(PaperSize.allCases, id: \.self) { Text($0.displayName).tag($0) }
            }
            .fixedSize()
            .disabled(options.format != .pdf)
        }
        .padding(12)
    }
}

enum ExportPanel {
    static func contentType(_ format: ExportFormat) -> UTType {
        format == .pdf ? .pdf : (UTType(filenameExtension: "pptx") ?? .data)
    }

    static func safeFileName(_ title: String) -> String {
        let cleaned = title.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        return cleaned.isEmpty ? CaptionRules.untitled : cleaned
    }

    static func run(for doc: GuideDocument, app: AppModel, format: ExportFormat, window: NSWindow) {
        let options = ExportOptions(format: format, paper: app.settings.paperSize)
        let panel = NSSavePanel()
        panel.nameFieldStringValue = safeFileName(doc.guide.displayTitle)
        panel.allowedContentTypes = [contentType(format)]
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        let accessory = NSHostingView(rootView: ExportAccessory(options: options) { [weak panel] f in
            panel?.allowedContentTypes = [contentType(f)]
        })
        accessory.frame.size = accessory.fittingSize
        panel.accessoryView = accessory
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            if options.format == .pdf { app.settings.paperSize = options.paper }
            write(doc: doc, app: app, format: options.format, paper: options.paper, to: url, window: window)
        }
    }

    static func write(doc: GuideDocument, app: AppModel, format: ExportFormat, paper: PaperSize, to url: URL, window: NSWindow?) {
        let input = app.exportInput(for: doc)
        let after = app.settings.afterExport
        Task {
            let result: Result<Void, Error> = await Task.detached(priority: .userInitiated) {
                do {
                    switch format {
                    case .pdf: try PDFExporter.write(input, paper: paper, to: url)
                    case .powerPoint: try PPTXExporter.write(input, to: url)
                    }
                    return .success(())
                } catch {
                    return .failure(error)
                }
            }.value
            switch result {
            case .success:
                switch after {
                case .showInFinder: NSWorkspace.shared.activateFileViewerSelecting([url])
                case .openFile: NSWorkspace.shared.open(url)
                case .doNothing: break
                }
            case .failure(let error):
                let alert = NSAlert(error: error)
                alert.messageText = String(localized: "Quick Shot Guide couldn’t export “\(doc.guide.displayTitle)”")
                alert.informativeText = String(localized: "Nothing was lost. Check there’s space on the disk, then try again.")
                if let window { alert.beginSheetModal(for: window, completionHandler: nil) } else { alert.runModal() }
            }
        }
    }

    /// A PDF in the temporary folder, for Share….
    static func temporaryPDF(for doc: GuideDocument, app: AppModel) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appending(path: "Share-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appending(path: safeFileName(doc.guide.displayTitle) + ".pdf")
        try PDFExporter.write(app.exportInput(for: doc), paper: app.settings.paperSize, to: url)
        return url
    }
}
