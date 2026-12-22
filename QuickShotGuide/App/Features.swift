/// What the Mac 1.1 release shows. Code behind a switch that is off stays in the source, with its tests,
/// for 1.2.
enum Features {
    /// A sentence about something on screen, with no click, makes a step of its own.
    static let voiceSteps = false
    /// Check This Guide: step by step against the app as it is now.
    static let checkGuide = false
    /// Hold Control-Shift and drag to draw while recording.
    static let liveDrawing = true
    /// Clicks with nothing said, and repeated clicks on the same thing, are folded away automatically. Off in
    /// 1.1: every click is a step, and each step has a one-click delete.
    static let foldClicks = false
    /// One-click install of Quick Shot Guide's guide helper into the Claude app, Cursor and VS Code. Off until it is
    /// tested signed for the App Store: an unprovisioned helper reading the shared app group folder makes
    /// macOS ask about access to other apps' data (seen Nov 29, 2026, development signing).
    static let assistantHelper = false
}
