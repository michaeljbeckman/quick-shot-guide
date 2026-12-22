import Foundation
import CoreText
import CoreGraphics

public enum TextAlignment: String, Sendable {
    case left, center, right
}

/// Bundled fonts and text measurement. The layout engine measures with the same
/// fonts the PDF writer draws with, so pages never overflow.
public enum Typography {
    private static let registration: Bool = {
        guard let dir = Bundle.module.url(forResource: "Fonts", withExtension: nil),
              let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        else { return false }
        var ok = true
        for url in files where url.pathExtension.lowercased() == "ttf" {
            var error: Unmanaged<CFError>?
            if !CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error) {
                // Already registered in this process is fine.
                if let e = error?.takeRetainedValue(), CFErrorGetCode(e) != CTFontManagerError.alreadyRegistered.rawValue {
                    ok = false
                }
            }
        }
        return ok
    }()

    /// Registers the bundled fonts for this process. Safe to call many times.
    @discardableResult
    public static func registerFonts() -> Bool { registration }

    public static func font(_ family: FontFamily, _ weight: FontWeight, size: CGFloat) -> CTFont {
        registerFonts()
        if let name = family.postScriptName(weight) {
            return CTFontCreateWithName(name as CFString, size, nil)
        }
        // A family installed on this Mac: ask for its nearest face to the weight wanted.
        let wanted: CGFloat = switch weight {
        case .regular: 0
        case .semibold: 0.3
        case .bold: 0.4
        }
        let attributes: [CFString: Any] = [
            kCTFontFamilyNameAttribute: family.rawValue,
            kCTFontTraitsAttribute: [kCTFontWeightTrait: wanted],
        ]
        return CTFontCreateWithFontDescriptor(CTFontDescriptorCreateWithAttributes(attributes as CFDictionary), size, nil)
    }

    public static func attributedString(_ string: String, family: FontFamily, weight: FontWeight, size: CGFloat,
                                        color: RGBA, alignment: TextAlignment = .left) -> NSAttributedString {
        var align: CTTextAlignment = switch alignment {
        case .left: .left
        case .center: .center
        case .right: .right
        }
        var lineBreak = CTLineBreakMode.byWordWrapping
        let paragraph: CTParagraphStyle = withUnsafeBytes(of: &align) { alignPtr in
            withUnsafeBytes(of: &lineBreak) { breakPtr in
                let settings = [
                    CTParagraphStyleSetting(spec: .alignment, valueSize: MemoryLayout<CTTextAlignment>.size, value: alignPtr.baseAddress!),
                    CTParagraphStyleSetting(spec: .lineBreakMode, valueSize: MemoryLayout<CTLineBreakMode>.size, value: breakPtr.baseAddress!),
                ]
                return CTParagraphStyleCreate(settings, settings.count)
            }
        }
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font(family, weight, size: size),
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color.cgColor,
            NSAttributedString.Key(kCTParagraphStyleAttributeName as String): paragraph,
        ]
        return NSAttributedString(string: string, attributes: attrs)
    }

    /// Size the text needs when wrapped to `width`.
    public static func measure(_ string: String, family: FontFamily, weight: FontWeight, size: CGFloat, width: CGFloat) -> CGSize {
        guard !string.isEmpty else { return .zero }
        let attr = attributedString(string, family: family, weight: weight, size: size, color: RGBA(hex: "000000"))
        let setter = CTFramesetterCreateWithAttributedString(attr as CFAttributedString)
        let s = CTFramesetterSuggestFrameSizeWithConstraints(setter, CFRange(location: 0, length: 0), nil,
                                                             CGSize(width: width, height: .greatestFiniteMagnitude), nil)
        return CGSize(width: ceil(s.width), height: ceil(s.height))
    }

    /// Number of lines the text wraps to at `width`.
    public static func lineCount(_ string: String, family: FontFamily, weight: FontWeight, size: CGFloat, width: CGFloat) -> Int {
        guard !string.isEmpty else { return 0 }
        let attr = attributedString(string, family: family, weight: weight, size: size, color: RGBA(hex: "000000"))
        let setter = CTFramesetterCreateWithAttributedString(attr as CFAttributedString)
        let path = CGPath(rect: CGRect(x: 0, y: 0, width: width, height: 100_000), transform: nil)
        let frame = CTFramesetterCreateFrame(setter, CFRange(location: 0, length: 0), path, nil)
        return CFArrayGetCount(CTFrameGetLines(frame))
    }

    /// Splits text into the part that fits in `maxHeight` at `width` and the rest. Breaks at the last
    /// space inside the fitting part when there is one, so words aren't cut; a single huge word is cut where it overflows.
    public static func split(_ string: String, family: FontFamily, weight: FontWeight, size: CGFloat, width: CGFloat,
                             maxHeight: CGFloat) -> (head: String, tail: String) {
        guard !string.isEmpty else { return ("", "") }
        let attr = attributedString(string, family: family, weight: weight, size: size, color: RGBA(hex: "000000"))
        let setter = CTFramesetterCreateWithAttributedString(attr as CFAttributedString)
        let path = CGPath(rect: CGRect(x: 0, y: 0, width: width, height: max(maxHeight, 0)), transform: nil)
        let frame = CTFramesetterCreateFrame(setter, CFRange(location: 0, length: 0), path, nil)
        let visible = CTFrameGetVisibleStringRange(frame).length
        let ns = string as NSString
        guard visible > 0 else { return ("", string) }
        guard visible < ns.length else { return (string, "") }
        var cut = visible
        let prefix = ns.substring(to: visible) as NSString
        let space = prefix.rangeOfCharacter(from: .whitespacesAndNewlines, options: .backwards)
        if space.location != NSNotFound, space.location > 0 { cut = space.location }
        cut = ns.rangeOfComposedCharacterSequence(at: cut).location   // never split an emoji or accent
        if cut == 0 { cut = visible }
        let head = ns.substring(to: cut).trimmingCharacters(in: .whitespacesAndNewlines)
        let tail = ns.substring(from: cut).trimmingCharacters(in: .whitespacesAndNewlines)
        return (head, tail)
    }

    /// The PostScript name CoreText actually resolved (used by tests to prove the bundled fonts load).
    public static func resolvedName(_ family: FontFamily, _ weight: FontWeight) -> String {
        CTFontCopyPostScriptName(font(family, weight, size: 12)) as String
    }
}
