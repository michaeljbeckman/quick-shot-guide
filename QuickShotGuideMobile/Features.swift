/// What the iPhone/iPad 1.1 release shows. Code behind a switch that is off stays in the source, with its
/// tests, for 1.2.
enum Features {
    /// Guide from a Screen Recording: steps where the screen changes, words from the recording's sound.
    static let recordingImport = true
    /// Tap circles guessed from the recording. Off until it passes on 20 real-phone recordings; people mark
    /// steps with Mark Up instead.
    static let recordingTaps = false
}
