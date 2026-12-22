import Foundation

/// The automatable part of "done" for PowerPoint: every XML part
/// parses, every relationship target exists, and every part has a content type.
public enum PPTXValidator {
    public struct Report: Sendable {
        public var parts: [String]
        public var problems: [String]
        public var slideCount: Int
        public var isValid: Bool { problems.isEmpty }
    }

    public static func validate(_ data: Data) -> Report {
        let entries: [String: Data]
        do {
            entries = try ZipReader.entries(data)
        } catch {
            return Report(parts: [], problems: ["not a readable ZIP: \(error)"], slideCount: 0)
        }
        var problems: [String] = []
        let parts = entries.keys.sorted()

        // 1. Every XML part is well formed.
        for name in parts where name.hasSuffix(".xml") || name.hasSuffix(".rels") {
            guard let xml = entries[name] else { continue }
            let parser = XMLParser(data: xml)
            if !parser.parse() {
                problems.append("\(name) does not parse: \(parser.parserError.map { "\($0)" } ?? "unknown")")
            }
        }

        // 2. Content types.
        var defaults: [String: String] = [:]
        var overrides: [String: String] = [:]
        if let ct = entries["[Content_Types].xml"] {
            let d = ContentTypesDelegate()
            let p = XMLParser(data: ct)
            p.delegate = d
            _ = p.parse()
            defaults = d.defaults
            overrides = d.overrides
        } else {
            problems.append("[Content_Types].xml is missing")
        }
        for name in parts where name != "[Content_Types].xml" {
            // NSString treats "_rels/.rels" as a hidden file with no extension; OOXML treats it as extension "rels".
            let last = name.split(separator: "/").last.map(String.init) ?? name
            let ext = last.split(separator: ".", omittingEmptySubsequences: false).count > 1
                ? String(last.split(separator: ".", omittingEmptySubsequences: false).last ?? "").lowercased() : ""
            if overrides["/" + name] == nil && defaults[ext] == nil {
                problems.append("\(name) has no content type")
            }
        }
        for partName in overrides.keys where entries[String(partName.dropFirst())] == nil {
            problems.append("content type override for missing part \(partName)")
        }

        // 3. Relationship targets exist.
        for name in parts where name.hasSuffix(".rels") {
            guard let xml = entries[name] else { continue }
            let d = RelsDelegate()
            let p = XMLParser(data: xml)
            p.delegate = d
            _ = p.parse()
            // "ppt/slides/_rels/slide1.xml.rels" describes "ppt/slides/slide1.xml".
            let relsDir = (name as NSString).deletingLastPathComponent          // ppt/slides/_rels
            let sourceDir = (relsDir as NSString).deletingLastPathComponent      // ppt/slides
            for (id, target, external) in d.targets where !external {
                let resolved = resolve(target, from: sourceDir)
                if entries[resolved] == nil {
                    problems.append("\(name) \(id) points to missing \(resolved)")
                }
            }
        }

        for required in ["_rels/.rels", "ppt/presentation.xml", "ppt/_rels/presentation.xml.rels",
                         "ppt/slideMasters/slideMaster1.xml", "ppt/slideLayouts/slideLayout1.xml", "ppt/theme/theme1.xml"]
        where entries[required] == nil {
            problems.append("\(required) is missing")
        }

        let slideCount = parts.filter { $0.hasPrefix("ppt/slides/slide") && $0.hasSuffix(".xml") }.count
        return Report(parts: parts, problems: problems, slideCount: slideCount)
    }

    static func resolve(_ target: String, from dir: String) -> String {
        if target.hasPrefix("/") { return String(target.dropFirst()) }
        var components = dir.isEmpty ? [] : dir.split(separator: "/").map(String.init)
        for part in target.split(separator: "/").map(String.init) {
            if part == ".." { if !components.isEmpty { components.removeLast() } }
            else if part != "." { components.append(part) }
        }
        return components.joined(separator: "/")
    }

    /// All text runs in a slide part, in order (tests use it to check captions arrived).
    public static func texts(inSlide xml: Data) -> [String] {
        let d = TextDelegate()
        let p = XMLParser(data: xml)
        p.delegate = d
        _ = p.parse()
        return d.texts
    }
}

private final class ContentTypesDelegate: NSObject, XMLParserDelegate {
    var defaults: [String: String] = [:]
    var overrides: [String: String] = [:]
    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                attributes: [String: String] = [:]) {
        if name == "Default", let e = attributes["Extension"], let t = attributes["ContentType"] { defaults[e.lowercased()] = t }
        if name == "Override", let p = attributes["PartName"], let t = attributes["ContentType"] { overrides[p] = t }
    }
}

private final class RelsDelegate: NSObject, XMLParserDelegate {
    var targets: [(String, String, Bool)] = []
    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                attributes: [String: String] = [:]) {
        if name == "Relationship", let id = attributes["Id"], let t = attributes["Target"] {
            targets.append((id, t, attributes["TargetMode"] == "External"))
        }
    }
}

private final class TextDelegate: NSObject, XMLParserDelegate {
    var texts: [String] = []
    private var inText = false
    private var current = ""
    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                attributes: [String: String] = [:]) {
        if name == "a:t" { inText = true; current = "" }
    }
    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inText { current += string }
    }
    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        if name == "a:t" { inText = false; texts.append(current) }
    }
}
