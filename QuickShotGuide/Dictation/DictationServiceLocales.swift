import Foundation
import Speech

enum DictationServiceLocales {
    /// Languages the on-device transcriber supports on this Mac.
    static func list() async -> [Locale] {
        await SpeechTranscriber.supportedLocales
    }
}
