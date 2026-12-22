#if canImport(Vision)
import Foundation
import CoreGraphics
import Vision

/// Boxes round the private details and secrets in a screenshot, read on the device: email addresses, phone,
/// card and Social Security numbers, password dots, API keys and tokens, one-time codes and IBANs. In unit
/// space (top-left origin), padded, ready to add as blurs. Used by the Mac and by iPhone and iPad. Only what is
/// on the screen is read; no keystrokes are watched.
public enum SecretFinder {
    public static func find(in image: CGImage) async -> [CGRect] {
        await VisionGate.perform { findNow(image) }
    }

    public static func findNow(_ image: CGImage) -> [CGRect] {
        VisionGate.run {
            let text = VNRecognizeTextRequest()
            text.recognitionLevel = .accurate
            text.usesLanguageCorrection = false
            var found: [CGRect] = []
            if (try? VNImageRequestHandler(cgImage: image, options: [:]).perform([text])) == nil {
                text.recognitionLevel = .fast
                try? VNImageRequestHandler(cgImage: image, options: [:]).perform([text])
            }
            for observation in text.results ?? [] {
                guard let candidate = observation.topCandidates(1).first else { continue }
                for match in SensitiveText.matches(in: candidate.string) {
                    guard let box = try? candidate.boundingBox(for: match.range)?.boundingBox else { continue }
                    // Vision's boxes have a bottom-left origin. Pad a little so no edge of a digit shows.
                    let flipped = CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height)
                    let r = flipped.insetBy(dx: -0.006, dy: -max(0.004, box.height * 0.2)).intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
                    if !r.isNull, r.width > 0, r.height > 0 { found.append(r) }
                }
            }
            // Password fields: text recognition reads nothing for the dots, so the picture is looked at.
            return found + PasswordDots.find(in: image)
        }
    }
}
#endif
