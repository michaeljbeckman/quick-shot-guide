import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import QuickShotGuideKit

/// The guide as the page that will be sent, with the looks and Send under the thumb.
struct GuideScreen: View {
    let guideID: UUID
    let edit: () -> Void
    @Environment(MobileLibrary.self) private var library
    @Environment(MobileAgentLink.self) private var agent
    @Environment(\.displayScale) private var displayScale
    @State private var sharing = false
    @State private var pages: [CGImage] = []
    @State private var pdf: URL?
    @State private var picks: [PhotosPickerItem] = []
    @State private var pickingAgentFolder = false
    @State private var shareAfterPicking = false
    @State private var pptx: URL?

    private var guide: Guide? { library.guide(guideID) }
    private var paper: PaperSize { Locale.current.measurementSystem == .us ? .usLetter : .a4 }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 16) {
                ForEach(pages.indices, id: \.self) { i in
                    Image(decorative: pages[i], scale: 1)
                        .resizable()
                        .scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .frame(maxWidth: 760)
                }
                if let guide { MobileGuideFacts(guide: guide).frame(maxWidth: 760) }
            }
            .padding(16)
            .frame(maxWidth: .infinity)
        }
        .background(Color.black)
        .scrollEdgeEffectStyle(.soft, for: .all)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaBar(edge: .bottom) { bar }
        .task(id: guide?.updatedAt) { await draw() }
        .sheet(isPresented: $sharing) {
            if let file = pptx ?? pdf { ActivityView(items: [file]).presentationDetents([.medium, .large]) }
        }
        .onChange(of: sharing) { _, on in if !on { pptx = nil } }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Toggle(isOn: sharedWithAgent) {
                        Label("Share with My Agent", systemImage: "point.3.connected.trianglepath.dotted")
                    }
                    Button(agent.isConnected ? "Change Agent Folder…" : "Choose Agent Folder…") { pickingAgentFolder = true }
                    Divider()
                    Button("Send as PowerPoint", systemImage: "rectangle.on.rectangle") { sendPowerPoint() }
                } label: {
                    Image(systemName: "ellipsis")
                }
                .accessibilityLabel("More")
            }
        }
        .fileImporter(isPresented: $pickingAgentFolder, allowedContentTypes: [.folder]) { result in
            let share = shareAfterPicking
            shareAfterPicking = false
            guard case .success(let url) = result else { return }
            agent.connect(url)
            if share, agent.isConnected { agent.setShared(true, guideID) }
            Task { await agent.sync(library) }
        }
        .task { if Demo.film { await film() } }
        .onChange(of: picks) { _, items in
            guard !items.isEmpty else { return }
            Task { await addSteps(items) }
        }
    }

    private var title: Binding<String> {
        Binding(get: { guide?.displayTitle ?? "" },
                set: { new in
                    guard var g = guide, new != g.displayTitle else { return }
                    g.title = new
                    library.save(g)
                })
    }

    private var bar: some View {
        GlassEffectContainer(spacing: 12) {
            VStack(spacing: 12) {
                // All six fit across a phone without scrolling.
                HStack(spacing: 2) {
                    ForEach(StyleID.looks.filter { $0 != StyleID.brand }, id: \.self) { id in
                        LookButton(style: Styles.definition(id), chosen: guide.map { Styles.lookID(for: $0) } == id) { choose(id) }
                    }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                HStack(spacing: 10) {
                    PhotosPicker(selection: $picks, selectionBehavior: .ordered, matching: .screenshots) {
                        Image(systemName: "plus").fontWeight(.semibold)
                    }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .accessibilityLabel("Add Steps")
                    Button(action: edit) { Text("Edit Steps").lineLimit(1).fixedSize() }
                        .buttonStyle(.glass)
                    Spacer(minLength: 0)
                    Button(action: send) {
                        Label("Send", systemImage: "square.and.arrow.up")
                            .fontWeight(.semibold).foregroundStyle(.black)
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(pdf == nil)
                }
                .controlSize(.large)
            }
            .frame(maxWidth: 560)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 6)
    }

    /// The switch that keeps this guide in the agent's skills folder. The first time, it asks for the folder.
    private var sharedWithAgent: Binding<Bool> {
        Binding(get: { agent.isShared(guideID) },
                set: { on in
                    if on {
                        guard agent.isConnected else { shareAfterPicking = true; pickingAgentFolder = true; return }
                    }
                    agent.setShared(on, guideID)
                    Task { await agent.sync(library) }
                })
    }

    private func send() {
        if pdf != nil { sharing = true }
    }

    /// The same guide as a PowerPoint file, made on the device (the exporter has no Mac-only parts).
    private func sendPowerPoint() {
        guard let guide else { return }
        let input = ExportInput.load(guide, store: library.store, style: Styles.definition(Styles.lookID(for: guide)), footer: "")
        let url = FileManager.default.temporaryDirectory.appending(path: MarkdownVault.fileName(for: guide.displayTitle) + ".pptx")
        guard (try? PPTXExporter.data(input).write(to: url, options: .atomic)) != nil else { return }
        pptx = url
        sharing = true
    }

    /// `-demo film`: two other looks, then Send.
    private func film() async {
        try? await Task.sleep(for: .seconds(2.0))
        for id in [StyleID.midnight, StyleID.blueprint] {
            choose(id)
            try? await Task.sleep(for: .seconds(1.25))
        }
        send()
    }

    private func choose(_ id: String) {
        guard var g = guide, Styles.lookID(for: g) != id else { return }
        g.styleID = id
        if g.layout == nil { g.layout = GuideLayout.auto.rawValue }
        library.save(g)
    }

    private func addSteps(_ items: [PhotosPickerItem]) async {
        var shots: [Data] = []
        for item in items {
            if let data = try? await item.loadTransferable(type: Data.self) { shots.append(data) }
        }
        picks = []
        if await library.add(shots, to: guideID, scale: displayScale) != nil { edit() }
    }

    /// Draws the pages and writes the PDF, off the main thread.
    private func draw() async {
        guard let guide else { return }
        let store = library.store, paper = paper
        let name = guide.displayTitle.replacingOccurrences(of: "/", with: "-")
        let drawn: ([CGImage], URL?) = await Task.detached {
            let input = ExportInput.load(guide, store: store, style: Styles.resolved(for: guide), footer: "")
            let images = PDFExporter.pages(input, paper: paper).compactMap {
                PageImage.render($0, scale: 2, image: { input.exportImage($0) }, logo: nil)
            }
            let url = URL.temporaryDirectory.appending(path: "\(name).pdf")
            let written = (try? PDFExporter.write(input, paper: paper, to: url)) != nil
            return (images, written ? url : nil)
        }.value
        guard !Task.isCancelled else { return }
        pages = drawn.0
        pdf = drawn.1
        if agent.isShared(guideID) { await agent.sync(library) }
    }
}

/// A look, shown as a small page in its own colours with its name under it.
struct LookButton: View {
    let style: StyleDefinition
    let chosen: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color(cgColor: style.page.cgColor))
                    VStack(alignment: .leading, spacing: 4) {
                        RoundedRectangle(cornerRadius: 1).fill(Color(cgColor: style.text.cgColor)).frame(width: 26, height: 4)
                        HStack(spacing: 4) {
                            Circle().fill(Color(cgColor: style.badgeFill.cgColor)).frame(width: 7, height: 7)
                            RoundedRectangle(cornerRadius: 1).fill(Color(cgColor: style.secondary.cgColor)).frame(width: 18, height: 3)
                        }
                    }
                    .padding(6)
                }
                .frame(width: 44, height: 34)
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(.white.opacity(chosen ? 1 : 0.2), lineWidth: chosen ? 2 : 1))
                Text(style.name).font(.caption2).foregroundStyle(chosen ? .primary : .secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
        }
        .buttonStyle(.plain)
    }
}


/// Under the pages: the guide's tags (add and remove) and the guides it links to or that link to it.
struct MobileGuideFacts: View {
    let guide: Guide
    @Environment(MobileLibrary.self) private var library
    @State private var newTag = ""

    var body: some View {
        let all = library.guides
        let links = Knowledge.links(of: guide, in: all)
        let back = Knowledge.backlinks(to: guide.id, in: all).filter { !links.contains($0) }
        VStack(alignment: .leading, spacing: 14) {
            Text("Tags").font(.headline)
            FlowTags(tags: guide.tags ?? []) { remove($0) }
            HStack {
                TextField("Add a tag", text: $newTag)
                    .textInputAutocapitalization(.never)
                    .onSubmit { add() }
                ForEach(Tags.suggested(for: guide).prefix(1), id: \.self) { t in
                    Button("+ \(t)") { save(Tags.adding([t], to: guide.tags)) }.foregroundStyle(.secondary)
                }
            }
            if !(links.isEmpty && back.isEmpty) {
                Text("Related").font(.headline).padding(.top, 4)
                ForEach(links + back, id: \.self) { id in
                    if let g = library.guide(id) {
                        NavigationLink(value: g.id) {
                            Label(g.displayTitle, systemImage: links.contains(id) ? "arrow.up.right" : "arrow.down.left")
                        }
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(white: 0.1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func add() {
        save(Tags.adding(newTag.components(separatedBy: ","), to: guide.tags))
        newTag = ""
    }

    private func remove(_ tag: String) { save((guide.tags ?? []).filter { $0 != tag }) }

    private func save(_ tags: [String]) {
        guard var g = library.guide(guide.id) else { return }
        g.tags = tags.isEmpty ? nil : tags
        library.save(g)
    }
}

/// Tags, each with a remove button.
struct FlowTags: View {
    let tags: [String]
    let remove: (String) -> Void
    var body: some View {
        if tags.isEmpty {
            Text("No tags yet.").font(.subheadline).foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(tags, id: \.self) { t in
                    HStack {
                        Text(t)
                        Spacer()
                        Button { remove(t) } label: { Image(systemName: "xmark.circle.fill") }
                            .foregroundStyle(.secondary)
                            .accessibilityLabel("Remove tag \(t)")
                    }
                }
            }
        }
    }
}
