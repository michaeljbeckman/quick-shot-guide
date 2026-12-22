import AppKit
import SwiftUI
import QuickShotGuideKit

/// Settings, one page: the few choices that matter, in Quick Shot Guide's own look. Everything else (paper, captions,
/// brand, the drag and Markup Only shortcuts, the Dock, background sound, agent guides one by one) is under
/// More Settings, with the same defaults as before. Nothing was taken away; it moved.
struct SimpleSettingsView: View {
    let app: AppModel
    @Bindable var settings: AppSettings
    @State private var folderName = ""
    @State private var agentFolderName = ""

    init(app: AppModel) {
        self.app = app
        self.settings = app.settings
    }

    /// The looks offered as tiles; the rest are in Pick a Look.
    static let looks = [StyleID.clean, StyleID.paper, StyleID.blueprint, StyleID.midnight]

    @State private var showMore = false
    @State private var assistantNotes: [String: String] = [:]

    var body: some View {
        ScrollView {
        VStack(alignment: .leading, spacing: 22) {
            Text("Settings")
                .font(QuickTheme.display(26))
                .foregroundStyle(QuickTheme.text)

            section("Shortcuts") {
                HStack(spacing: 10) {
                    keyChip(String(localized: "Record"), "⌥⇧⌘R")
                    keyChip(String(localized: "One part of the screen"), settings.shortcut.displayString)
                }
            }

            section("How new guides look") {
                HStack(spacing: 10) {
                    ForEach(Self.looks, id: \.self) { id in lookTile(id) }
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                row("Listen when I record", "What you say while recording becomes the words of each step.", isOn: $settings.startListening)
                row("Blur emails, phone numbers and passwords", "Private details are blurred in every new picture, on this Mac.", isOn: $settings.autoBlur)
                row("Keep a PDF of every guide in a folder", "Each guide is saved again as a PDF whenever it changes.", isOn: Binding(
                    get: { settings.autoSave },
                    set: { on in
                        if on && app.autoSaver.folder == nil && !app.autoSaver.chooseFolder() { return }
                        settings.autoSave = on
                        refresh()
                    }))
                if settings.autoSave {
                    folderLine(folderName) { if app.autoSaver.chooseFolder() { refresh() } }
                }
                row("Open Quick Shot Guide when I log in", "Quick Shot Guide waits in the menu bar, ready to record.", isOn: Binding(get: { settings.openAtLogin }, set: { settings.openAtLogin = $0 }))
            }

            section("Use with your assistant") { claudeRow }

            // Everything else, on this same page: one place for settings.
            DisclosureGroup(isExpanded: $showMore) {
                VStack(spacing: 0) {
                    GeneralPane(app: app)
                    CapturePane(app: app)
                    HStack {
                        Text("Your logo, colour and footer on every guide.").font(QuickTheme.body(12)).foregroundStyle(QuickTheme.muted)
                        Spacer()
                        Button(String(localized: "Brand…")) { app.windows.showMoreSettings() }.buttonStyle(.glass)
                    }
                    .padding(.horizontal, 20).padding(.top, 6)
                }
            } label: {
                Text("More: paper, pages, captions, language, sound, your brand")
                    .font(QuickTheme.body(13)).foregroundStyle(QuickTheme.muted)
            }
        }
        .padding(.horizontal, 32)
        .padding(.top, 40)
        .padding(.bottom, 28)
        }
        .frame(width: 600)
        .frame(minHeight: 520, maxHeight: 820)
        .onAppear(perform: refresh)
    }

    /// Use with your assistant: share guides with Quick Shot Guide's helper (no dialog), then add it to each
    /// assistant by that app's own install route. Claude Code's skills folder stays as an extra.
    @ViewBuilder private var claudeRow: some View {
        if Features.assistantHelper { assistantsList } else { skillsFolderRow }
    }

    /// 1.1: Claude Code reads guides from its skills folder; any other assistant gets a copied guide.
    @ViewBuilder private var skillsFolderRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Your assistant can read your guides and follow them when you ask it to do the same task. Quick Shot Guide itself never connects to anything.")
                .font(QuickTheme.body(13)).foregroundStyle(QuickTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Claude Code").font(QuickTheme.body(14)).foregroundStyle(QuickTheme.text)
                    Text(settings.agentBookmark != nil
                         ? String(localized: "Connected: Claude Code can use \(app.agentLink.usableCount) guides. New guides are added as you make them.")
                         : String(localized: "Lets Claude Code follow your guides. macOS asks you to confirm its folder once."))
                        .font(QuickTheme.body(12)).foregroundStyle(QuickTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                if settings.agentBookmark != nil {
                    Button(String(localized: "Disconnect")) { Task { await app.agentLink.stopUsingWithClaude(); refresh() } }.buttonStyle(.glass)
                } else {
                    Button(String(localized: "Connect")) { app.agentLink.useAllWithClaude(); refresh() }.buttonStyle(.glassProminent)
                }
            }
            Text("Any other assistant (ChatGPT, Gemini, Cursor…): right-click a guide in Your Guides › Copy for Any Assistant.")
                .font(QuickTheme.body(12)).foregroundStyle(QuickTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// 1.2: share with Quick Shot Guide's helper, then add it to each assistant by its own install route.
    @ViewBuilder private var assistantsList: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Your assistant can read your guides and follow them when you ask it to do the same task. Quick Shot Guide itself never connects to anything.")
                .font(QuickTheme.body(13)).foregroundStyle(QuickTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
            row("Share my guides with assistants", "Keeps every guide ready for the assistants you add below.", isOn: Binding(
                get: { settings.agentAllGuides },
                set: { on in
                    if on { app.agentLink.shareWithAssistants() } else { Task { await app.agentLink.stopSharing() } }
                }))
            if settings.agentAllGuides {
                ForEach(Assistant.allCases) { a in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(a.name).font(QuickTheme.body(14)).foregroundStyle(QuickTheme.text)
                            Text(assistantNotes[a.id] ?? a.hint).font(QuickTheme.body(12)).foregroundStyle(QuickTheme.muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                        Button(a.action) { assistantNotes[a.id] = a.connect() }.buttonStyle(.glass)
                    }
                }
                Text("ChatGPT, Gemini and assistants on the web: right-click a guide in Your Guides › Copy for Any Assistant.")
                    .font(QuickTheme.body(12)).foregroundStyle(QuickTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func section<Content: View>(_ title: LocalizedStringKey, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(QuickTheme.body(12, .semibold))
                .textCase(.uppercase)
                .kerning(1)
                .foregroundStyle(QuickTheme.muted)
            content()
        }
    }

    private func keyChip(_ label: String, _ keys: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(keys).font(QuickTheme.display(17)).foregroundStyle(QuickTheme.text)
            Text(label).font(QuickTheme.body(12)).foregroundStyle(QuickTheme.muted)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .combine)
    }

    private func lookTile(_ id: String) -> some View {
        let def = Styles.definition(id)
        let chosen = settings.defaultStyleID == id
        return Button {
            settings.defaultStyleID = id
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                RoundedRectangle(cornerRadius: 2).fill(Color(rgba: def.text)).frame(width: 40, height: 5)
                RoundedRectangle(cornerRadius: 3).fill(Color(rgba: def.secondary).opacity(0.35)).frame(height: 26)
                Spacer(minLength: 0)
                Text(def.name).font(QuickTheme.body(12, .semibold)).foregroundStyle(Color(rgba: def.text))
            }
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: 92, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color(rgba: def.page)))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(chosen ? Color.accentColor : QuickTheme.line, lineWidth: chosen ? 3 : 1))
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(def.name)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private func row(_ title: LocalizedStringKey, _ detail: LocalizedStringKey, isOn: Binding<Bool>) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(QuickTheme.body(15)).foregroundStyle(QuickTheme.text)
                Text(detail).font(QuickTheme.body(12)).foregroundStyle(QuickTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 16)
            Toggle(isOn: isOn) { Text(title) }
                .labelsHidden()
                .toggleStyle(.switch)
                .tint(Color.accentColor)
        }
        .padding(.vertical, 7)
    }

    private func folderLine(_ name: String, change: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "folder").foregroundStyle(QuickTheme.muted)
            Text(name).font(QuickTheme.body(13)).foregroundStyle(QuickTheme.muted).lineLimit(1).truncationMode(.middle)
            Spacer()
            Button(String(localized: "Change…"), action: change).buttonStyle(.glass)
        }
        .padding(.bottom, 6)
    }

    private func refresh() {
        folderName = app.autoSaver.folder.map { FileManager.default.displayName(atPath: $0.path) } ?? String(localized: "None")
        agentFolderName = app.agentLink.folder.map { FileManager.default.displayName(atPath: $0.path) } ?? String(localized: "None")
    }
}

extension Color {
    init(rgba: RGBA) { self.init(red: rgba.r, green: rgba.g, blue: rgba.b, opacity: rgba.a) }
}
