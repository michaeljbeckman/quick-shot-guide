import Vision
import os
import CoreGraphics
import QuickShotGuideKit

/// Reads a screenshot once, on this Mac (Apple's Vision), for the two things Quick Shot Guide wants from it:
/// what a mark is likely to mean (lines of text and box-shaped controls, for Snap), and the private
/// details and secrets to blur (see `SensitiveText`). One pass over
/// the picture serves both. Nothing leaves the Mac.
nonisolated enum ShotReader {
    struct Reading: Sendable {
        /// Things to snap marks to, in the screenshot's unit space (0...1, top-left origin).
        var snapTargets: [CGRect] = []
        /// Boxes round private details, in the same space, ready to add as blurs.
        var sensitive: [CGRect] = []
    }

    static func read(_ image: CGImage, snap: Bool, blur: Bool) async -> Reading {
        guard snap || blur else { return Reading() }
        return await VisionGate.perform { () -> Reading in
            let log = Logger(subsystem: "com.lunarpebble.quickshotguide", category: "autoblur")
            let text = VNRecognizeTextRequest()
            // Private details need the careful reader; snapping alone is happy with the quick one.
            text.recognitionLevel = blur ? .accurate : .fast
            text.usesLanguageCorrection = false
            let boxes = VNDetectRectanglesRequest()
            boxes.maximumObservations = 60
            boxes.minimumSize = 0.03
            boxes.minimumConfidence = 0.6
            boxes.minimumAspectRatio = 0.05
            boxes.maximumAspectRatio = 1
            boxes.quadratureTolerance = 12
            let handler = VNImageRequestHandler(cgImage: image, options: [:])
            do { try handler.perform(snap ? [text, boxes] : [text]) } catch {
                log.error("Text reading failed: \(error.localizedDescription, privacy: .public)")
                return Reading()
            }
            var reading = Reading()
            // Vision's boxes have a bottom-left origin.
            func flip(_ b: CGRect) -> CGRect { CGRect(x: b.minX, y: 1 - b.maxY, width: b.width, height: b.height) }
            if snap {
                let found = (text.results ?? []).map { flip($0.boundingBox) } + (boxes.results ?? []).map { flip($0.boundingBox) }
                reading.snapTargets = found.filter { $0.width > 0.01 && $0.height > 0.008 && $0.width * $0.height < 0.6 }
            }
            if blur {
                for observation in text.results ?? [] {
                    guard let candidate = observation.topCandidates(1).first else { continue }
                    for match in SensitiveText.matches(in: candidate.string) {
                        guard let box = try? candidate.boundingBox(for: match.range)?.boundingBox else { continue }
                        // Pad a little so no edge of a digit shows.
                        let r = flip(box).insetBy(dx: -0.006, dy: -max(0.004, box.height * 0.2))
                            .intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
                        if !r.isNull, r.width > 0, r.height > 0 { reading.sensitive.append(r) }
                    }
                }
                // Password fields: text recognition reads nothing for the dots, so the picture is looked at.
                reading.sensitive += PasswordDots.find(in: image)
                log.info("Read \(text.results?.count ?? 0, privacy: .public) lines, \(reading.sensitive.count, privacy: .public) to blur")
            }
            return reading
        }
    }
}

/// Boxes round email addresses, phone numbers, card and Social Security numbers, password dots, API keys and
/// tokens, one-time codes and IBANs in a screenshot, in unit coordinates (0...1, top-left origin), ready to add
/// as blurs. Only what is on the screen is read; no keystrokes are watched.
nonisolated enum AutoBlur {
    static func find(in image: CGImage) async -> [CGRect] {
        await SecretFinder.find(in: image)
    }
}
