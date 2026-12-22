import SwiftUI

/// How Quick Shot Guide moves. One spring everywhere, so the whole app has one feel.
enum Feel {
    /// Selections, hovers, things settling into place.
    static let spring = Animation.spring(duration: 0.34, bounce: 0.22)
    /// One view giving way to another.
    static let swap = Animation.smooth(duration: 0.28)
}

/// A button that gives when pressed: it sinks a little and springs back. Nothing moves on hover.
struct SoftButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var still

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(!still && configuration.isPressed ? 0.96 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(Feel.spring, value: configuration.isPressed)
            .contentShape(Rectangle())
    }
}

/// A rounded pill: presets, tones, small choices.
struct Chip: View {
    let title: String
    var symbol: String? = nil
    var tag: String? = nil
    var selected = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let symbol { Image(systemName: symbol).imageScale(.small) }
                Text(title).lineLimit(1)
                if let tag { Text(tag).font(.caption).foregroundStyle(selected ? Color.white.opacity(0.8) : Color.secondary) }
            }
            .font(.callout.weight(.medium))
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .foregroundStyle(selected ? Color.white : Color.primary)
            .glassEffect(selected ? .regular.tint(.accentColor).interactive() : .regular.interactive(), in: Capsule())
        }
        .buttonStyle(SoftButtonStyle())
        .animation(Feel.spring, value: selected)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
