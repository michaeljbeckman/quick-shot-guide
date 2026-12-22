import AppKit
import SwiftUI
import QuickShotGuideKit

/// What the menu bar glyph opens at rest: a Liquid Glass panel. One Record control, the three most recent
/// guides with their real titles, All Guides, and a quiet "more" control (Settings, Quit). Drag capture is a
/// shortcut, shown as a hint. Everything is system material, SF Pro and SF Symbols, in light and dark.
struct MenuPanelView: View {
    let app: AppModel
    /// Closes the panel before an action opens something else.
    let dismiss: () -> Void
    @State private var hovered: UUID?

    var body: some View {
        GlassEffectContainer(spacing: 10) {
            VStack(alignment: .leading, spacing: 14) {
                recordButton
                VStack(alignment: .leading, spacing: 2) {
                    Text("Recent")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                        .padding(.bottom, 4)
                    let recent = Array(app.library.recent.prefix(3))
                    if recent.isEmpty {
                        Text("Guides you record show up here.")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                    }
                    ForEach(recent) { guide in
                        RecentRow(guide: guide, app: app, highlighted: hovered == guide.id) {
                            act { app.windows.openGuide(guide.id) }
                        }
                        .onHover { inside in withAnimation(QuickTheme.spring) { hovered = inside ? guide.id : (hovered == guide.id ? nil : hovered) } }
                    }
                }
                Divider().padding(.horizontal, 6)
                HStack(spacing: 8) {
                    Button {
                        act { app.windows.showAllGuides() }
                    } label: {
                        Label("All Guides", systemImage: "square.grid.2x2")
                    }
                    .buttonStyle(.glass)
                    Spacer()
                    Text(app.settings.shortcut.displayString)
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(.tertiary)
                        .help(String(localized: "Capture one part of the screen"))
                    Menu {
                        Button(String(localized: "Settings…")) { act { app.windows.showSettings() } }
                        Divider()
                        Button(String(localized: "Quit Quick Shot Guide")) { NSApp.terminate(nil) }
                    } label: {
                        Image(systemName: "ellipsis")
                            .frame(width: 22, height: 22)
                    }
                    .menuStyle(.button)
                    .menuIndicator(.hidden)
                    .buttonStyle(.glass)
                    .fixedSize()
                    .accessibilityLabel(String(localized: "More"))
                }
            }
            .padding(14)
        }
        .frame(width: 320)
    }

    private var recordButton: some View {
        Button {
            act { app.capture.toggleRecord() }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "record.circle.fill")
                    .symbolRenderingMode(.multicolor)
                    .font(.system(size: 20))
                VStack(alignment: .leading, spacing: 1) {
                    Text("Record a Guide").font(.system(size: 14, weight: .semibold))
                    Text("Click through it and say what you're doing").font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Text("⌥⇧⌘R").font(.system(size: 11).monospacedDigit()).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.glass)
        .keyboardShortcut(.defaultAction)
    }

    private func act(_ action: @escaping @MainActor () -> Void) {
        dismiss()
        Task { @MainActor in action() }
    }
}

/// One recent guide: a small first page, its title and "6 steps · Chrome · today".
private struct RecentRow: View {
    let guide: Guide
    let app: AppModel
    let highlighted: Bool
    let open: () -> Void
    @State private var page: CGImage?

    var body: some View {
        Button(action: open) {
            HStack(spacing: 10) {
                Group {
                    if let page {
                        Image(decorative: page, scale: 1).resizable().interpolation(.high).aspectRatio(contentMode: .fill)
                    } else {
                        QuickTheme.surface
                    }
                }
                .frame(width: 44, height: 32)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(QuickTheme.line))
                VStack(alignment: .leading, spacing: 1) {
                    Text(guide.displayTitle)
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1)
                    Text(GuideCover.detail(guide))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background {
                if highlighted {
                    RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.primary.opacity(0.07))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(guide.displayTitle)
        .task(id: guide.updatedAt) { page = await GuideCover.firstPage(guide, app: app, scale: 0.3) }
    }
}

/// The panel itself: a popover from the menu bar glyph. macOS 26 draws popovers in Liquid Glass.
@MainActor
final class MenuPanel {
    private let popover = NSPopover()
    private unowned let app: AppModel

    init(app: AppModel) {
        self.app = app
        popover.behavior = .transient
        popover.animates = true
    }

    var isShown: Bool { popover.isShown }

    func toggle(from button: NSStatusBarButton) {
        if popover.isShown { popover.performClose(nil); return }
        let host = NSHostingController(rootView: MenuPanelView(app: app) { [weak self] in self?.popover.performClose(nil) })
        host.sizingOptions = [.preferredContentSize]
        popover.contentViewController = host
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    func close() { popover.performClose(nil) }
}
