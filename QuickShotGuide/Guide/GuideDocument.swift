import AppKit
import Observation
import QuickShotGuideKit

extension Notification.Name {
    static let guidesChanged = Notification.Name("QuickShotGuidesChanged")
}

/// One open guide: the model, its screenshots, saving and undo.
/// Every change is saved at once (no Save dialog).
@Observable
final class GuideDocument {
    let store: GuideStore
    private(set) var guide: Guide
    var selectedStepID: UUID?
    /// Steps waiting for caption cleanup.
    var cleanupPending: Set<UUID> = []
    @ObservationIgnored weak var undoManager: UndoManager?
    @ObservationIgnored private var imageCache: [String: CGImage] = [:]
    /// Bumped whenever a screenshot file changes, so the preview redraws.
    var imageVersion = 0
    /// The guide was deleted or discarded. Work still on its way for it (a caption being tidied, a blur
    /// being found) must not write it back to disk.
    @ObservationIgnored var isDeleted = false

    init(guide: Guide, store: GuideStore) {
        self.guide = guide
        self.store = store
    }

    var id: UUID { guide.id }

    var selectedIndex: Int? {
        guard let id = selectedStepID else { return nil }
        return guide.steps.firstIndex { $0.id == id }
    }

    var selectedStep: Step? { selectedIndex.map { guide.steps[$0] } }

    // MARK: Images

    func image(for step: Step) -> CGImage? {
        if let cached = imageCache[step.imageFile] { return cached }
        guard let img = ImageProcessing.load(url: store.imageURL(guide, step)) else { return nil }
        imageCache[step.imageFile] = img
        return img
    }

    func imageURL(for step: Step) -> URL { store.imageURL(guide, step) }

    /// Keeps a screenshot that was only just taken under its file name, so the step can be shown and
    /// exported while its PNG is still being written.
    func hold(_ image: CGImage, as file: String) {
        imageCache[file] = image
    }

    /// The PNG is on disk: let go of the copy in memory (a long guide of Retina screenshots is a lot to keep).
    func release(_ file: String) {
        imageCache[file] = nil
    }

    /// The screenshots by step index, for layout and export.
    func imagesByIndex() -> [Int: CGImage] {
        var out: [Int: CGImage] = [:]
        for (i, s) in guide.steps.enumerated() { if let img = image(for: s) { out[i] = img } }
        return out
    }

    // MARK: Changing the guide

    /// Applies a change, saves it and registers undo. `actionName` nil means not undoable
    /// (background work such as caption cleanup).
    func change(_ actionName: String?, _ body: (inout Guide) -> Void) {
        var new = guide
        body(&new)
        guard new != guide else { return }
        Self.redactSecrets(&new, comparedTo: guide)
        set(new, actionName: actionName)
    }

    /// An access key, card number, SSN or IBAN never stays in a step's words, whether said aloud, typed or written
    /// by the model (build 43 stress test: a key said while recording reached the caption and the PDF). Only the
    /// steps that changed are looked at.
    static func redactSecrets(_ g: inout Guide, comparedTo old: Guide) {
        let before = Dictionary(old.steps.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for i in g.steps.indices {
            let s = g.steps[i]
            if let o = before[s.id], o.short == s.short, o.full == s.full, o.spoken == s.spoken, o.edited == s.edited { continue }
            g.steps[i].short = s.short.map(SensitiveText.redacted)
            g.steps[i].full = s.full.map(SensitiveText.redacted)
            g.steps[i].spoken = SensitiveText.redacted(s.spoken)
            g.steps[i].edited = s.edited.map(SensitiveText.redacted)
        }
        if g.title != old.title { g.title = SensitiveText.redacted(g.title) }
    }

    private func set(_ new: Guide, actionName: String?) {
        let old = guide
        guide = new
        guide.updatedAt = .now
        if let actionName, let undoManager {
            undoManager.registerUndo(withTarget: self) { doc in
                doc.set(old, actionName: actionName)
            }
            undoManager.setActionName(actionName)
        }
        if let id = selectedStepID, !guide.steps.contains(where: { $0.id == id }) {
            selectedStepID = nil
        }
        save()
    }

    /// Saves now. On failure (disk full, for example) shows the standard alert; nothing in memory is lost.
    func save() {
        guard !isDeleted else { return }
        do {
            try store.save(guide)
            NotificationCenter.default.post(name: .guidesChanged, object: guide.id)
            AppModel.shared?.autoSaver?.guideChanged(self)
            AppModel.shared?.agentLink?.guideChanged(self)
        } catch {
            let alert = NSAlert(error: error)
            alert.messageText = String(localized: "Quick Shot Guide couldn’t save “\(guide.displayTitle)”")
            alert.informativeText = String(localized: "Your changes are still open. Free some space on this Mac, then make any change to save again.")
            alert.runModal()
        }
    }

    func index(of stepID: UUID) -> Int? {
        guide.steps.firstIndex { $0.id == stepID }
    }

    // MARK: Named edits (each one undoable)

    /// "Tag this …", or tags typed in the guide window.
    func addTags(_ tags: [String]) {
        let new = Tags.adding(tags, to: guide.tags)
        guard new != (guide.tags ?? []) else { return }
        change(String(localized: "Add Tag")) { $0.tags = new }
    }

    func removeTag(_ tag: String) {
        change(String(localized: "Remove Tag")) { $0.tags = ($0.tags ?? []).filter { $0 != tag } }
    }

    /// Marks a step as out of date (a check or an agent found it), or clears that with nil.
    func setReview(_ review: StepReview?, for stepID: UUID) {
        guard let i = index(of: stepID), guide.steps[i].review != review else { return }
        change(review == nil ? String(localized: "Mark as Reviewed") : nil) { $0.steps[i].review = review }
    }

    /// Guides this one points to on purpose (the Related section's "+").
    func setLinks(_ ids: [UUID]) {
        change(String(localized: "Related Guides")) { $0.links = ids.isEmpty ? nil : ids }
    }

    /// A misread name put right in a step's words (not undoable: it happens while recording).
    func replaceText(_ old: String, with new: String, in stepID: UUID) {
        guard let i = index(of: stepID), old != new else { return }
        change(nil) { g in
            g.steps[i].spoken = g.steps[i].spoken.replacingOccurrences(of: old, with: new)
            g.steps[i].short = g.steps[i].short?.replacingOccurrences(of: old, with: new)
            g.steps[i].full = g.steps[i].full?.replacingOccurrences(of: old, with: new)
        }
    }

    /// A step Record leaves out: kept aside with the step it folded into, never lost.
    func skipStep(_ stepID: UUID, before: UUID?) {
        guard let i = index(of: stepID) else { return }
        change(nil) { g in
            let step = g.steps.remove(at: i)
            g.skipped = (g.skipped ?? []) + [SkippedStep(step: step, before: before)]
        }
    }

    /// "Show Skipped Clicks": every left-out step back in its place.
    func restoreSkipped() {
        guard let skipped = guide.skipped, !skipped.isEmpty else { return }
        change(String(localized: "Show Skipped Clicks")) { g in
            for s in skipped {
                let at = s.before.flatMap { b in g.steps.firstIndex { $0.id == b } } ?? g.steps.count
                g.steps.insert(s.step, at: at)
            }
            g.skipped = nil
        }
    }

    /// A step's framing (Record sets it; not undoable on its own).
    func setFraming(_ framing: CGRect?, for stepID: UUID) {
        guard let i = index(of: stepID) else { return }
        change(nil) { $0.steps[i].framing = framing }
    }

    /// Show or hide the click circle on a step's picture.
    func setClickHidden(_ hidden: Bool, for stepID: UUID, undoable: Bool = true) {
        guard let i = index(of: stepID) else { return }
        change(undoable ? (hidden ? String(localized: "Hide Click Circle") : String(localized: "Show Click Circle")) : nil) {
            $0.steps[i].clickHidden = hidden ? true : nil
        }
    }

    /// Show More (the whole capture) or Show Less (the framing) for a framed step.
    func setShowsWhole(_ whole: Bool, for stepID: UUID) {
        guard let i = index(of: stepID), guide.steps[i].framing != nil else { return }
        change(whole ? String(localized: "Show More") : String(localized: "Show Less")) { $0.steps[i].framingOff = whole ? true : nil }
    }

    func setTitle(_ title: String) {
        change(String(localized: "Rename")) { $0.title = title }
    }

    func setCaption(_ text: String, for stepID: UUID) {
        guard let i = index(of: stepID) else { return }
        let current = guide.steps[i].caption(guide.captionMode)
        guard text != current else { return }
        change(String(localized: "Edit Caption")) { $0.steps[i].edited = text }
    }

    func useWhatISaid(_ stepID: UUID) {
        guard let i = index(of: stepID) else { return }
        change(String(localized: "Use What I Said")) { $0.steps[i].edited = $0.steps[i].spoken }
    }

    func clearEdited(_ stepID: UUID) {
        guard let i = index(of: stepID) else { return }
        change(String(localized: "Clean Up Caption")) { $0.steps[i].edited = nil }
    }

    func setSpoken(_ spoken: String, for stepID: UUID, undoable: Bool) {
        guard let i = index(of: stepID) else { return }
        change(undoable ? String(localized: "Dictate Caption Again") : nil) {
            $0.steps[i].spoken = spoken.replacingOccurrences(of: "\u{2060}", with: "")   // the keep-as-words marker
            $0.steps[i].edited = nil
            $0.steps[i].short = nil
            $0.steps[i].full = nil
        }
    }

    /// Caption cleanup results arrive in the background and aren't an undo step.
    func applyCleanup(_ stepID: UUID, short: String, full: String) {
        cleanupPending.remove(stepID)
        guard let i = index(of: stepID) else { return }
        change(nil) {
            $0.steps[i].short = short
            $0.steps[i].full = full
        }
    }

    func appendStep(_ step: Step) {
        change(String(localized: "Add Step")) { $0.steps.append(step) }
        selectedStepID = step.id
    }

    /// Puts a step back where it was (Undo in the Record strip).
    func insertStep(_ step: Step, at index: Int) {
        change(String(localized: "Add Step")) { $0.steps.insert(step, at: min(max(index, 0), $0.steps.count)) }
    }

    func removeStep(_ stepID: UUID, undoable: Bool = true) {
        guard let i = index(of: stepID) else { return }
        change(undoable ? String(localized: "Delete Step") : nil) { $0.steps.remove(at: i) }
    }

    func deleteSelectedStep() {
        guard let i = selectedIndex else { return }
        let next = guide.steps.indices.contains(i + 1) ? guide.steps[i + 1].id : (i > 0 ? guide.steps[i - 1].id : nil)
        removeStep(guide.steps[i].id)
        selectedStepID = next
    }

    func moveSteps(from source: IndexSet, to destination: Int) {
        change(String(localized: "Move Step")) { $0.steps.move(fromOffsets: source, toOffset: destination) }
    }

    func moveSelected(by delta: Int) {
        guard let i = selectedIndex else { return }
        let j = i + delta
        guard guide.steps.indices.contains(j) else { return }
        change(delta < 0 ? String(localized: "Move Up") : String(localized: "Move Down")) { $0.steps.swapAt(i, j) }
    }

    func replaceImage(_ stepID: UUID, file: String, pixelSize: CGSize, scale: CGFloat) {
        guard let i = index(of: stepID) else { return }
        change(String(localized: "Retake Screenshot")) {
            $0.steps[i].imageFile = file
            $0.steps[i].pixelSize = pixelSize
            $0.steps[i].scale = scale
            $0.steps[i].blurs = []
            $0.steps[i].marks = []
        }
        imageVersion += 1
    }

    func addBlur(_ rect: CGRect, to stepID: UUID) {
        guard let i = index(of: stepID) else { return }
        let unit = rect.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        guard !unit.isNull, unit.width > 0.005, unit.height > 0.005 else { return }
        let style = AppModel.shared?.settings.blurStyle
        change(String(localized: "Blur Area")) {
            $0.steps[i].blurs.append(unit)
            if let style { $0.steps[i].blurStyle = style }
        }
    }

    /// Soft blur, pixels or a black bar, for every blur on the step.
    func setBlurStyle(_ style: BlurStyle, for stepID: UUID) {
        guard let i = index(of: stepID) else { return }
        change(String(localized: "Blur Style")) { $0.steps[i].blurStyle = style }
    }

    func removeBlur(at index: Int?, from stepID: UUID) {
        guard let i = self.index(of: stepID), !guide.steps[i].blurs.isEmpty else { return }
        change(String(localized: "Remove Blur")) {
            if let index, $0.steps[i].blurs.indices.contains(index) {
                $0.steps[i].blurs.remove(at: index)
            } else {
                $0.steps[i].blurs.removeAll()
            }
        }
    }

    func addMark(_ mark: Mark, to stepID: UUID) {
        guard let i = index(of: stepID) else { return }
        change(String(localized: "Add Markup")) { $0.steps[i].marks.append(mark.clamped) }
    }

    /// Changes one mark (move, resize, new words). One undo step per call.
    func updateMark(_ id: UUID, in stepID: UUID, actionName: String = String(localized: "Edit Markup"), _ body: (inout Mark) -> Void) {
        guard let i = index(of: stepID), let j = guide.steps[i].marks.firstIndex(where: { $0.id == id }) else { return }
        change(actionName) { body(&$0.steps[i].marks[j]) }
    }

    /// Removes one mark, or every mark on the step when `id` is nil.
    func removeMark(_ id: UUID?, from stepID: UUID) {
        guard let i = index(of: stepID), !guide.steps[i].marks.isEmpty else { return }
        change(String(localized: "Remove Markup")) {
            if let id { $0.steps[i].marks.removeAll { $0.id == id } } else { $0.steps[i].marks.removeAll() }
        }
    }

    func setStyle(_ id: String) {
        change(String(localized: "Change Style")) { g in
            // Guides from before look and layout were split keep the old meaning: the style is both.
            guard g.layout != nil else { g.styleID = id; return }
            if let layout = GuideLayout.legacy(styleID: id) { g.layout = layout.rawValue } else { g.styleID = id }
        }
    }

    /// One font for the whole guide (title, steps, bullets, notes); nil goes back to the look's own.
    func setFont(_ name: String?) {
        change(String(localized: "Change Font")) { $0.font = name }
    }

    /// What the line under the title shows.
    func setShowsStepCount(_ on: Bool) {
        change(String(localized: "Change Details")) { $0.showsStepCount = on }
    }

    func setShowsDate(_ on: Bool) {
        change(String(localized: "Change Details")) { $0.showsDate = on }
    }

    /// One colour for the guide's step numbers and accents; nil goes back to the look's own.
    func setAccent(_ hex: String?) {
        change(String(localized: "Change Colour")) { $0.accent = hex }
    }

    func setLayout(_ layout: GuideLayout) {
        change(String(localized: "Change Layout")) { g in
            g.layout = layout.rawValue
            if GuideLayout.legacy(styleID: g.styleID) != nil { g.styleID = StyleID.clean }
        }
    }

    /// True when the guide currently shows this style: a look by its colours, an old layout style by its layout.
    func shows(styleID id: String) -> Bool {
        if let layout = GuideLayout.legacy(styleID: id) { return Styles.layout(for: guide) == layout }
        return Styles.lookID(for: guide) == id
    }

    func apply(_ preset: LookPreset) {
        change(String(localized: "Apply Preset")) { g in
            g.styleID = preset.styleID
            g.layout = preset.layout
            g.captionMode = preset.captionMode
        }
    }

    /// The instruction of each step, as Polish reads it.
    var actions: [String] { guide.steps.map { StepText.action($0.caption(.full)) } }

    /// Polish: a new instruction for every step, as one change. Bullets, tips and warnings under a step stay.
    func applyPolish(_ actions: [String]) {
        change(String(localized: "Polish")) { g in
            for i in g.steps.indices where actions.indices.contains(i) {
                let new = actions[i]
                guard !new.isEmpty, new != StepText.action(g.steps[i].caption(.full)) else { continue }
                if let e = g.steps[i].edited, !e.isEmpty {
                    g.steps[i].edited = CaptionCleaner.replacingAction(in: e, with: new)
                } else {
                    if let f = g.steps[i].full, !f.isEmpty { g.steps[i].full = CaptionCleaner.replacingAction(in: f, with: new) }
                    g.steps[i].short = new
                }
            }
        }
    }

    /// The wording of every step, to put back after a Polish.
    struct Wording: Equatable { var short: String?; var full: String?; var edited: String? }
    var wording: [Wording] { guide.steps.map { Wording(short: $0.short, full: $0.full, edited: $0.edited) } }

    func restore(_ wording: [Wording]) {
        change(String(localized: "Undo Polish")) { g in
            for i in g.steps.indices where wording.indices.contains(i) {
                g.steps[i].short = wording[i].short
                g.steps[i].full = wording[i].full
                g.steps[i].edited = wording[i].edited
            }
        }
    }

    func setCaptionMode(_ mode: CaptionMode) {
        change(String(localized: "Change Captions")) { $0.captionMode = mode }
    }

    /// Removes screenshots no step uses any more. Called when the window closes, after undo can no longer need them.
    func removeUnusedImages() {
        store.removeOrphanImages(guide)
    }
}

/// The open guides, shared by the capture loop and the guide windows.
@Observable
final class GuideLibrary {
    let store: GuideStore
    private var open: [UUID: GuideDocument] = [:]
    /// All guides, newest first. Refreshed when any guide changes.
    private(set) var guides: [Guide] = []

    init(store: GuideStore) {
        self.store = store
        refresh()
        NotificationCenter.default.addObserver(forName: .guidesChanged, object: nil, queue: .main) { [weak self] note in
            let id = note.object as? UUID
            MainActor.assumeIsolated {
                if let id { self?.noteChange(id) } else { self?.refresh() }
            }
        }
    }

    /// Rereads every guide from disk. Needed only when guides appear or go away behind the library's back.
    func refresh() {
        guides = store.loadAll()
    }

    /// One guide changed: put its new version in the list, newest first. Nothing else is read from disk,
    /// so a change (a mark, a blur, a word) costs the same with two guides or two hundred.
    private func noteChange(_ id: UUID) {
        guard let guide = open[id]?.guide ?? (try? store.load(id)) else {
            guides.removeAll { $0.id == id }
            return
        }
        var list = guides
        list.removeAll { $0.id == id }
        let at = list.firstIndex { $0.updatedAt <= guide.updatedAt } ?? list.endIndex
        list.insert(guide, at: at)
        guides = list
    }

    var recent: [Guide] { Array(guides.prefix(5)) }

    /// Tags for a guide from the library, open or not.
    func setTags(_ tags: [String], for id: UUID) {
        guard let doc = document(for: id) else { return }
        doc.change(String(localized: "Tags")) { $0.tags = tags.isEmpty ? nil : tags }
    }

    func document(for id: UUID) -> GuideDocument? {
        if let doc = open[id] { return doc }
        guard let guide = try? store.load(id) else { return nil }
        let doc = GuideDocument(guide: guide, store: store)
        open[id] = doc
        return doc
    }

    func create(styleID: String, captionMode: CaptionMode) -> GuideDocument {
        // New guides choose look and layout separately. An old layout style as the default becomes that layout.
        let legacy = GuideLayout.legacy(styleID: styleID)
        var guide = Guide(styleID: legacy == nil ? styleID : StyleID.clean, captionMode: captionMode,
                          layout: (legacy ?? .auto).rawValue)
        // A new guide's page says only what the person asks for: no step count or date until they tick them.
        guide.showsStepCount = false
        guide.showsDate = false
        let doc = GuideDocument(guide: guide, store: store)
        open[doc.id] = doc
        doc.save()
        return doc
    }

    func close(_ id: UUID) {
        open[id] = nil
    }

    func delete(_ id: UUID) {
        open[id]?.isDeleted = true
        open[id] = nil
        try? store.delete(id)
        refresh()
        AppModel.shared?.agentLink?.guideRemoved(id)
    }

    func duplicate(_ id: UUID) -> Guide? {
        guard let guide = (open[id]?.guide) ?? (try? store.load(id)) else { return nil }
        let copy = try? store.duplicate(guide, title: String(localized: "\(guide.displayTitle) Copy"))
        refresh()
        return copy
    }
}
