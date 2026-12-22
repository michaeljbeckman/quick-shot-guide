#if canImport(Vision)
import Foundation
import CoreGraphics
import Vision

/// Reads the words and box-shaped controls in a screenshot, on the device (Apple's Vision), with a box
/// for every word so a spoken name ("Save") can be found and marked. Nothing leaves the device.
public enum ShotTextReader {
    nonisolated(unsafe) private static var accurateFails = false

    public static func read(_ image: CGImage) async -> ShotText {
        await VisionGate.perform { readNow(image) }
    }

    public static func readNow(_ image: CGImage) -> ShotText {
        let text = VNRecognizeTextRequest()
        text.recognitionLevel = .accurate
        text.usesLanguageCorrection = false
        let boxes = VNDetectRectanglesRequest()
        boxes.maximumObservations = 60
        boxes.minimumSize = 0.03
        boxes.minimumConfidence = 0.6
        boxes.minimumAspectRatio = 0.05
        boxes.maximumAspectRatio = 1
        boxes.quadratureTolerance = 12
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        // Each request on its own, so a failure in one doesn't lose the other. On the Base (macOS 27.3,
        // Nov 25, 2026) the accurate text model fails with an e5rt error on every screenshot, so a failed
        // accurate read falls back to the fast one, which reads real screenshots well.
        // The failure costs about 27 s the first time, so once seen, later reads go straight to fast.
        VisionGate.run {
            try? handler.perform([boxes])
            if accurateFails { text.recognitionLevel = .fast }
            if (try? handler.perform([text])) == nil, text.recognitionLevel == .accurate {
                accurateFails = true
                text.recognitionLevel = .fast
                try? VNImageRequestHandler(cgImage: image, options: [:]).perform([text])
            }
        }
        // Vision's boxes have a bottom-left origin.
        func flip(_ b: CGRect) -> CGRect { CGRect(x: b.minX, y: 1 - b.maxY, width: b.width, height: b.height) }
        var lines: [ReadLine] = []
        for observation in text.results ?? [] {
            guard let candidate = observation.topCandidates(1).first else { continue }
            // The line's own box is exact; its words are placed inside it by `ReadLine`.
            lines.append(ReadLine(candidate.string, box: flip(observation.boundingBox)))
        }
        let controls = (boxes.results ?? []).map { flip($0.boundingBox) }
            .filter { $0.width > 0.01 && $0.height > 0.008 && $0.width * $0.height < 0.6 }
        return ShotText(lines: lines, controls: controls, aspect: image.height > 0 ? CGFloat(image.width) / CGFloat(image.height) : 1)
    }
}


/// Vision work, one request at a time, on a queue of its own. Vision waits on work it hands to other threads;
/// run from Swift's shared task threads, several reads at once (Record reads a shot for its caption and for
/// auto-blur together; tests read many) could use up those threads and stall for good (seen on macOS 27.3,
/// Nov 28, 2026). Every Vision request in Quick Shot Guide goes through here.
public enum VisionGate {
    private static let queue = DispatchQueue(label: "com.lunarpebble.quickshotguide.vision", qos: .userInitiated)
    private static let key = DispatchSpecificKey<Bool>()
    private static let marked: Void = queue.setSpecific(key: key, value: true)

    /// Runs `body` on the Vision queue and waits (for callers that are not async).
    public static func run<T>(_ body: () throws -> T) rethrows -> T {
        _ = marked
        if DispatchQueue.getSpecific(key: key) == true { return try body() }
        return try queue.sync(execute: body)
    }

    /// Runs `body` on the Vision queue without holding a shared task thread while it waits its turn.
    public static func perform<T: Sendable>(_ body: @escaping @Sendable () -> T) async -> T {
        _ = marked
        return await withCheckedContinuation { c in queue.async { c.resume(returning: body()) } }
    }
}
#endif
