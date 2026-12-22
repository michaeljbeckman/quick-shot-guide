import Foundation
import CoreGraphics

/// Steps from a screen recording (iPhone and iPad, where an app can't watch taps in other apps). The video is
/// sampled into small grey thumbnails; where the screen changes, a tap (or a scroll, or a new page) happened.
/// Each settled screen just before a change becomes a step — the screen you acted on — plus the last screen.
/// What was said while a screen was showing becomes that step's words. Nothing leaves the device.
public enum RecordingSteps {
    public struct Frame: Sendable {
        public var time: Double
        /// A small grey thumbnail, row by row, the same size for every frame.
        public var pixels: [UInt8]
        public init(time: Double, pixels: [UInt8]) { self.time = time; self.pixels = pixels }
    }

    public struct Word: Sendable, Equatable {
        public var text: String
        public var start: Double
        public init(text: String, start: Double) { self.text = text; self.start = start }
    }

    public struct Step: Sendable, Equatable {
        /// When to take the picture: the last moment the screen was still.
        public var time: Double
        public var spoken: String
        /// Where the tap that left this screen probably landed (unit space, top-left origin), when the
        /// recording shows it clearly enough; nil means no guess.
        public var tap: CGPoint? = nil
    }

    /// Share of thumbnail pixels that must change for it to count as a new screen (ignores the clock, a cursor
    /// blink or a spinner).
    public static let changed = 0.012
    /// A screen must stay still this long to be a step (skips the frames of an animation).
    public static let settle = 0.6

    /// How different two thumbnails are: the share of pixels that moved by more than a small amount.
    public static func difference(_ a: [UInt8], _ b: [UInt8]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 1 }
        // The top twentieth (the status bar: clock, signal) changes by itself and is left out.
        let skip = a.count / 20
        var n = 0
        for i in skip..<a.count where abs(Int(a[i]) - Int(b[i])) > 24 { n += 1 }
        return Double(n) / Double(a.count - skip)
    }

    public static func steps(frames: [Frame], words: [Word], width: Int = 0) -> [Step] {
        var made = stepsOnly(frames: frames, words: words)
        guard width > 0 else { return made }
        for i in made.indices where i < made.count - 1 {
            made[i].tap = tap(frames: frames, leaving: made[i].time, width: width)
        }
        return made
    }

    // MARK: Taps

    /// The tap that left a screen, read from the frames just before the screen changed: a pressed button or
    /// row lights up (or dims) for a moment in one small place while the rest stays still. That place's
    /// middle is the tap. No small, single place lit up (a swipe, a scroll, a keyboard, nothing visible) means
    /// no guess. `leaving` is the last still moment of the screen; `width` is the thumbnails' width.
    public static func tap(frames: [Frame], leaving: Double, width: Int) -> CGPoint? {
        guard width > 0, let base = frames.last(where: { $0.time <= leaving - 0.45 }) ?? frames.first,
              let end = frames.firstIndex(where: { $0.time > leaving }) else { return nil }
        let height = base.pixels.count / width
        guard height > 0 else { return nil }
        // Frames up to and including the first one of the change.
        let window = frames[..<min(end + 1, frames.count)].filter { $0.time > base.time && $0.time >= leaving - 0.6 }
        var best: (point: CGPoint, score: Double)?
        for f in window {
            guard let (box, count) = pressedPlace(base.pixels, f.pixels, width: width, height: height) else { continue }
            let share = Double(count) / Double(width * height)
            // A press is small: a row or a button, not the page.
            guard count >= 2, share < 0.12, box.width <= CGFloat(width) * 1.0, box.height <= CGFloat(height) * 0.2 else { continue }
            let fill = Double(count) / Double(max(1, box.width * box.height))
            guard fill > 0.25 else { continue }
            let point = CGPoint(x: box.midX / CGFloat(width), y: box.midY / CGFloat(height))
            // The status bar (clock, "◀ app" link) changes by itself; a tap there isn't a step.
            guard box.minY / CGFloat(height) > 0.05, box.maxY / CGFloat(height) < 0.97 else { continue }
            let score = fill
            if best == nil || score >= best!.score { best = (point, score) }
        }
        return best?.point
    }

    /// The tap read from what the screen says: after a tap on a row or a button that opens a page, the new
    /// page's title is the words that were tapped ("General" → General). Exactly one line on the screen before
    /// with the same words (not that screen's own title) is the tap; none, or several, means no guess.
    public static func tapByTitle(before: ShotText, after: ShotText) -> CGPoint? {
        func norm(_ s: String) -> String {
            s.lowercased().filter { $0.isLetter || $0.isNumber }
        }
        /// Same words, allowing a plural or a trailing word ("Keyboard" → "Keyboards").
        func same(_ a: String, _ b: String) -> Bool {
            a == b || (min(a.count, b.count) >= 4 && (a.hasPrefix(b) || b.hasPrefix(a)) && abs(a.count - b.count) <= 2)
        }
        /// Title candidates on the new page: the top third, below the status bar, biggest and most centred first.
        let titles = after.lines
            .filter { $0.box.minY > 0.05 && $0.box.minY < 0.35 && norm($0.text).count >= 2 && norm($0.text).contains(where: \.isLetter) }
            .sorted { a, b in
                let sa = a.box.height * 10 - abs(a.box.midX - 0.5), sb = b.box.height * 10 - abs(b.box.midX - 0.5)
                return sa > sb
            }
        let ownTitle = before.lines.filter { $0.box.minY > 0.05 && $0.box.minY < 0.22 }.max { $0.box.height < $1.box.height }.map { norm($0.text) }
        for t in titles.prefix(3) {
            let want = norm(t.text)
            if let own = ownTitle, same(own, want) { continue }
            let matches = before.lines.filter { $0.box.minY > 0.05 && $0.box.maxY < 0.97 && same(norm($0.text), want) }
            if matches.count == 1, let hit = matches.first { return CGPoint(x: hit.box.midX, y: hit.box.midY) }
        }
        return nil
    }

    /// The bounding box and size of the one place that changed, or nil when the change is spread out.
    static func pressedPlace(_ a: [UInt8], _ b: [UInt8], width: Int, height: Int) -> (CGRect, Int)? {
        guard a.count == b.count, a.count == width * height else { return nil }
        var minX = width, minY = height, maxX = -1, maxY = -1, count = 0
        var rows = [Int](repeating: 0, count: height)
        for y in 0..<height {
            for x in 0..<width where abs(Int(a[y * width + x]) - Int(b[y * width + x])) > 10 {
                count += 1; rows[y] += 1
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        guard count > 0 else { return nil }
        // Changed rows must be one run (with small gaps), not scattered over the page.
        let changedRows = rows.enumerated().filter { $0.element > 0 }.map(\.offset)
        let span = (changedRows.last ?? 0) - (changedRows.first ?? 0) + 1
        guard Double(changedRows.count) / Double(span) > 0.6 else { return nil }
        return (CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1), count)
    }

    static func stepsOnly(frames: [Frame], words: [Word]) -> [Step] {
        guard let first = frames.first else { return [] }
        // Still stretches: runs of frames with no change between neighbours.
        var runs: [(start: Double, end: Double)] = []
        var start = first.time
        for i in 1..<max(frames.count, 1) where i < frames.count {
            if difference(frames[i - 1].pixels, frames[i].pixels) > changed {
                runs.append((start, frames[i - 1].time))
                start = frames[i].time
            }
        }
        runs.append((start, frames.last!.time))
        // Keep stretches long enough to read; the last screen always counts.
        let keptRuns = runs.enumerated().filter { i, r in r.end - r.start >= settle || i == runs.count - 1 }
        var kept = keptRuns.map(\.element)
        // Two kept stretches either side of a short flash that look the same (a flicker went away and came
        // back) are one. Stretches that simply follow each other stay apart even when they look alike in grey
        // thumbnails (two white list pages).
        var merged: [(start: Double, end: Double)] = []
        var lastIndex = -10
        func frame(at t: Double) -> Frame? { frames.min { abs($0.time - t) < abs($1.time - t) } }
        for (i, r) in keptRuns {
            defer { lastIndex = i }
            let flashBetween = lastIndex >= 0 && i - lastIndex > 1 && runs[(lastIndex + 1)..<i].reduce(0.0) { $0 + ($1.end - $1.start) } < settle
            if flashBetween, let last = merged.last, let a = frame(at: last.end), let b = frame(at: r.end), difference(a.pixels, b.pixels) <= changed / 4 {
                merged[merged.count - 1].end = r.end
            } else {
                merged.append(r)
            }
        }
        kept = merged
        // Words go to the screen that was showing when they began (the next one if said during a change).
        return kept.enumerated().map { i, r in
            let from = i == 0 ? -Double.infinity : kept[i - 1].end
            let to = i == kept.count - 1 ? Double.infinity : r.end
            let said = words.filter { $0.start > from && $0.start <= to }.map(\.text).joined(separator: " ")
            return Step(time: r.end, spoken: said.trimmingCharacters(in: .whitespaces))
        }
    }
}
