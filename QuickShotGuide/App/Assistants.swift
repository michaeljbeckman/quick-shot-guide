import AppKit
import Foundation

/// The assistants Quick Shot Guide can hand its guide helper to, each by that app's own documented install route
/// (checked in their docs Nov 29, 2026). Quick Shot Guide itself connects to nothing: it opens an
/// install link or file the assistant app then asks the person to confirm, or copies a line to paste.
@MainActor
enum Assistant: String, CaseIterable, Identifiable {
    case claudeApp, claudeCode, cursor, vsCode, other

    var id: String { rawValue }

    var name: String {
        switch self {
        case .claudeApp: String(localized: "Claude app")
        case .claudeCode: String(localized: "Claude Code")
        case .cursor: String(localized: "Cursor")
        case .vsCode: String(localized: "VS Code (Copilot)")
        case .other: String(localized: "Another assistant")
        }
    }

    /// What the button does, in a few words.
    var action: String {
        switch self {
        case .claudeApp, .cursor, .vsCode: String(localized: "Add")
        case .claudeCode, .other: String(localized: "Copy Setup")
        }
    }

    /// What happens next, in one line.
    var hint: String {
        switch self {
        case .claudeApp: String(localized: "Claude opens and asks you to install Quick Shot Guide Guides.")
        case .claudeCode: String(localized: "Paste the copied line into Terminal once.")
        case .cursor: String(localized: "Cursor opens and asks you to install it.")
        case .vsCode: String(localized: "VS Code opens and asks you to install it.")
        case .other: String(localized: "Paste the copied setup where your assistant adds tools.")
        }
    }

    static var helper: String { AgentLink.helperPath }

    /// The server entry most assistants take: a command, no arguments (the helper finds the guides itself).
    static var serverJSON: [String: Any] { ["command": helper, "args": [String]()] }

    /// Does it. Returns a short result to show, or an error.
    func connect() -> String {
        switch self {
        case .cursor:
            // cursor://anysphere.cursor-deeplink/mcp/install?name=…&config=<base64 of the server entry>
            guard let data = try? JSONSerialization.data(withJSONObject: Self.serverJSON),
                  let config = data.base64EncodedString().addingPercentEncoding(withAllowedCharacters: .alphanumerics),
                  let url = URL(string: "cursor://anysphere.cursor-deeplink/mcp/install?name=quick-shot-guide&config=\(config)") else { return failed }
            return NSWorkspace.shared.open(url) ? sent : notInstalled
        case .vsCode:
            // vscode:mcp/install?<url-encoded JSON with name, type, command, args>
            var obj = Self.serverJSON
            obj["name"] = "quick-shot-guide"; obj["type"] = "stdio"
            guard let data = try? JSONSerialization.data(withJSONObject: obj), let json = String(data: data, encoding: .utf8),
                  let q = json.addingPercentEncoding(withAllowedCharacters: .alphanumerics),
                  let url = URL(string: "vscode:mcp/install?\(q)") else { return failed }
            return NSWorkspace.shared.open(url) ? sent : notInstalled
        case .claudeApp:
            guard let bundle = try? Self.makeBundle() else { return failed }
            let claude = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.anthropic.claudefordesktop")
            guard let claude else { return notInstalled }
            NSWorkspace.shared.open([bundle], withApplicationAt: claude, configuration: NSWorkspace.OpenConfiguration())
            return sent
        case .claudeCode:
            copy("claude mcp add --transport stdio --scope user quick-shot-guide -- \"\(Self.helper)\"")
            return String(localized: "Copied. Paste it into Terminal and press Return.")
        case .other:
            guard let data = try? JSONSerialization.data(withJSONObject: ["mcpServers": ["quick-shot-guide": Self.serverJSON]], options: [.prettyPrinted, .withoutEscapingSlashes]),
                  let s = String(data: data, encoding: .utf8) else { return failed }
            copy(s)
            return String(localized: "Copied.")
        }
    }

    private var sent: String { String(localized: "Sent to \(name). Confirm there.") }
    private var notInstalled: String { String(localized: "\(name) isn’t on this Mac.") }
    private var failed: String { String(localized: "Quick Shot Guide couldn’t prepare this. Try again.") }

    private func copy(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }

    /// A Claude desktop extension (.mcpb): a zip with manifest.json and the helper inside, the documented
    /// layout (server.type binary, entry point in the bundle).
    static func makeBundle() throws -> URL {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appending(path: "mcpb-\(UUID().uuidString)")
        let root = work.appending(path: "Quick Shot Guide Guides")
        try fm.createDirectory(at: root.appending(path: "server"), withIntermediateDirectories: true)
        try fm.copyItem(at: URL(fileURLWithPath: helper), to: root.appending(path: "server/quick-shot-guide-helper"))
        let manifest: [String: Any] = [
            "manifest_version": "0.3", "name": "quick-shot-guide", "display_name": "Quick Shot Guide Guides", "version": "1.1.0",
            "description": "Lets Claude read the how-to guides you made with Quick Shot Guide and follow them.",
            "author": ["name": "Lunar Pebble LLC"],
            "server": ["type": "binary", "entry_point": "server/quick-shot-guide-helper",
                       "mcp_config": ["command": "${__dirname}/server/quick-shot-guide-helper", "args": [String]()]],
            "tools": [["name": "list_guides", "description": "List your Quick Shot guides."],
                      ["name": "get_guide", "description": "Get one guide's steps."]],
            "compatibility": ["platforms": ["darwin"]],
        ]
        let data = try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .withoutEscapingSlashes])
        try data.write(to: root.appending(path: "manifest.json"))
        let out = work.appending(path: "Quick Shot Guide Guides.mcpb")
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        zip.arguments = ["-c", "-k", root.path, out.path]
        try zip.run()
        zip.waitUntilExit()
        guard zip.terminationStatus == 0 else { throw CocoaError(.fileWriteUnknown) }
        return out
    }
}
