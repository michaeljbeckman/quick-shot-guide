import SwiftUI
import PhotosUI
import QuickShotGuideKit

/// The sidebar of the split view: the screenshot stack, the guides, and (when there is nothing yet) how it works.
struct GuideList: View {
    @Binding var selection: UUID?
    @Binding var picks: [PhotosPickerItem]
    let bringingIn: Bool
    let dictate: () -> Void
    let drop: ([Data]) -> Void
    let close: () -> Void
    @Environment(MobileLibrary.self) private var library
    @Environment(ScreenshotStack.self) private var stack
    @State private var query = ""
    @State private var showingCapture = false
    @State private var recordingPick: PhotosPickerItem?
    @State private var makingFromRecording = false
    @State private var recordingNote: String?
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        List(selection: $selection) {
            if !stack.items.isEmpty {
                Section {
                    StackCard(dictate: dictate)
                        .tint(.white)
                        .frame(maxWidth: .infinity)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                        .listRowSeparator(.hidden)
                }
            } else if stack.isCollecting || stack.access == .denied || stack.access == .limited {
                Section {
                    StackPrompt()
                        .tint(.white)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                        .listRowSeparator(.hidden)
                }
            } else if library.guides.isEmpty {
                Section {
                    HowItWorks()
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 8, leading: 4, bottom: 8, trailing: 4))
                        .listRowSeparator(.hidden)
                }
            }
            if !query.trimmingCharacters(in: .whitespaces).isEmpty {
                Section("Results") {
                    let hits = GuideSearch.search(query, in: library.guides)
                    if hits.isEmpty { Text("No guide matches.").foregroundStyle(.secondary) }
                    ForEach(hits, id: \.guideID) { hit in
                        if let guide = library.guide(hit.guideID) {
                            NavigationLink(value: guide.id) {
                                VStack(alignment: .leading, spacing: 2) {
                                    GuideRow(guide: guide)
                                    if !hit.snippet.isEmpty {
                                        Text(hit.snippet).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                                    }
                                }
                            }
                        }
                    }
                }
            } else if !library.guides.isEmpty {
                Section("Guides") {
                    ForEach(library.guides, id: \.id) { guide in
                        NavigationLink(value: guide.id) { GuideRow(guide: guide) }
                            .contextMenu {
                                Button("Delete", systemImage: "trash", role: .destructive) { delete(guide.id) }
                            }
                    }
                    .onDelete { offsets in
                        for id in offsets.map({ library.guides[$0].id }) { delete(id) }
                    }
                }
            }
        }
        .searchable(text: $query, prompt: "Search guides")
        // The selected guide on iPad: a grey row, not the white the rest of the app is tinted.
        .tint(Color(white: 0.28))
        .scrollContentBackground(.hidden)
        // Quick Shot Guide's night, as on the Mac.
        .background(Color.black)
        .scrollEdgeEffectStyle(.soft, for: .all)
        .navigationTitle("Quick Shot Guide")
        .toolbar {
            ToolbarItem(placement: .largeTitle) {
                Wordmark(size: 30).frame(maxWidth: .infinity, alignment: .leading)
            }
            // The iPad sidebar has no large title, so the mark sits in the bar.
            if UIDevice.current.userInterfaceIdiom == .pad {
                ToolbarItem(placement: .principal) { Wordmark(size: 17) }
            }
            if Features.recordingImport {
                ToolbarItem(placement: .topBarTrailing) {
                    RecordingPickerButton(pick: $recordingPick, busy: makingFromRecording)
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { showingCapture = true } label: { Label("Capture from Anywhere", systemImage: "camera.viewfinder") }
                    .tint(.white)
            }
            ToolbarItem(placement: .bottomBar) {
                PhotosPicker(selection: $picks, selectionBehavior: .ordered, matching: .screenshots) {
                    Label("Choose Screenshots", systemImage: "photo.on.rectangle")
                }
                .tint(.white)
            }
            ToolbarSpacer(.flexible, placement: .bottomBar)
            ToolbarItem(placement: .bottomBar) {
                Button { startStack() } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "square.stack.3d.up.fill")
                        Text(bringingIn ? "Bringing them in…" : (stack.isCollecting ? "Start Over" : "Start a Stack"))
                    }
                    .fontWeight(.semibold)
                    .foregroundStyle(.black)
                    .padding(.horizontal, 6)
                }
                .buttonStyle(.glassProminent)
                .tint(.white)
                .disabled(bringingIn)
            }
        }
        .onChange(of: recordingPick) { _, item in
            guard let item else { return }
            recordingPick = nil
            Task { await makeFromRecording(item) }
        }
        .alert(recordingNote ?? "", isPresented: Binding(get: { recordingNote != nil }, set: { if !$0 { recordingNote = nil } })) {
            Button("OK", role: .cancel) {}
        }
        .sheet(isPresented: $showingCapture) { CaptureSetupView().presentationDetents([.medium, .large]) }
        // iPad: drag screenshots in from Photos or Files.
        .dropDestination(for: Data.self) { items, _ in
            drop(items)
            return true
        }
        .onAppear {
            stack.refresh()
            // A stack started outside the app (Siri, Shortcuts, Action Button) before Photos was ever asked:
            // ask with Apple's own prompt now, with no card or button of ours first (App Review 5.1.1(iv)).
            Task { await stack.askIfStartedOutside() }
            // Test switch: `-demo takestack` presses Dictate Through Them on launch.
            if Demo.mode == "takestack", !stack.items.isEmpty { dictate() }
        }
    }

    /// A screen recording becomes a guide: a step where the screen changed, words from what was said.
    private func makeFromRecording(_ item: PhotosPickerItem) async {
        makingFromRecording = true
        defer { makingFromRecording = false }
        guard let file = try? await item.loadTransferable(type: RecordingFile.self) else {
            recordingNote = String(localized: "Quick Shot Guide couldn’t open that recording.")
            return
        }
        let made = await RecordingImport.make(from: file.url, library: library, scale: displayScale)
        guard let id = made.guideID else {
            recordingNote = String(localized: "No steps found in that recording.")
            return
        }
        selection = id
        recordingNote = made.heardWords
            ? String(localized: "Made \(made.steps) steps from your recording. To circle what you tapped, tap Edit Steps, then tap that spot on each picture.")
            : String(localized: "Made \(made.steps) steps. The recording had no speech, so say each step now. Tap a spot on a picture to circle it.")
    }

    /// Start a Stack asks for Photos the first time it is tapped, then starts collecting from now.
    private func startStack() {
        Task {
            if stack.access == .unknown { await stack.requestAccess() }
            withAnimation(.smooth) { stack.start() }
        }
    }

    private func delete(_ id: UUID) {
        if selection == id { close() }
        library.delete(id)
    }
}

/// A guide: its first screenshot, title, and how far along it is.
struct GuideRow: View {
    @Environment(MobileLibrary.self) private var library
    let guide: Guide
    @State private var thumb: CGImage?

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(white: 0.16))
                if let thumb { Image(decorative: thumb, scale: 1).resizable().scaledToFill() }
            }
            .frame(width: 52, height: 68)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            // Still being made (steps waiting for words): a dashed edge, so it reads as a draft, not a guide.
            .overlay {
                if unfinished {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.orange, style: StrokeStyle(lineWidth: 2, dash: [5, 4]))
                }
            }
            VStack(alignment: .leading, spacing: 3) {
                if unfinished {
                    Text("Unfinished").font(.caption.weight(.semibold)).foregroundStyle(.orange)
                }
                Text(guide.displayTitle).font(.body.weight(.semibold)).lineLimit(2)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
        .task(id: guide.steps.first?.imageFile) {
            guard let step = guide.steps.first else { return }
            let url = library.store.imageURL(guide, step)
            thumb = await Task.detached {
                ImageProcessing.load(url: url).map { ImageProcessing.downsample($0, toFit: CGSize(width: 192, height: 256)) }
            }.value
        }
    }

    private var unfinished: Bool { guide.steps.contains { $0.caption(guide.captionMode).isEmpty } }

    private var detail: String {
        let waiting = guide.steps.filter { $0.caption(guide.captionMode).isEmpty }.count
        let steps = guide.steps.count == 1 ? String(localized: "1 step") : String(localized: "\(guide.steps.count) steps")
        let review = ""   // No homework label in the list (Nov 29); a step's own note says what's wrong, if anything.
        let tags = (guide.tags ?? []).isEmpty ? "" : " · " + (guide.tags ?? []).joined(separator: ", ")
        return (waiting > 0 ? String(localized: "\(steps) · \(waiting) to say") : "\(steps) · \(guide.updatedAt.formatted(date: .abbreviated, time: .omitted))") + review + tags
    }
}

/// First run: the whole app in three lines.
struct HowItWorks: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HowRow(symbol: "square.stack.3d.up", title: "Start a stack", detail: "Then leave Quick Shot Guide and do the task.")
            HowRow(symbol: "camera", title: "Screenshot each step", detail: "Side button and volume up, as usual.")
            HowRow(symbol: "mic", title: "Come back and say each one", detail: "Quick Shot Guide writes the guide. Send it as a PDF.")
        }
        .padding(22)
        .frame(maxWidth: 520, alignment: .leading)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity)
    }
}

struct HowRow: View {
    let symbol: String
    let title: LocalizedStringKey
    let detail: LocalizedStringKey

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: symbol)
                .font(.title2)
                .frame(width: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }
}


/// Picks a screen recording from Photos (the system picker: no Photos permission needed for this).
struct RecordingPickerButton: View {
    @Binding var pick: PhotosPickerItem?
    let busy: Bool
    var body: some View {
        PhotosPicker(selection: $pick, matching: .screenRecordings) {
            if busy { ProgressView() } else { Label("Guide from a Screen Recording", systemImage: "record.circle") }
        }
        .tint(.white)
        .disabled(busy)
    }
}
