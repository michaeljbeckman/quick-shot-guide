import SwiftUI
import AVFAudio
import QuickShotGuideKit

/// One screenshot at a time: say what to do, tap Next. Everything that is tapped sits in the bottom third
/// of the screen, so the whole walk can be done with one thumb. Listening starts by itself on each step.
struct WalkView: View {
    let guideID: UUID
    let done: () -> Void
    let close: () -> Void
    @Environment(MobileLibrary.self) private var library
    @State private var dictation = DictationService()
    @State private var index = 0
    @State private var text = ""
    @State private var before = ""       // what was in the box when this stretch of listening began
    @State private var original = ""
    @State private var image: CGImage?
    @State private var ready = false
    @State private var filming = false   // `-demo film`: words are arriving by themselves
    @State private var filmLevel = 0.0
    @FocusState private var typing: Bool
    // Marks: the tool and colour are remembered, and are what spoken markup and "mark what I name" use.
    @AppStorage("markTool") private var markToolRaw = MarkTool.box.rawValue
    @AppStorage("markColorHex") private var markColorHex = ""
    @AppStorage("autoMarkOn") private var autoMarkOn = true
    @AppStorage("spokenMarkup") private var spokenMarkup = true
    @State private var marks: [Mark] = []
    @State private var blurs: [CGRect] = []
    @State private var reading: Task<ShotText, Never>?   // this shot's words and buttons, read on the device
    @State private var shotText = ShotText.empty
    @State private var markNote: String?
    /// Where the screenshot was last tapped: what "this", "that" and "here" mean, and the label for a
    /// "Tap <label>" caption when nothing is said.
    @State private var lastTap: CGPoint?
    /// Undo and keep-as-words choices on what was understood, and Markup Only, for this walk.
    @State private var edits = SpokenEdits()
    @Environment(\.horizontalSizeClass) private var sizeClass

    private var guide: Guide? { library.guide(guideID) }
    private var count: Int { guide?.steps.count ?? 0 }
    private var isLast: Bool { index >= count - 1 }
    private var tool: MarkTool { MarkTool(rawValue: markToolRaw) ?? .box }
    private var preferences: MarkPreferences {
        MarkPreferences(auto: autoMarkOn ? tool.auto : .off, colorHex: markColorHex, spoken: spokenMarkup)
    }

    var body: some View {
        GeometryReader { geo in
            // A wide iPad: every step down the left, so any one is a tap away.
            let column: CGFloat = geo.size.width >= 700 ? 260 : 0
            HStack(spacing: 0) {
                if column > 0, let guide {
                    StepColumn(guide: guide, current: index) { i in Task { await jump(to: i) } }
                        .frame(width: column)
                }
                VStack(spacing: 0) {
                    shot
                    controls
                }
                .frame(width: geo.size.width - column)
            }
        }
        .background(Color.black)
        .navigationTitle(count > 0 ? String(localized: "Step \(index + 1) of \(count)") : "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Done") { Task { await finish() } }.fontWeight(.semibold)
            }
            // A stray screenshot in the stack: take it out without leaving the walk.
            ToolbarItem(placement: .topBarTrailing) {
                Button("Remove This Shot", systemImage: "trash") { Task { await removeShot() } }
            }
        }
        .onChange(of: dictation.transcript) { _, heard in
            text = DictationService.join(before, heard)
        }
        .task {
            guard !ready, let guide else { return }
            ready = true
            index = Demo.mode == "marks" ? min(Demo.step, max(0, guide.steps.count - 1))
                : guide.steps.firstIndex { $0.caption(guide.captionMode).isEmpty } ?? 0
            show()
        }
        .onDisappear { Task { await dictation.cancel() } }
    }

    private var shot: some View {
        ZStack {
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .scaledToFit()
                    .overlay {
                        GeometryReader { geo in
                            MarkLayer(marks: marks + live.marks, blurs: blurs + live.blurs)
                                .contentShape(Rectangle())
                                // A tap on a button or a line of text marks it; a tap on a mark takes it off.
                                .gesture(SpatialTapGesture().onEnded { tap in
                                    typing = false
                                    touched(CGPoint(x: tap.location.x / max(geo.size.width, 1), y: tap.location.y / max(geo.size.height, 1)))
                                })
                                // Dragging a mark moves it.
                                .simultaneousGesture(DragGesture(minimumDistance: 8).onChanged { drag in
                                    moveMark(drag, in: geo.size, done: false)
                                }.onEnded { drag in
                                    moveMark(drag, in: geo.size, done: true)
                                })
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .padding(16)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onTapGesture { typing = false }
        // A swipe moves between shots, the way Photos does.
        .gesture(DragGesture(minimumDistance: 40).onEnded { drag in
            // A drag that moved a mark is not a swipe to the next shot.
            if let moved = markMovedAt, Date().timeIntervalSince(moved) < 0.5 { return }
            guard dragging == nil, abs(drag.translation.width) > abs(drag.translation.height) else { return }
            Task { drag.translation.width < 0 ? await next() : await back() }
        })
    }

    private var controls: some View {
        VStack(spacing: 14) {
            markBar
            if dictation.isListening && !typing && !text.isEmpty {
                understood
            }
            TextField("Say what to do here", text: $text, axis: .vertical)
                .lineLimit(1...4)
                .font(.title3)
                .focused($typing)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            if let note = statusNote {
                Text(note).font(.footnote).foregroundStyle(.secondary)
            }
            HStack {
                Button { Task { await back() } } label: {
                    Image(systemName: "chevron.left").font(.title2.weight(.semibold)).frame(width: 44, height: 44)
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .disabled(index == 0)
                .accessibilityLabel("Previous step")
                Spacer()
                MicButton(listening: dictation.isListening || filming, level: filming ? filmLevel : dictation.level) {
                    Task { dictation.isListening ? await pause() : await listen() }
                }
                Spacer()
                Button { Task { await next() } } label: {
                    Text(isLast ? "Done" : "Next").font(.headline).foregroundStyle(.black).frame(width: 60, height: 44)
                }
                .buttonStyle(.glassProminent)
                .buttonBorderShape(.capsule)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .padding(.bottom, 10)
        .frame(maxWidth: 640)
        .frame(maxWidth: .infinity)
    }

    /// The mark a tap makes and its colour, kept small and out of the way above the caption.
    private var markBar: some View {
        HStack(spacing: 10) {
            Menu {
                Picker("Mark", selection: $markToolRaw) {
                    ForEach(MarkTool.allCases, id: \.rawValue) { t in Label(t.title, systemImage: t.symbol).tag(t.rawValue) }
                }
                Toggle("Mark What I Name", isOn: $autoMarkOn)
                Toggle("Follow Spoken Markup", isOn: $spokenMarkup)
            } label: {
                Label(tool.title, systemImage: tool.symbol)
                    // With marks on the shot the bar is full: the tool shows as its symbol so nothing is cut short.
                    .labelStyle(marks.isEmpty && blurs.isEmpty ? AnyLabelStyle(.titleAndIcon) : AnyLabelStyle(.iconOnly))
                    .font(.subheadline.weight(.semibold)).padding(.horizontal, 4).frame(height: 30)
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.capsule)
            .accessibilityLabel("Mark tool: \(tool.title)")
            Menu {
                Picker("Colour", selection: $markColorHex) {
                    ForEach(MarkInk.choices, id: \.hex) { c in Text(c.name).tag(c.hex) }
                }
            } label: {
                Circle().fill(MarkInk.color(markColorHex)).frame(width: 16, height: 16)
                    .overlay(Circle().stroke(.white.opacity(0.5), lineWidth: 1)).frame(width: 30, height: 30)
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .accessibilityLabel("Mark colour: \(MarkInk.name(markColorHex))")
            Toggle(isOn: $edits.markupOnly) { Image(systemName: "pencil.tip.crop.circle") }
                .toggleStyle(.button)
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .accessibilityLabel("Markup Only")
                .accessibilityHint("What you say only marks the screenshot")
            Spacer()
            if !marks.isEmpty || !blurs.isEmpty {
                marksMenu.fixedSize()
                Button("Clear Marks") { clearMarks() }
                    .font(.subheadline)
                    .lineLimit(1)
                    .fixedSize()
                    .buttonStyle(.glass)
                    .buttonBorderShape(.capsule)
            }
        }
    }

    /// What is being said, as Quick Shot Guide understands it so far: marks on the shot right away, and the words.
    private var live: SpokenResult {
        guard dictation.isListening, !text.isEmpty else { return .empty }
        return SpokenPipeline.process(text, text: shotText, preferences: preferences, focus: lastTap, hasClick: !marks.isEmpty,
                                      nextNumber: (guide?.steps.indices.contains(index) == true ? guide!.steps[index].nextMarkNumber : 1),
                                      actVerb: "Tap", markupOnly: edits.markupOnly, asWords: edits.asWords, dropped: edits.dropped)
    }

    /// While listening: the understood step instead of the raw words, and each thing understood, which can be
    /// undone or kept as words.
    private var understood: some View {
        let r = live
        return VStack(alignment: .leading, spacing: 6) {
            if edits.markupOnly { Text("Markup Only").font(.caption.weight(.semibold)).foregroundStyle(.orange) }
            if !r.caption.isEmpty { Text(r.caption).font(.title3) }
            ForEach(r.understood.filter { $0.kind != .undo && $0.kind != .ignored }) { u in
                Menu {
                    Button("Undo") { edits.dropped.insert(u.source) }
                    Button("Keep as Words") { edits.asWords.insert(u.source) }
                } label: {
                    Text(MobileUnderstood.label(u)).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            if let line = r.feedback { Text(line).font(.footnote).foregroundStyle(.tertiary) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
    }

    /// Every mark and blur on this shot, as a list: recolour or delete one without hunting for it on the picture.
    private var marksMenu: some View {
        Menu {
            ForEach(marks) { m in
                Menu(MarkList.describe(m, text: shotText).line) {
                    Picker("Colour", selection: Binding(get: { m.color ?? "" }, set: { recolour(m.id, $0) })) {
                        ForEach(MarkInk.choices, id: \.hex) { c in Text(c.name).tag(c.hex) }
                    }
                    Button("Delete", role: .destructive) { deleteMark(m.id) }
                }
            }
            ForEach(blurs.indices, id: \.self) { i in
                Menu(MarkList.describeBlur(blurs[i]).line) {
                    Button("Delete", role: .destructive) { deleteBlur(i) }
                }
            }
        } label: {
            Label("Marks", systemImage: "list.bullet").font(.subheadline.weight(.semibold)).padding(.horizontal, 4).frame(height: 30)
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.capsule)
        .accessibilityLabel("Marks on this shot")
    }

    private func recolour(_ id: UUID, _ hex: String) {
        guard var guide, guide.steps.indices.contains(index), let j = guide.steps[index].marks.firstIndex(where: { $0.id == id }) else { return }
        guide.steps[index].marks[j].color = hex.isEmpty ? nil : hex
        library.save(guide)
        marks = guide.steps[index].marks
    }

    private func deleteMark(_ id: UUID) {
        guard var guide, guide.steps.indices.contains(index) else { return }
        guide.steps[index].marks.removeAll { $0.id == id }
        library.save(guide)
        marks = guide.steps[index].marks
    }

    private func deleteBlur(_ i: Int) {
        guard var guide, guide.steps.indices.contains(index), guide.steps[index].blurs.indices.contains(i) else { return }
        guide.steps[index].blurs.remove(at: i)
        library.save(guide)
        blurs = guide.steps[index].blurs
    }

    /// The mark being dragged, and where it was when the drag began.
    @State private var dragging: (id: UUID, from: Mark)?
    @State private var markMovedAt: Date?

    private func moveMark(_ drag: DragGesture.Value, in size: CGSize, done: Bool) {
        guard size.width > 0, size.height > 0 else { return }
        if dragging == nil {
            let start = CGPoint(x: drag.startLocation.x / size.width, y: drag.startLocation.y / size.height)
            guard let hit = marks.last(where: { MarkLayer.contains($0, start) }) else { return }
            dragging = (hit.id, hit)
        }
        guard let (id, from) = dragging, let j = marks.firstIndex(where: { $0.id == id }) else { return }
        marks[j] = from.offset(dx: drag.translation.width / size.width, dy: drag.translation.height / size.height)
        if done {
            dragging = nil
            markMovedAt = Date()
            guard var guide, guide.steps.indices.contains(index) else { return }
            guide.steps[index].marks = marks
            library.save(guide)
        }
    }

    private var statusNote: String? {
        if let markNote { return markNote }
        if filming {
            return isLast ? String(localized: "Listening. Say the step, then tap Done.") : String(localized: "Listening. Say the step, then tap Next.")
        }
        return switch dictation.status {
        case .preparing: String(localized: "Getting dictation ready…")
        case .unavailable(let why): why
        case .listening: isLast ? String(localized: "Listening. Say the step, then tap Done.") : String(localized: "Listening. Say the step, then tap Next.")
        default: text.isEmpty ? String(localized: "Tap the microphone and say the step, or type it.") : nil
        }
    }

    // MARK: The loop

    private func show() {
        guard let guide, guide.steps.indices.contains(index) else { return }
        let step = guide.steps[index]
        original = step.caption(guide.captionMode)
        text = original
        image = library.image(guide, step)
        marks = step.marks
        blurs = step.blurs
        markNote = nil
        lastTap = nil
        shotText = .empty
        reading = nil
        if let image {
            // Read once per shot: taps and spoken markup both use it.
            let read = Task { await ShotTextReader.read(image) }
            reading = read
            let here = index
            Task {
                let found = await read.value
                guard index == here else { return }
                shotText = found
                if Demo.mode == "marks", original.isEmpty {
                    text = Demo.markWords(here)
                    await keep()
                }
            }
        }
        // Listening starts by itself on a step with no words; one that already has them waits for the mic button.
        if original.isEmpty, Demo.mode == nil { Task { await listen() } }
        if Demo.film, original.isEmpty { Task { await filmStep() } }
    }

    /// `-demo film`: the words arrive as if spoken, then the walk moves on by itself.
    private func filmStep() async {
        let here = index
        let words = Demo.filmWords(here).split(separator: " ")
        // The first step waits longer: the recorder is still catching up with the slide into this screen.
        try? await Task.sleep(for: .milliseconds(here == 0 ? 2600 : 600))
        guard index == here, !words.isEmpty else { return }
        filming = true
        for n in 1...words.count {
            text = words.prefix(n).joined(separator: " ")
            filmLevel = Double.random(in: 0.25...1)
            try? await Task.sleep(for: .milliseconds(90))
        }
        filming = false
        try? await Task.sleep(for: .milliseconds(500))
        guard index == here else { return }
        await next()
    }

    private func listen() async {
        typing = false
        before = text
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.record, mode: .measurement, options: .duckOthers)
        try? session.setActive(true)
        await dictation.start(locale: .current)
    }

    private func pause() async {
        text = DictationService.join(before, await dictation.stop())
    }

    /// Keeps what was said on this shot. Markup said out loud is drawn and taken out of the words; the words
    /// are saved as spoken straight away and tidied afterwards. Returns whether marks were drawn, and whether
    /// something asked for was not found.
    @discardableResult
    private func keep() async -> (drew: Bool, missed: Bool) {
        if dictation.isListening { await pause() } else { await dictation.cancel() }
        let markupOnly = edits.markupOnly
        var said = SpokenCommand.parse(edits.apply(to: text)).rest.trimmingCharacters(in: .whitespacesAndNewlines)
        // Nothing said, but something on the shot was tapped: the step says what to tap ("Tap Save").
        if said.isEmpty, original.isEmpty, let lastTap, let reading {
            let here = index
            let read = await reading.value
            guard index == here else { return (false, false) }
            if let hit = ClickCaption.hit(at: lastTap, in: read) { said = "Tap \(hit.label)" }
        }
        guard said != original, var guide, guide.steps.indices.contains(index) else { return (false, false) }
        // "Tip …", "warning …", "add a bullet …", "title this …": notes under the step, never the caption.
        let notes = SpokenCommand.notes(said)
        if let title = notes.title, !title.isEmpty { guide.title = title }
        if !notes.isEmpty { said = notes.rest }
        var caption = said
        var drew = false, missed = false
        let prefs = preferences
        let hadMarks = !guide.steps[index].marks.isEmpty
        let asked = prefs.spoken && SpokenMarkup.asksForMarkup(said)
        if !said.isEmpty, asked || (prefs.auto != .off && !hadMarks), let reading {
            let here = index
            let read = await reading.value
            guard index == here else { return (false, false) }
            let plan = SpokenMarkup.plan(spoken: said, text: read, preferences: prefs,
                                         nextNumber: guide.steps[index].nextMarkNumber, hasClick: hadMarks,
                                         focus: lastTap, actVerb: "Tap")
            caption = plan.caption
            guide.steps[index].marks += plan.marks.map(\.clamped)
            guide.steps[index].blurs += plan.blurs
            drew = !plan.isEmpty
            missed = !plan.missed.isEmpty
            marks = guide.steps[index].marks
            blurs = guide.steps[index].blurs
            markNote = missed ? String(localized: "Couldn’t find \(plan.missed.joined(separator: ", ")) here. Tap it on the screenshot to mark it.") : nil
        }
        // Markup Only: what was said marked the shot; it is not the step's words.
        if markupOnly { caption = "" }
        guide.steps[index].spoken = caption
        guide.steps[index].short = caption.isEmpty && !notes.blocks.isEmpty ? "" : nil
        guide.steps[index].full = notes.blocks.isEmpty ? nil : StepText.adding(notes.blocks, to: caption)
        guide.steps[index].edited = nil
        library.save(guide)
        text = caption
        original = caption
        let stepID = guide.steps[index].id, library = library, guideID = guideID
        Task {
            guard !caption.isEmpty else { return }
            let tidy = await CaptionCleaner.clean(caption, useModel: true)
            guard var g = library.guide(guideID), let i = g.steps.firstIndex(where: { $0.id == stepID }),
                  g.steps[i].spoken == caption else { return }
            g.steps[i].short = tidy.short
            g.steps[i].full = StepText.adding(notes.blocks, to: tidy.full)
            library.save(g)
        }
        return (drew, missed)
    }

    /// A tap on the screenshot: on a mark, it comes off; on a button or a line of text, it is marked.
    private func touched(_ unit: CGPoint) {
        guard var guide, guide.steps.indices.contains(index) else { return }
        markNote = nil
        lastTap = unit
        if let hit = marks.last(where: { MarkLayer.contains($0, unit) }) {
            guide.steps[index].marks.removeAll { $0.id == hit.id }
        } else {
            let found = SnapGeometry.hit(unit, in: shotText.targets).map { TargetFinder.control(around: $0, in: shotText.controls) ?? $0 }
            let number = guide.steps[index].nextMarkNumber
            let hex = markColorHex.isEmpty ? nil : markColorHex
            if let found {
                guide.steps[index].marks.append(SpokenMarkup.mark(tool.kind, on: found, color: markColorHex, number: number, avoiding: shotText.lines.map(\.box), aspect: shotText.aspect).clamped)
            } else if tool == .click || tool == .number {
                guide.steps[index].marks.append(Mark(kind: tool.kind, start: unit, number: tool == .number ? number : nil, color: hex).clamped)
            } else {
                markNote = String(localized: "Tap a button or a line of text to mark it.")
                return
            }
        }
        library.save(guide)
        marks = guide.steps[index].marks
    }

    private func clearMarks() {
        guard var guide, guide.steps.indices.contains(index) else { return }
        guide.steps[index].marks.removeAll()
        guide.steps[index].blurs.removeAll()
        library.save(guide)
        marks = []
        blurs = []
        markNote = nil
    }

    private func next() async {
        let here = index
        let result = await keep()
        // Something asked for wasn't found: stay, so it can be tapped instead. Next again moves on.
        if result.missed { return }
        // Let the marks be seen before the next shot slides in.
        if result.drew { try? await Task.sleep(for: .milliseconds(650)) }
        guard index == here else { return }
        if isLast { await finish(kept: true) } else { index += 1; show() }
    }

    private func removeShot() async {
        await dictation.cancel()
        guard var guide, guide.steps.indices.contains(index) else { return }
        let step = guide.steps.remove(at: index)
        library.store.removeImage(named: step.imageFile, guideID: guide.id)
        if guide.steps.isEmpty {
            library.delete(guide.id)
            close()
            return
        }
        library.save(guide)
        index = min(index, guide.steps.count - 1)
        show()
    }

    private func jump(to i: Int) async {
        guard i != index else { return }
        await keep()
        index = i
        show()
    }

    private func back() async {
        guard index > 0 else { return }
        await keep()
        index -= 1
        show()
    }

    private func finish(kept: Bool = false) async {
        if !kept { await keep() }
        if Demo.film, var g = guide { g.title = Demo.filmTitle; library.save(g) }
        if let guide, guide.title.isEmpty {
            let library = library, guideID = guideID
            let captions = guide.steps.map { $0.caption(.short) }
            Task {
                let title = await CaptionCleaner.title(for: captions, spoken: guide.steps.map(\.spoken), useModel: true)
                guard var g = library.guide(guideID), g.title.isEmpty, title != CaptionRules.untitled else { return }
                g.title = title
                library.save(g)
            }
        }
        done()
    }
}

/// The microphone: the biggest thing on the screen, in the middle of the bottom row.
struct MicButton: View {
    let listening: Bool
    let level: Double
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .stroke(.white.opacity(listening ? 0.35 : 0), lineWidth: 3)
                    .frame(width: 76 + 22 * level, height: 76 + 22 * level)
                Circle()
                    .fill(listening ? Color.white : Color.clear)
                    .frame(width: 76, height: 76)
                    .glassEffect(.regular.interactive(), in: Circle())
                Image(systemName: listening ? "mic.fill" : "mic")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(listening ? .black : .white)
            }
            .frame(width: 100, height: 100)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(listening ? "Stop listening" : "Start listening")
    }
}

/// iPad: the guide's steps as a column of small shots, each with its words or a note that it still needs them.
struct StepColumn: View {
    let guide: Guide
    let current: Int
    let choose: (Int) -> Void

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(guide.steps.indices, id: \.self) { i in
                        Button { choose(i) } label: { row(i) }
                            .buttonStyle(.plain)
                            .id(i)
                    }
                }
                .padding(12)
            }
            .onChange(of: current) { _, i in withAnimation { reader.scrollTo(i, anchor: .center) } }
        }
    }

    private func row(_ i: Int) -> some View {
        let words = guide.steps[i].caption(guide.captionMode)
        return HStack(alignment: .top, spacing: 10) {
            Text("\(i + 1)")
                .font(.subheadline.weight(.bold).monospacedDigit())
                .frame(width: 22, alignment: .trailing)
                .foregroundStyle(i == current ? .white : .secondary)
            VStack(alignment: .leading, spacing: 6) {
                StepThumb(guide: guide, step: guide.steps[i])
                    .frame(height: 96)
                Text(words.isEmpty ? String(localized: "Not said yet") : words)
                    .font(.footnote)
                    .foregroundStyle(words.isEmpty ? .tertiary : .secondary)
                    .lineLimit(2)
            }
        }
        .padding(8)
        .glassEffect(i == current ? .regular : .identity, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// A small copy of a step's shot, read off the main thread.
struct StepThumb: View {
    @Environment(MobileLibrary.self) private var library
    let guide: Guide
    let step: Step
    @State private var image: CGImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6).fill(Color(white: 0.14))
            if let image { Image(decorative: image, scale: 1).resizable().scaledToFit() }
        }
        .frame(maxWidth: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .task(id: step.imageFile) {
            let url = library.store.imageURL(guide, step)
            image = await Task.detached {
                ImageProcessing.load(url: url).map { ImageProcessing.downsample($0, toFit: CGSize(width: 400, height: 300)) }
            }.value
        }
    }
}


enum MobileUnderstood {
    static func label(_ u: Understood) -> String {
        switch u.kind {
        case .bullet: "• " + u.text
        case .tip: "Tip: " + u.text
        case .warning: "Warning: " + u.text
        case .title: "Title: " + u.text
        case .tag: "Tag: " + u.text
        case .mark, .blur: u.text
        case .undo, .ignored: ""
        }
    }
}


/// Picks a label style at run time.
struct AnyLabelStyle: LabelStyle {
    private let make: (Configuration) -> AnyView
    init<S: LabelStyle>(_ style: S) { make = { AnyView(Label($0).labelStyle(style)) } }
    func makeBody(configuration: Configuration) -> some View { make(configuration) }
}
