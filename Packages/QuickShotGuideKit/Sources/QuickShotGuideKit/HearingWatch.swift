import Foundation

/// Whether listening is getting anywhere, for a sign in place of a silent "Listening…". Fed with the microphone's
/// level (0…1, about −50 dB to 0 dB) and its loudest sample, and told whenever words arrive.
public struct HearingWatch: Equatable, Sendable {
    public enum State: Equatable, Sendable {
        case fine
        /// The microphone delivers nothing at all (every sample zero): muted, or a broken input path.
        case noInput
        /// Talking-level sound for a while, but no words: too far away, or the sound is being cancelled.
        case noWords
        /// Listening for a while and not one word yet (whatever the level): sound may be cancelled before it
        /// is measured, as voice processing does.
        case noWordsYet
    }

    /// Seconds of all-zero input before it counts.
    public static let noInputAfter = 2.5
    /// Seconds of talking-level sound with no words before it counts.
    public static let noWordsAfter = 6.0
    /// The level of someone talking near the microphone (about −27 dB).
    public static let talkingLevel = 0.45
    /// Seconds of listening with no word at all before it counts.
    public static let noWordsYetAfter = 15.0

    private var zeroSince: Double?
    private var loud: Double = 0
    private var last: Double?
    private var started: Double?
    private var anyWords = false
    public private(set) var state: State = .fine

    public init() {}

    /// One stretch of input at time `t` (seconds, any clock that only goes forward).
    public mutating func heard(level: Double, peak: Double, at t: Double) {
        let dt = last.map { min(max(t - $0, 0), 0.5) } ?? 0
        last = t
        if started == nil { started = t }
        if peak <= 0.000_000_1 {
            if zeroSince == nil { zeroSince = t }
        } else {
            zeroSince = nil
        }
        if level >= Self.talkingLevel { loud += dt }
        if let z = zeroSince, t - z >= Self.noInputAfter { state = .noInput }
        else if loud >= Self.noWordsAfter { state = .noWords }
        else if !anyWords, let started, t - started >= Self.noWordsYetAfter { state = .noWordsYet }
        else { state = .fine }
    }

    /// Words were heard: everything is fine again.
    public mutating func wordsArrived() {
        loud = 0
        anyWords = true
        if state == .noWords || state == .noWordsYet { state = .fine }
    }
}
