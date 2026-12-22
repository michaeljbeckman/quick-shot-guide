import Foundation
import Security

// quick-shot-guide-helper: lets an assistant on this Mac read the person's Quick Shot guides.
// A local helper an assistant app (Claude, Cursor, VS Code) starts and talks to over standard input and
// output (the Model Context Protocol). It is sandboxed, reads only the folder Quick Shot Guide shares with it in their
// app group, writes nothing and opens no network connection.

/// The app group is "<team ID>.com.lunarpebble.quickshotguide". The team is read from this helper's own signature, so
/// it is whoever built it. Nil when the build is signed to run locally, which has no team.
func groupID() -> String? {
    var code: SecCode?, still: SecStaticCode?, info: CFDictionary?
    guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
          SecCodeCopyStaticCode(code, [], &still) == errSecSuccess, let still,
          SecCodeCopySigningInformation(still, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
          let team = (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String else { return nil }
    return "\(team).com.lunarpebble.quickshotguide"
}

func guidesFolder() -> URL? {
    guard let group = groupID() else { return nil }
    return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?
        .appending(path: "Guides for assistants", directoryHint: .isDirectory)
}

struct GuideFile { let name: String; let title: String; let summary: String; let url: URL }

/// Each guide is a folder with SKILL.md (front matter: name, description), written by Quick Shot Guide.
func guides() -> [GuideFile] {
    guard let folder = guidesFolder(),
          let dirs = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return [] }
    return dirs.compactMap { dir in
        let md = dir.appending(path: "SKILL.md")
        guard let text = try? String(contentsOf: md, encoding: .utf8) else { return nil }
        var title = dir.lastPathComponent, summary = ""
        for line in text.split(separator: "\n").prefix(12) {
            if line.hasPrefix("description:") { summary = line.dropFirst(12).trimmingCharacters(in: .whitespaces) }
            if line.hasPrefix("# ") { title = String(line.dropFirst(2)) }
        }
        return GuideFile(name: dir.lastPathComponent, title: title, summary: summary, url: md)
    }.sorted { $0.title < $1.title }
}

func reply(_ id: Any?, result: Any) { send(["jsonrpc": "2.0", "id": id ?? NSNull(), "result": result]) }
func fail(_ id: Any?, _ code: Int, _ message: String) { send(["jsonrpc": "2.0", "id": id ?? NSNull(), "error": ["code": code, "message": message]]) }
func send(_ object: [String: Any]) {
    guard let data = try? JSONSerialization.data(withJSONObject: object), var line = String(data: data, encoding: .utf8) else { return }
    line += "\n"
    FileHandle.standardOutput.write(line.data(using: .utf8)!)
}
func text(_ s: String) -> [String: Any] { ["content": [["type": "text", "text": s]]] }

let tools: [[String: Any]] = [
    ["name": "list_guides",
     "description": "List the step-by-step how-to guides the person recorded with Quick Shot Guide on this Mac. Use this when asked to do a task on this computer, to see whether there is a guide for it.",
     "inputSchema": ["type": "object", "properties": [String: Any]()]],
    ["name": "get_guide",
     "description": "Get one Quick Shot guide: its steps, in order, as the person does them, with their notes and warnings. Follow it when doing that task.",
     "inputSchema": ["type": "object", "properties": ["name": ["type": "string", "description": "The guide's name from list_guides."]], "required": ["name"]]],
]

while let line = readLine(strippingNewline: true) {
    guard let data = line.data(using: .utf8),
          let msg = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let method = msg["method"] as? String else { continue }
    let id = msg["id"]
    let params = msg["params"] as? [String: Any] ?? [:]
    switch method {
    case "initialize":
        let version = params["protocolVersion"] as? String ?? "2025-06-18"
        reply(id, result: ["protocolVersion": version,
                           "capabilities": ["tools": [String: Any]()],
                           "serverInfo": ["name": "quick-shot-guide", "version": "1.1"],
                           "instructions": "Guides the person captured with Quick Shot Guide: how tasks are done here. List them, then get the one that fits before doing the task."])
    case "tools/list":
        reply(id, result: ["tools": tools])
    case "tools/call":
        let name = params["name"] as? String ?? ""
        let args = params["arguments"] as? [String: Any] ?? [:]
        switch name {
        case "list_guides":
            let all = guides()
            reply(id, result: text(all.isEmpty
                ? "No guides are shared yet. In Quick Shot Guide, open Settings and connect your assistant."
                : all.map { "- \($0.name): \($0.title)\($0.summary.isEmpty ? "" : " — \($0.summary)")" }.joined(separator: "\n")))
        case "get_guide":
            let want = (args["name"] as? String ?? "").lowercased()
            if let g = guides().first(where: { $0.name.lowercased() == want || $0.title.lowercased() == want }),
               let body = try? String(contentsOf: g.url, encoding: .utf8) {
                reply(id, result: text(body))
            } else {
                reply(id, result: text("No guide called “\(want)”. Use list_guides to see the names."))
            }
        default:
            fail(id, -32601, "Unknown tool \(name)")
        }
    case "ping":
        reply(id, result: [String: Any]())
    default:
        if id != nil { fail(id, -32601, "Method not found: \(method)") }   // notifications get no answer
    }
}
