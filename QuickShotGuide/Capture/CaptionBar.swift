import AppKit
import SwiftUI
import Observation
import QuickShotGuideKit

/// State shared by the step card's caption row and the Dictate Caption Again sheet.
@Observable
final class CaptionBarModel {
    var stepNumber: Int
    private(set) var text = ""
    /// Text typed or kept before the current dictation session.
    @ObservationIgnored private var base = ""
    let dictation: DictationService
    let locale: Locale
    /// Undo and keep-as-words choices on what was understood, and Markup Only.
    let edits = SpokenEdits()
    var onNext: () -> Void = {}
    var onFinish: () -> Void = {}
    var onCancel: () -> Void = {}
    /// The row is in the step card (true) or a sheet in the guide window (false).
    let floating: Bool

    init(stepNumber: Int, dictation: DictationService, locale: Locale, floating: Bool) {
        self.stepNumber = stepNumber
        self.dictation = dictation
        self.locale = locale
        self.floating = floating
    }

    /// Texts Quick Shot Guide itself put in the field, and when. A text field can hand these back a moment
    /// later as if they had been typed; that must not pause listening.
    @ObservationIgnored private var dictated: [(text: String, at: Date)] = []

    private func attach() {
        dictation.onTranscript = { [weak self] transcript in
            guard let self else { return }
            let joined = DictationService.join(self.base, transcript)
            self.text = joined
            self.dictated.append((Self.bare(joined), .now))
            if self.dictated.count > 8 { self.dictated.removeFirst() }
        }
    }

    private static func bare(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// True when `newValue` is a real edit by the person rather than dictated text coming back.
    func isRealEdit(_ newValue: String, now: Date = .now) -> Bool {
        let value = Self.bare(newValue)
        if value == Self.bare(text) { return false }
        return !dictated.contains { $0.text == value && now.timeIntervalSince($0.at) < 1.0 }
    }

    /// Words above the field only when something needs saying: dictation still loading, or not available.
    /// Listening, paused and idle are shown by the microphone alone.
    var statusLine: String? {
        switch dictation.status {
        case .preparing(let p):
            if let p, p > 0 { String(localized: "Getting dictation ready… \(Int(p * 100))%") }
            else { String(localized: "Getting dictation ready…") }
        case .unavailable(let reason): reason
        case .listening, .paused, .idle: nil
        }
    }

    var canResume: Bool {
        switch dictation.status {
        case .paused, .idle: true
        default: false
        }
    }

    func startListening() {
        base = text
        attach()
        Task { await dictation.start(locale: locale) }
    }

    /// The user typed: listening pauses and the typed text wins.
    func userTyped(_ newValue: String) {
        guard isRealEdit(newValue) else { return }
        text = newValue
        base = newValue
        switch dictation.status {
        case .listening, .preparing:
            dictation.onTranscript = nil
            Task { await dictation.pause() }
        default:
            break
        }
    }

    /// Stops listening, lets the recogniser finish the audio already captured, and returns the caption.
    func finishText() async -> String {
        // Let go of the service before waiting: the next step's caption row may attach while this one finishes.
        let attached = dictation.onTranscript != nil
        dictation.onTranscript = nil
        let heard = await dictation.stop()
        if attached, !heard.isEmpty { text = DictationService.join(base, heard) }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// For the stress test: words as if they had just been said.
    func testSay(_ words: String) {
        base = words
        text = words
    }

    func cancel() async {
        dictation.onTranscript = nil
        await dictation.cancel()
    }
}

/// One control: the microphone. It fills with your voice while listening, and clicking it resumes listening
/// after you've typed. It is its own view because the voice level changes many times a second: only this
/// redraws, not the whole caption row with its text field.
struct MicrophoneButton: View {
    let model: CaptionBarModel

    var body: some View {
        Button {
            model.startListening()
        } label: {
            Image(systemName: model.dictation.isListening ? "mic.fill" : "mic",
                  variableValue: model.dictation.isListening ? 0.45 + 0.55 * model.dictation.level : 1)
                .font(.title3)
                .foregroundStyle(model.dictation.isListening ? Color.accentColor : Color.secondary)
                .frame(width: 24, height: 24)
        }
        .buttonStyle(.borderless)
        .disabled(!model.canResume)
        .help(model.dictation.isListening ? String(localized: "Listening") : String(localized: "Resume listening"))
        .accessibilityLabel(model.dictation.isListening ? String(localized: "Listening") : String(localized: "Resume listening"))
    }
}

struct CaptionBarView: View {
    @Bindable var model: CaptionBarModel
    @FocusState private var fieldFocused: Bool
    /// The row's width in the step card.
    static let width: CGFloat = 660

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Text(model.stepNumber, format: .number)
                .font(.headline.monospacedDigit())
                .foregroundStyle(Color(nsColor: .windowBackgroundColor))
                .frame(minWidth: 28, minHeight: 28)
                .background(Color.primary, in: Capsule())
                .accessibilityLabel(String(localized: "Step \(model.stepNumber)"))
            MicrophoneButton(model: model)
            VStack(alignment: .leading, spacing: 4) {
                if let line = model.statusLine {
                    Text(line)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if model.dictation.isListening && !fieldFocused {
                    // While listening: what was understood, not the raw words. Click to edit the words themselves.
                    UnderstoodView(said: model.text, edits: model.edits)
                        .padding(.vertical, 2)
                        .contentShape(Rectangle())
                        .onTapGesture { fieldFocused = true }
                } else {
                    TextField(String(localized: "Caption"), text: Binding(get: { model.text }, set: { model.userTyped($0) }), axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .lineLimit(1...3)
                        .focused($fieldFocused)
                        .onSubmit { model.onNext() }
                        .accessibilityLabel(String(localized: "Caption for step \(model.stepNumber)"))
                }
            }
            .frame(minWidth: 300)
            MarkupOnlyToggle(edits: model.edits)
            Button(String(localized: "Done")) { model.onFinish() }
                .keyboardShortcut(.return, modifiers: .command)
            Button(model.floating ? String(localized: "Next Step") : String(localized: "Save")) { model.onNext() }
                .keyboardShortcut(.defaultAction)
                .opacity(1)
        }
        .padding(14)
        .onExitCommand { model.onCancel() }
        .onAppear { fieldFocused = !model.dictation.isListening }
    }
}
