import Foundation
import CoreGraphics

/// The caption for a click on the Dock: the app it opened or switched to.
public enum DockCaption {
    /// `activated` is the app that came to the front just after the click, if one did. Otherwise the Dock's own
    /// tooltip, read off the shot above the clicked icon, names it. `click` is in the shot's unit space.
    public static func caption(activated: String?, text: ShotText, click: CGPoint) -> String {
        if let name = activated?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty { return "Open \(name)." }
        if let label = tooltip(in: text, above: click) { return "Open \(label)." }
        return "Click in the Dock."
    }

    /// The tooltip: a short line (four words or fewer) above the click and roughly centred over it.
    /// The nearest such line wins. (Below or beside the icon is the Dock's edge or other icons' labels.)
    public static func tooltip(in text: ShotText, above click: CGPoint) -> String? {
        let candidates = text.lines.filter { line in
            let words = line.text.split(separator: " ")
            return (1...4).contains(words.count)
                && line.box.maxY <= click.y + 0.02
                && click.y - line.box.midY < 0.7
                && abs(line.box.midX - click.x) < max(0.12, line.box.width)
                && line.text.contains { $0.isLetter }
        }
        guard let best = candidates.min(by: { hypot($0.box.midX - click.x, $0.box.midY - click.y) < hypot($1.box.midX - click.x, $1.box.midY - click.y) })
        else { return nil }
        let label = best.text.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ".,;:!?\"“”'()[]•·|")))
        return label.isEmpty ? nil : label
    }
}
