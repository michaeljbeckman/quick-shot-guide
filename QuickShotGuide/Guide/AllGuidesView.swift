import SwiftUI
import QuickShotGuideKit

/// The guides library: big covers, newest first, one search and a Record button. Guides can be grouped by
/// the app they were made in, and Select picks several to delete at once. The bar on top is Liquid Glass.
struct AllGuidesView: View {
    let app: AppModel
    @State private var search = ""
    @State private var confirmDelete: Guide?
    @State private var selecting = false
    @State private var selected: Set<UUID> = []
    @State private var confirmDeleteSelected = false
    @AppStorage("groupGuidesByApp") private var grouped = false

    /// Search across titles, step text, what was said, tags and apps, best first, with the matching step.
    private var found: [(guide: Guide, snippet: String)] {
        let byID = Dictionary(uniqueKeysWithValues: app.library.guides.map { ($0.id, $0) })
        return GuideSearch.search(search, in: app.library.guides).compactMap { hit in byID[hit.guideID].map { ($0, hit.snippet) } }
    }

    /// Guides grouped by the app they were made in, biggest group first. Empty when no guide knows its app.
    static func byApp(_ guides: [Guide], other: String) -> [(name: String, guides: [Guide])] {
        guard guides.contains(where: { !($0.appName ?? "").isEmpty }) else { return [] }
        let groups = Dictionary(grouping: guides) { g -> String in
            let name = g.appName ?? ""
            return name.isEmpty ? other : name
        }
        return groups.map { (name: $0.key, guides: $0.value) }
            .sorted { a, b in
                if a.name == other || b.name == other { return b.name == other && a.name != other }
                return a.guides.count != b.guides.count ? a.guides.count > b.guides.count : a.name < b.name
            }
    }

    private static let columns = [GridItem(.adaptive(minimum: 210, maximum: 260), spacing: 26, alignment: .top)]

    private var searching: Bool { !search.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                header
                if app.library.guides.isEmpty {
                    empty
                } else {
                    ScrollView {
                        content
                            .padding(.horizontal, 32)
                            .padding(.top, 12)
                            .padding(.bottom, selecting ? 96 : 32)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .scrollEdgeEffectStyle(.soft, for: .top)
                }
            }
            if selecting { selectionBar.padding(.bottom, 22).transition(.move(edge: .bottom).combined(with: .opacity)) }
        }
        .animation(QuickTheme.spring, value: selecting)
        .frame(minWidth: 760, minHeight: 520)
        .onChange(of: app.library.guides.map(\.id)) { _, ids in selected.formIntersection(ids) }
        .confirmationDialog(String(localized: "Delete “\(confirmDelete?.displayTitle ?? "")”?"),
                            isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } }),
                            presenting: confirmDelete) { guide in
            Button(String(localized: "Delete Guide"), role: .destructive) { delete([guide.id]) }
            Button(String(localized: "Cancel"), role: .cancel) {}
        } message: { _ in
            Text("Its screenshots and captions will be deleted. Files you exported are kept.")
        }
        .confirmationDialog(selected.count == 1 ? String(localized: "Delete 1 guide?") : String(localized: "Delete \(selected.count) guides?"),
                            isPresented: $confirmDeleteSelected) {
            Button(selected.count == 1 ? String(localized: "Delete Guide") : String(localized: "Delete \(selected.count) Guides"), role: .destructive) {
                delete(Array(selected))
                selected = []
                selecting = false
            }
            Button(String(localized: "Cancel"), role: .cancel) {}
        } message: {
            Text("Their screenshots and captions will be deleted. Files you exported are kept.")
        }
    }

    private func delete(_ ids: [UUID]) {
        for id in ids {
            app.windows.closeGuideWindow(id)
            app.library.delete(id)
        }
    }

    @ViewBuilder private var content: some View {
        if searching {
            let hits = found
            if hits.isEmpty {
                Text("Nothing matches “\(search)”.")
                    .font(QuickTheme.body(15))
                    .foregroundStyle(QuickTheme.muted)
                    .frame(maxWidth: .infinity, minHeight: 200)
            } else {
                grid(hits.map { ($0.guide, Optional($0.snippet)) })
            }
        } else if grouped, case let groups = Self.byApp(app.library.guides, other: String(localized: "Other")), !groups.isEmpty {
            VStack(alignment: .leading, spacing: 34) {
                ForEach(groups, id: \.name) { group in
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(group.name).font(.title3.weight(.semibold)).foregroundStyle(QuickTheme.text)
                            Text("\(group.guides.count)").font(.callout).foregroundStyle(QuickTheme.muted)
                        }
                        grid(group.guides.map { ($0, nil) })
                    }
                }
            }
        } else {
            grid(app.library.guides.map { ($0, nil) })
        }
    }

    private func grid(_ items: [(Guide, String?)]) -> some View {
        LazyVGrid(columns: Self.columns, alignment: .leading, spacing: 30) {
            ForEach(items, id: \.0.id) { guide, snippet in
                GuideCover(guide: guide, app: app, snippet: snippet,
                           selecting: selecting, isSelected: selected.contains(guide.id),
                           onToggle: { toggle(guide.id) }) { confirmDelete = $0 }
            }
        }
    }

    private func toggle(_ id: UUID) {
        if selected.contains(id) { selected.remove(id) } else { selected.insert(id) }
    }

    private var header: some View {
        HStack(spacing: 14) {
            Text("Your Guides")
                .font(QuickTheme.display(28))
                .foregroundStyle(QuickTheme.text)
            Spacer(minLength: 16)
            GlassEffectContainer(spacing: 10) {
                HStack(spacing: 10) {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField(String(localized: "Search words, steps or apps"), text: $search)
                            .textFieldStyle(.plain)
                            .font(QuickTheme.body(14))
                            .accessibilityLabel(String(localized: "Search your guides"))
                        if !search.isEmpty {
                            Button { search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                                .buttonStyle(.plain)
                                .accessibilityLabel(String(localized: "Clear search"))
                        }
                    }
                    .padding(.horizontal, 14)
                    .frame(width: 280, height: 36)
                    .glassEffect(.regular, in: Capsule())
                    if !app.library.guides.isEmpty {
                        Button { grouped.toggle() } label: {
                            Label(grouped ? String(localized: "Ungroup") : String(localized: "Group by App"),
                                  systemImage: grouped ? "square.grid.2x2" : "rectangle.3.group")
                        }
                        .buttonStyle(.glass)
                        .help(String(localized: "Group guides by the app they were made in"))
                        Button(selecting ? String(localized: "Done") : String(localized: "Select")) {
                            selecting.toggle()
                            if !selecting { selected = [] }
                        }
                        .buttonStyle(.glass)
                    }
                    Button {
                        app.capture.toggleRecord()
                    } label: {
                        HStack(spacing: 8) {
                            Circle().fill(QuickTheme.record).frame(width: 9, height: 9)
                            Text("Record a Guide")
                        }
                    }
                    .buttonStyle(.glassProminent)
                }
            }
        }
        .padding(.horizontal, 32)
        .padding(.top, 30)
        .padding(.bottom, 14)
    }

    private var selectionBar: some View {
        GlassEffectContainer(spacing: 12) {
            HStack(spacing: 14) {
                Text(selected.isEmpty ? String(localized: "Click guides to select them")
                     : selected.count == 1 ? String(localized: "1 selected") : String(localized: "\(selected.count) selected"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 150)
                Button(String(localized: "Select All")) { selected = Set(app.library.guides.map(\.id)) }
                    .buttonStyle(.glass)
                Button(role: .destructive) { confirmDeleteSelected = true } label: {
                    Label(String(localized: "Delete…"), systemImage: "trash")
                }
                .buttonStyle(.glass)
                .disabled(selected.isEmpty)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .glassEffect(.regular, in: Capsule())
        }
    }

    private var empty: some View {
        VStack(spacing: 18) {
            Image(systemName: "rectangle.stack").font(.system(size: 44, weight: .light)).foregroundStyle(.secondary)
            Text("No guides yet")
                .font(QuickTheme.display(22))
                .foregroundStyle(QuickTheme.text)
            Text("Press Record a Guide, click through the task and say what you're doing.")
                .font(QuickTheme.body(14))
                .foregroundStyle(QuickTheme.muted)
            Button { app.capture.toggleRecord() } label: { Text("Record a Guide") }
                .buttonStyle(.glassProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// One guide in the library: its first page, its title and how many steps.
struct GuideCover: View {
    let guide: Guide
    let app: AppModel
    /// The matching step's words, under the title, in search results.
    var snippet: String? = nil
    /// In Select mode a click picks the guide instead of opening it.
    var selecting = false
    var isSelected = false
    var onToggle: () -> Void = {}
    let onDelete: (Guide) -> Void
    @State private var page: CGImage?

    /// "6 steps · Google Chrome · today".
    static func detail(_ guide: Guide, now: Date = .now) -> String {
        let steps = guide.steps.count == 1 ? String(localized: "1 step") : String(localized: "\(guide.steps.count) steps")
        let day: String
        let cal = Calendar.current
        if cal.isDateInToday(guide.updatedAt) { day = String(localized: "today") }
        else if cal.isDateInYesterday(guide.updatedAt) { day = String(localized: "yesterday") }
        else { day = guide.updatedAt.formatted(.dateTime.month(.abbreviated).day()) }
        return [steps, guide.appName, day].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// Steps still without words: a recording that isn't a finished guide yet.
    private var unfinished: Bool { guide.steps.contains { $0.caption(guide.captionMode).isEmpty } }

    private var stepsLine: String {
        guide.steps.count == 1 ? String(localized: "1 step") : String(localized: "\(guide.steps.count) steps")
    }

    var body: some View {
        Button {
            if selecting { onToggle() } else { app.windows.openGuide(guide.id) }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Group {
                    if let page {
                        Image(decorative: page, scale: 1)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fit)
                    } else {
                        Rectangle()
                            .fill(QuickTheme.surface)
                            .aspectRatio(app.landscape(for: guide) ? 1.29 : 0.77, contentMode: .fit)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(isSelected ? Color.accentColor : QuickTheme.line, lineWidth: isSelected ? 3 : 1))
                .overlay {
                    if unfinished {
                        RoundedRectangle(cornerRadius: 12)
                            .strokeBorder(Color.orange, style: StrokeStyle(lineWidth: 2, dash: [7, 5]))
                    }
                }
                .overlay(alignment: .topLeading) {
                    if unfinished {
                        Text("Unfinished")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 10).padding(.vertical, 4)
                            .glassEffect(.regular, in: Capsule())
                            .padding(8)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if selecting {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 22, weight: .semibold))
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(isSelected ? Color.white : Color.white, isSelected ? Color.accentColor : Color.black.opacity(0.35))
                            .padding(8)
                    }
                }
                .shadow(color: .black.opacity(0.45), radius: 14, y: 8)
                .padding(.bottom, 10)
                Text(guide.displayTitle)
                    .font(QuickTheme.display(15))
                    .foregroundStyle(QuickTheme.text)
                    .lineLimit(2)
                Text(GuideCover.detail(guide))
                    .font(QuickTheme.body(12))
                    .foregroundStyle(QuickTheme.muted)
                    .lineLimit(1)
                if let snippet, !snippet.isEmpty {
                    Text(snippet)
                        .font(QuickTheme.body(12))
                        .foregroundStyle(QuickTheme.muted)
                        .lineLimit(2)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(guide.displayTitle), \(stepsLine)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .contextMenu {
            Button(String(localized: "Open")) { app.windows.openGuide(guide.id) }
            Button(String(localized: "Pick a Look")) { app.windows.showLook(guide.id) }
            Button(String(localized: "Rename…")) { app.windows.openGuide(guide.id, selectTitle: true) }
            if Features.checkGuide {
                Button(String(localized: "Check This Guide…")) {
                    if let doc = app.library.document(for: guide.id) { GuideChecker.start(app: app, doc: doc) }
                }
            }
            Button(String(localized: "Duplicate")) { _ = app.library.duplicate(guide.id) }
            Menu(String(localized: "Tags")) {
                ForEach(guide.tags ?? [], id: \.self) { t in
                    Button(String(localized: "Remove “\(t)”")) { app.library.setTags((guide.tags ?? []).filter { $0 != t }, for: guide.id) }
                }
                if !(guide.tags ?? []).isEmpty { Divider() }
                ForEach(Tags.suggested(for: guide), id: \.self) { t in
                    Button(String(localized: "Add “\(t)”")) { app.library.setTags(Tags.adding([t], to: guide.tags), for: guide.id) }
                }
                Button(String(localized: "Add Tag…")) { app.windows.openGuide(guide.id) }
            }
            Button(String(localized: "Copy for Any Assistant")) {
                // The guide as plain text with its steps: paste it into ChatGPT, Gemini or any assistant.
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(SkillExporter.markdown(guide), forType: .string)
            }
            Toggle(String(localized: "Use with Your Assistant"), isOn: Binding(
                get: { app.agentLink.isShared(guide.id) },
                set: { on in
                    if !on && app.settings.agentAllGuides {
                        // Leaving "all guides": keep every other guide shared.
                        app.settings.agentGuideIDs = app.library.guides.map(\.id.uuidString)
                        app.settings.agentAllGuides = false
                    }
                    _ = app.agentLink.setShared(on, guide)
                }))
            Divider()
            Button(String(localized: "Delete Guide…")) { onDelete(guide) }
        }
        .task(id: "\(guide.updatedAt.timeIntervalSince1970)|\(guide.styleID)|\(app.landscape(for: guide))") { await render() }
    }

    private func render() async {
        page = await Self.firstPage(guide, app: app)
    }

    /// The guide's first page as a picture, drawn off the main thread.
    static func firstPage(_ guide: Guide, app: AppModel, scale: CGFloat = 0.7) async -> CGImage? {
        let store = app.library.store
        let style = app.style(for: guide)
        let footer = app.footer()
        let paper = app.settings.paperSize
        let landscape = app.landscape(for: guide)
        return await Task.detached(priority: .utility) { () -> CGImage? in
            var input = ExportInput.load(guide, store: store, style: style, footer: footer)
            input.landscape = landscape
            guard let first = PDFExporter.pages(input, paper: paper).first else { return nil }
            return PageImage.render(first, scale: scale, image: { input.exportImage($0) }, logo: nil)
        }.value
    }
}
