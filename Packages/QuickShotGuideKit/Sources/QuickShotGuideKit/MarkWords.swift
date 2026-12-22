import Foundation
import CoreGraphics
import Vision

/// The words on a screenshot, so a skill can say "a box around Repeat" instead of "a box on the left".
/// Words under a blur, and anything that looks like an email address, phone or card number, are left out,
/// so the text never says what the picture hides.
public enum MarkWords {
    /// One line of text and where it sits, in unit coordinates with a top-left origin.
    public struct Word: Sendable, Equatable {
        public var text: String
        public var box: CGRect
        public init(text: String, box: CGRect) {
            self.text = text
            self.box = box
        }
    }

    /// Reads the screenshot's text. Slow-ish (Vision); call off the main thread.
    public static func read(_ image: CGImage, hiding blurs: [CGRect]) -> [Word] {
        // On the Base (macOS 27.3, Nov 25, 2026) the accurate text model sometimes fails with an e5rt error
        // (about 27 s, then nothing), so a failed or empty accurate read is done again with the fast model.
        func recognise(_ level: VNRequestTextRecognitionLevel) -> [VNRecognizedTextObservation] {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = level
            request.usesLanguageCorrection = false
            do { try VisionGate.run { try VNImageRequestHandler(cgImage: image, options: [:]).perform([request]) } } catch { return [] }
            return request.results ?? []
        }
        var observations = recognise(.accurate)
        if observations.isEmpty { observations = recognise(.fast) }
        let found: [Word] = observations.compactMap { obs in
            guard let text = obs.topCandidates(1).first?.string else { return nil }
            let b = obs.boundingBox
            return Word(text: text, box: CGRect(x: b.minX, y: 1 - b.maxY, width: b.width, height: b.height))
        }
        return clean(found, hiding: blurs)
    }

    /// Drops words that touch a blur or look private, and trims the rest.
    public static func clean(_ words: [Word], hiding blurs: [CGRect]) -> [Word] {
        words.compactMap { w in
            // Icons beside words come back as bullets and dashes; trim them off the ends.
            let t = w.text.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "•·◦●○-–—|>»*")))
            guard !t.isEmpty, t.count <= 140 else { return nil }
            if blurs.contains(where: { $0.insetBy(dx: -0.005, dy: -0.005).intersects(w.box) }) { return nil }
            if !SensitiveText.matches(in: t).isEmpty { return nil }
            return Word(text: t, box: w.box)
        }
    }

    /// The words inside an area, in reading order, at most a few.
    public static func inside(_ area: CGRect, _ words: [Word], limit: Int = 4) -> [String] {
        let grown = area.insetBy(dx: -0.01, dy: -0.01)
        let hits = words.filter { w in
            let c = CGPoint(x: w.box.midX, y: w.box.midY)
            return grown.contains(c) || w.box.intersection(grown).width * w.box.intersection(grown).height > 0.5 * w.box.width * w.box.height
        }
        return hits.sorted { abs($0.box.minY - $1.box.minY) > 0.01 ? $0.box.minY < $1.box.minY : $0.box.minX < $1.box.minX }
            .prefix(limit).map(\.text)
    }

    /// The word at a point, or the nearest one within a short reach.
    public static func at(_ point: CGPoint, _ words: [Word], reach: CGFloat = 0.06) -> String? {
        if let hit = words.first(where: { $0.box.insetBy(dx: -0.008, dy: -0.008).contains(point) }) { return hit.text }
        func distance(_ r: CGRect) -> CGFloat {
            let dx = max(r.minX - point.x, 0, point.x - r.maxX), dy = max(r.minY - point.y, 0, point.y - r.maxY)
            return (dx * dx + dy * dy).squareRoot()
        }
        guard let best = words.min(by: { distance($0.box) < distance($1.box) }), distance(best.box) <= reach else { return nil }
        return best.text
    }
}
