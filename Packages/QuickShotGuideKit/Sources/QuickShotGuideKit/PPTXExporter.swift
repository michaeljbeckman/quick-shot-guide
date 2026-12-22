import Foundation
import CoreGraphics

/// Writes a PowerPoint (.pptx) package directly as Office Open XML, from the same
/// slide layout the preview uses. Text is real, editable text; shapes are real shapes.
public enum PPTXExporter {
    public static let emuPerPoint = 12_700
    public static let slideWidthEMU = 12_192_000
    public static let slideHeightEMU = 6_858_000

    static let nsA = "http://schemas.openxmlformats.org/drawingml/2006/main"
    static let nsR = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
    static let nsP = "http://schemas.openxmlformats.org/presentationml/2006/main"
    static let relNS = "http://schemas.openxmlformats.org/package/2006/relationships"
    static let relBase = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
    static let header = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n"

    public static func slides(_ input: ExportInput) -> [LaidOutPage] {
        LayoutEngine.slides(for: input.guide, options: input.layoutOptions)
    }

    public static func write(_ input: ExportInput, to url: URL) throws {
        try data(input).write(to: url, options: .atomic)
    }

    public static func data(_ input: ExportInput) throws -> Data {
        let slides = slides(input)
        var zip = ZipWriter(date: input.date)
        var media: [(name: String, data: Data)] = []

        func addMedia(_ image: CGImage) -> String? {
            guard let png = ImageProcessing.pngData(image) else { return nil }
            let name = "image\(media.count + 1).png"
            media.append((name, png))
            return name
        }

        // Blueprint grid: one background image, shared by every slide.
        var gridMedia: String?
        if let grid = input.style.grid, let image = gridImage(page: input.style.page, color: grid, spacing: input.style.gridSpacing) {
            gridMedia = addMedia(image)
        }
        var logoMedia: String?
        if let logo = input.logo { logoMedia = addMedia(logo) }

        var slideXML: [String] = []
        var slideRels: [String] = []
        for slide in slides {
            var rels: [(id: String, type: String, target: String)] = [
                ("rId1", "\(relBase)/slideLayout", "../slideLayouts/slideLayout1.xml"),
            ]
            func rel(forMedia name: String) -> String {
                if let existing = rels.first(where: { $0.target == "../media/\(name)" }) { return existing.id }
                let id = "rId\(rels.count + 1)"
                rels.append((id, "\(relBase)/image", "../media/\(name)"))
                return id
            }
            var shapes: [String] = []
            var shapeID = 2
            func nextID() -> Int { defer { shapeID += 1 }; return shapeID }

            for element in slide.elements {
                switch element {
                case .grid:
                    continue // drawn as the slide background
                case .rect(let r, let fill, let stroke, let lw, let radius):
                    shapes.append(shapeXML(id: nextID(), name: "Panel", frame: r, geometry: radius > 0 ? "roundRect" : "rect",
                                           radius: radius, fill: fill, stroke: stroke, lineWidth: lw))
                case .ellipse(let r, let fill, let stroke, let lw):
                    shapes.append(shapeXML(id: nextID(), name: "Badge", frame: r, geometry: "ellipse", radius: 0,
                                           fill: fill, stroke: stroke, lineWidth: lw))
                case .line(let a, let b, let color, let width):
                    shapes.append(lineXML(id: nextID(), from: a, to: b, color: color, width: width))
                case .arrow(let a, let b, let color, let width):
                    shapes.append(arrowXML(id: nextID(), from: a, to: b, color: color, width: width))
                case .text(let t):
                    shapes.append(textXML(id: nextID(), box: t))
                case .image(let box):
                    guard let img = input.exportImage(box), let name = addMedia(img) else { continue }
                    shapes.append(pictureXML(id: nextID(), name: "Screenshot \(box.stepIndex + 1)", rel: rel(forMedia: name),
                                             frame: box.frame, radius: box.cornerRadius, border: box.borderColor,
                                             borderWidth: box.borderWidth))
                case .logo(let r):
                    guard let name = logoMedia, let logo = input.logo else { continue }
                    let fitted = LayoutEngine.fit(CGSize(width: logo.width, height: logo.height), maxWidth: r.width, maxHeight: r.height, allowEnlarge: true)
                    let fr = CGRect(x: r.maxX - fitted.width, y: r.minY, width: fitted.width, height: fitted.height)
                    shapes.append(pictureXML(id: nextID(), name: "Logo", rel: rel(forMedia: name), frame: fr, radius: 0,
                                             border: nil, borderWidth: 0))
                }
            }
            let background: String
            if let gridMedia {
                background = "<p:bg><p:bgPr><a:blipFill dpi=\"0\" rotWithShape=\"1\"><a:blip r:embed=\"\(rel(forMedia: gridMedia))\"/><a:srcRect/><a:stretch><a:fillRect/></a:stretch></a:blipFill><a:effectLst/></p:bgPr></p:bg>"
            } else {
                background = "<p:bg><p:bgPr><a:solidFill><a:srgbClr val=\"\(slide.background.hex)\"/></a:solidFill><a:effectLst/></p:bgPr></p:bg>"
            }
            slideXML.append(header + "<p:sld xmlns:a=\"\(nsA)\" xmlns:r=\"\(nsR)\" xmlns:p=\"\(nsP)\"><p:cSld>\(background)<p:spTree>\(groupProps)\(shapes.joined())</p:spTree></p:cSld><p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sld>")
            slideRels.append(relationships(rels))
        }

        let n = slides.count
        // [Content_Types].xml goes first, as Office expects.
        zip.add("[Content_Types].xml", contentTypes(slideCount: n))
        zip.add("_rels/.rels", relationships([
            ("rId1", "\(relBase)/officeDocument", "ppt/presentation.xml"),
            ("rId2", "http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties", "docProps/core.xml"),
            ("rId3", "\(relBase)/extended-properties", "docProps/app.xml"),
        ]))
        zip.add("docProps/core.xml", coreXML(title: input.guide.displayTitle, date: input.date))
        zip.add("docProps/app.xml", appXML(slideCount: n))
        zip.add("ppt/presentation.xml", presentationXML(slideCount: n))
        var presRels: [(String, String, String)] = [("rId1", "\(relBase)/slideMaster", "slideMasters/slideMaster1.xml")]
        for i in 0..<n { presRels.append(("rId\(i + 2)", "\(relBase)/slide", "slides/slide\(i + 1).xml")) }
        presRels.append(("rId\(n + 2)", "\(relBase)/presProps", "presProps.xml"))
        presRels.append(("rId\(n + 3)", "\(relBase)/viewProps", "viewProps.xml"))
        presRels.append(("rId\(n + 4)", "\(relBase)/theme", "theme/theme1.xml"))
        presRels.append(("rId\(n + 5)", "\(relBase)/tableStyles", "tableStyles.xml"))
        zip.add("ppt/_rels/presentation.xml.rels", relationships(presRels))
        zip.add("ppt/presProps.xml", header + "<p:presentationPr xmlns:a=\"\(nsA)\" xmlns:r=\"\(nsR)\" xmlns:p=\"\(nsP)\"/>")
        zip.add("ppt/viewProps.xml", header + "<p:viewPr xmlns:a=\"\(nsA)\" xmlns:r=\"\(nsR)\" xmlns:p=\"\(nsP)\"><p:normalViewPr><p:restoredLeft sz=\"15620\"/><p:restoredTop sz=\"94660\"/></p:normalViewPr><p:gridSpacing cx=\"76200\" cy=\"76200\"/></p:viewPr>")
        zip.add("ppt/tableStyles.xml", header + "<a:tblStyleLst xmlns:a=\"\(nsA)\" def=\"{5C22544A-7EE6-4342-B048-85BDC9FD1C3A}\"/>")
        zip.add("ppt/slideMasters/slideMaster1.xml", masterXML)
        zip.add("ppt/slideMasters/_rels/slideMaster1.xml.rels", relationships([
            ("rId1", "\(relBase)/slideLayout", "../slideLayouts/slideLayout1.xml"),
            ("rId2", "\(relBase)/theme", "../theme/theme1.xml"),
        ]))
        zip.add("ppt/slideLayouts/slideLayout1.xml", layoutXML)
        zip.add("ppt/slideLayouts/_rels/slideLayout1.xml.rels", relationships([
            ("rId1", "\(relBase)/slideMaster", "../slideMasters/slideMaster1.xml"),
        ]))
        zip.add("ppt/theme/theme1.xml", themeXML(headingFace: input.style.pptxHeadingFace, bodyFace: input.style.pptxBodyFace))
        for (i, xml) in slideXML.enumerated() {
            zip.add("ppt/slides/slide\(i + 1).xml", xml)
            zip.add("ppt/slides/_rels/slide\(i + 1).xml.rels", slideRels[i])
        }
        for m in media { zip.add("ppt/media/\(m.name)", m.data) }
        return zip.finish()
    }

    // MARK: Parts

    static func emu(_ pt: CGFloat) -> Int { Int((pt * CGFloat(emuPerPoint)).rounded()) }

    static func xfrm(_ r: CGRect) -> String {
        "<a:xfrm><a:off x=\"\(emu(r.minX))\" y=\"\(emu(r.minY))\"/><a:ext cx=\"\(max(1, emu(r.width)))\" cy=\"\(max(1, emu(r.height)))\"/></a:xfrm>"
    }

    static func fillXML(_ fill: RGBA?) -> String {
        fill.map { "<a:solidFill>\(colorXML($0))</a:solidFill>" } ?? "<a:noFill/>"
    }

    /// A colour, with its transparency when it has one.
    static func colorXML(_ c: RGBA) -> String {
        c.a >= 0.999 ? "<a:srgbClr val=\"\(c.hex)\"/>" : "<a:srgbClr val=\"\(c.hex)\"><a:alpha val=\"\(Int((c.a * 100_000).rounded()))\"/></a:srgbClr>"
    }

    /// An arrow: a straight connector with a triangle head at `b`, flipped so it points the right way.
    static func arrowXML(id: Int, from a: CGPoint, to b: CGPoint, color: RGBA, width: CGFloat) -> String {
        let r = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
        let flips = (b.x < a.x ? " flipH=\"1\"" : "") + (b.y < a.y ? " flipV=\"1\"" : "")
        let ext = "<a:xfrm\(flips)><a:off x=\"\(emu(r.minX))\" y=\"\(emu(r.minY))\"/><a:ext cx=\"\(emu(r.width))\" cy=\"\(emu(r.height))\"/></a:xfrm>"
        let ln = "<a:ln w=\"\(emu(width))\" cap=\"rnd\"><a:solidFill>\(colorXML(color))</a:solidFill><a:round/><a:tailEnd type=\"triangle\" w=\"med\" len=\"med\"/></a:ln>"
        return "<p:cxnSp><p:nvCxnSpPr><p:cNvPr id=\"\(id)\" name=\"Arrow \(id)\"/><p:cNvCxnSpPr/><p:nvPr/></p:nvCxnSpPr><p:spPr>\(ext)<a:prstGeom prst=\"straightConnector1\"><a:avLst/></a:prstGeom>\(ln)</p:spPr></p:cxnSp>"
    }

    static func lineXML(_ color: RGBA?, width: CGFloat) -> String {
        guard let color, width > 0 else { return "<a:ln><a:noFill/></a:ln>" }
        return "<a:ln w=\"\(emu(width))\"><a:solidFill><a:srgbClr val=\"\(color.hex)\"/></a:solidFill></a:ln>"
    }

    static func geometry(_ prst: String, radius: CGFloat, frame: CGRect) -> String {
        if prst == "roundRect" {
            let minSide = max(1, min(frame.width, frame.height))
            let adj = Int(min(50_000, radius / minSide * 100_000))
            return "<a:prstGeom prst=\"roundRect\"><a:avLst><a:gd name=\"adj\" fmla=\"val \(adj)\"/></a:avLst></a:prstGeom>"
        }
        return "<a:prstGeom prst=\"\(prst)\"><a:avLst/></a:prstGeom>"
    }

    static func shapeXML(id: Int, name: String, frame: CGRect, geometry prst: String, radius: CGFloat,
                         fill: RGBA?, stroke: RGBA?, lineWidth: CGFloat) -> String {
        "<p:sp><p:nvSpPr><p:cNvPr id=\"\(id)\" name=\"\(name) \(id)\"/><p:cNvSpPr/><p:nvPr/></p:nvSpPr><p:spPr>\(xfrm(frame))\(geometry(prst, radius: radius, frame: frame))\(fillXML(fill))\(lineXML(stroke, width: lineWidth))</p:spPr></p:sp>"
    }

    static func lineXML(id: Int, from a: CGPoint, to b: CGPoint, color: RGBA, width: CGFloat) -> String {
        let r = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
        let ext = "<a:xfrm><a:off x=\"\(emu(r.minX))\" y=\"\(emu(r.minY))\"/><a:ext cx=\"\(emu(r.width))\" cy=\"\(emu(r.height))\"/></a:xfrm>"
        return "<p:cxnSp><p:nvCxnSpPr><p:cNvPr id=\"\(id)\" name=\"Rule \(id)\"/><p:cNvCxnSpPr/><p:nvPr/></p:nvCxnSpPr><p:spPr>\(ext)<a:prstGeom prst=\"line\"><a:avLst/></a:prstGeom>\(lineXML(color, width: width))</p:spPr></p:cxnSp>"
    }

    static func textXML(id: Int, box t: TextBox) -> String {
        let algn = switch t.alignment { case .left: "l"; case .center: "ctr"; case .right: "r" }
        let anchor = t.centeredVertically ? "ctr" : "t"
        let bold = t.weight == .regular ? "" : " b=\"1\""
        let size = Int((t.size * 100).rounded())
        let face = escape(t.family.pptxFace)
        let paragraphs = t.string.components(separatedBy: "\n").map { line in
            "<a:p><a:pPr algn=\"\(algn)\"/><a:r><a:rPr lang=\"en-US\" sz=\"\(size)\"\(bold) dirty=\"0\"><a:solidFill><a:srgbClr val=\"\(t.color.hex)\"/></a:solidFill><a:latin typeface=\"\(face)\"/><a:cs typeface=\"\(face)\"/></a:rPr><a:t>\(escape(line))</a:t></a:r></a:p>"
        }.joined()
        // Text boxes get a little more height than measured: PowerPoint's line height differs from Core Text's.
        let frame = CGRect(x: t.frame.minX, y: t.frame.minY, width: t.frame.width, height: t.frame.height * 1.15)
        return "<p:sp><p:nvSpPr><p:cNvPr id=\"\(id)\" name=\"\(t.role.rawValue.capitalized) \(id)\"/><p:cNvSpPr txBox=\"1\"/><p:nvPr/></p:nvSpPr><p:spPr>\(xfrm(frame))<a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom><a:noFill/></p:spPr><p:txBody><a:bodyPr wrap=\"square\" lIns=\"0\" tIns=\"0\" rIns=\"0\" bIns=\"0\" anchor=\"\(anchor)\" rtlCol=\"0\"><a:noAutofit/></a:bodyPr><a:lstStyle/>\(paragraphs)</p:txBody></p:sp>"
    }

    static func pictureXML(id: Int, name: String, rel: String, frame: CGRect, radius: CGFloat, border: RGBA?, borderWidth: CGFloat) -> String {
        "<p:pic><p:nvPicPr><p:cNvPr id=\"\(id)\" name=\"\(escape(name))\"/><p:cNvPicPr><a:picLocks noChangeAspect=\"1\"/></p:cNvPicPr><p:nvPr/></p:nvPicPr><p:blipFill><a:blip r:embed=\"\(rel)\"/><a:stretch><a:fillRect/></a:stretch></p:blipFill><p:spPr>\(xfrm(frame))\(geometry(radius > 0 ? "roundRect" : "rect", radius: radius, frame: frame))\(lineXML(border, width: borderWidth))</p:spPr></p:pic>"
    }

    static let groupProps = "<p:nvGrpSpPr><p:cNvPr id=\"1\" name=\"\"/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr><a:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"0\" cy=\"0\"/><a:chOff x=\"0\" y=\"0\"/><a:chExt cx=\"0\" cy=\"0\"/></a:xfrm></p:grpSpPr>"

    static func relationships(_ rels: [(id: String, type: String, target: String)]) -> String {
        header + "<Relationships xmlns=\"\(relNS)\">" + rels.map {
            "<Relationship Id=\"\($0.id)\" Type=\"\($0.type)\" Target=\"\(escape($0.target))\"/>"
        }.joined() + "</Relationships>"
    }

    static func contentTypes(slideCount: Int) -> String {
        let pml = "application/vnd.openxmlformats-officedocument.presentationml"
        var s = header + "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">"
        s += "<Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/>"
        s += "<Default Extension=\"xml\" ContentType=\"application/xml\"/>"
        s += "<Default Extension=\"png\" ContentType=\"image/png\"/>"
        s += "<Override PartName=\"/ppt/presentation.xml\" ContentType=\"\(pml).presentation.main+xml\"/>"
        s += "<Override PartName=\"/ppt/slideMasters/slideMaster1.xml\" ContentType=\"\(pml).slideMaster+xml\"/>"
        s += "<Override PartName=\"/ppt/slideLayouts/slideLayout1.xml\" ContentType=\"\(pml).slideLayout+xml\"/>"
        for i in 0..<slideCount {
            s += "<Override PartName=\"/ppt/slides/slide\(i + 1).xml\" ContentType=\"\(pml).slide+xml\"/>"
        }
        s += "<Override PartName=\"/ppt/presProps.xml\" ContentType=\"\(pml).presProps+xml\"/>"
        s += "<Override PartName=\"/ppt/viewProps.xml\" ContentType=\"\(pml).viewProps+xml\"/>"
        s += "<Override PartName=\"/ppt/tableStyles.xml\" ContentType=\"\(pml).tableStyles+xml\"/>"
        s += "<Override PartName=\"/ppt/theme/theme1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.theme+xml\"/>"
        s += "<Override PartName=\"/docProps/core.xml\" ContentType=\"application/vnd.openxmlformats-package.core-properties+xml\"/>"
        s += "<Override PartName=\"/docProps/app.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.extended-properties+xml\"/>"
        return s + "</Types>"
    }

    static func coreXML(title: String, date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        let d = f.string(from: date)
        return header + "<cp:coreProperties xmlns:cp=\"http://schemas.openxmlformats.org/package/2006/metadata/core-properties\" xmlns:dc=\"http://purl.org/dc/elements/1.1/\" xmlns:dcterms=\"http://purl.org/dc/terms/\" xmlns:dcmitype=\"http://purl.org/dc/dcmitype/\" xmlns:xsi=\"http://www.w3.org/2001/XMLSchema-instance\"><dc:title>\(escape(title))</dc:title><dc:creator>Quick Shot Guide</dc:creator><cp:lastModifiedBy>Quick Shot Guide</cp:lastModifiedBy><dcterms:created xsi:type=\"dcterms:W3CDTF\">\(d)</dcterms:created><dcterms:modified xsi:type=\"dcterms:W3CDTF\">\(d)</dcterms:modified></cp:coreProperties>"
    }

    static func appXML(slideCount: Int) -> String {
        header + "<Properties xmlns=\"http://schemas.openxmlformats.org/officeDocument/2006/extended-properties\" xmlns:vt=\"http://schemas.openxmlformats.org/officeDocument/2006/docPropsVTypes\"><Application>Quick Shot Guide</Application><PresentationFormat>Widescreen</PresentationFormat><Slides>\(slideCount)</Slides></Properties>"
    }

    static func presentationXML(slideCount: Int) -> String {
        var ids = ""
        for i in 0..<slideCount { ids += "<p:sldId id=\"\(256 + i)\" r:id=\"rId\(i + 2)\"/>" }
        return header + "<p:presentation xmlns:a=\"\(nsA)\" xmlns:r=\"\(nsR)\" xmlns:p=\"\(nsP)\" saveSubsetFonts=\"1\"><p:sldMasterIdLst><p:sldMasterId id=\"2147483648\" r:id=\"rId1\"/></p:sldMasterIdLst><p:sldIdLst>\(ids)</p:sldIdLst><p:sldSz cx=\"\(slideWidthEMU)\" cy=\"\(slideHeightEMU)\"/><p:notesSz cx=\"6858000\" cy=\"9144000\"/><p:defaultTextStyle><a:defPPr><a:defRPr lang=\"en-US\"/></a:defPPr></p:defaultTextStyle></p:presentation>"
    }

    static var masterXML: String {
        let level = "<a:lvl1pPr><a:defRPr sz=\"1800\"><a:solidFill><a:schemeClr val=\"tx1\"/></a:solidFill><a:latin typeface=\"+mn-lt\"/></a:defRPr></a:lvl1pPr>"
        return header + "<p:sldMaster xmlns:a=\"\(nsA)\" xmlns:r=\"\(nsR)\" xmlns:p=\"\(nsP)\"><p:cSld><p:bg><p:bgRef idx=\"1001\"><a:schemeClr val=\"bg1\"/></p:bgRef></p:bg><p:spTree>\(groupProps)</p:spTree></p:cSld><p:clrMap bg1=\"lt1\" tx1=\"dk1\" bg2=\"lt2\" tx2=\"dk2\" accent1=\"accent1\" accent2=\"accent2\" accent3=\"accent3\" accent4=\"accent4\" accent5=\"accent5\" accent6=\"accent6\" hlink=\"hlink\" folHlink=\"folHlink\"/><p:sldLayoutIdLst><p:sldLayoutId id=\"2147483649\" r:id=\"rId1\"/></p:sldLayoutIdLst><p:txStyles><p:titleStyle>\(level)</p:titleStyle><p:bodyStyle>\(level)</p:bodyStyle><p:otherStyle>\(level)</p:otherStyle></p:txStyles></p:sldMaster>"
    }

    static var layoutXML: String {
        header + "<p:sldLayout xmlns:a=\"\(nsA)\" xmlns:r=\"\(nsR)\" xmlns:p=\"\(nsP)\" type=\"blank\" preserve=\"1\"><p:cSld name=\"Blank\"><p:spTree>\(groupProps)</p:spTree></p:cSld><p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sldLayout>"
    }

    static func themeXML(headingFace: String, bodyFace: String) -> String {
        func clr(_ name: String, _ hex: String) -> String { "<a:\(name)><a:srgbClr val=\"\(hex)\"/></a:\(name)>" }
        let colors = clr("dk1", "111114") + clr("lt1", "FFFFFF") + clr("dk2", "1F2937") + clr("lt2", "F3F4F6")
            + clr("accent1", "2F6FEB") + clr("accent2", "7CA8FF") + clr("accent3", "1F5FBF") + clr("accent4", "5C5C62")
            + clr("accent5", "AEB4C6") + clr("accent6", "0E1424") + clr("hlink", "2F6FEB") + clr("folHlink", "7C3AED")
        func font(_ face: String) -> String { "<a:latin typeface=\"\(escape(face))\"/><a:ea typeface=\"\"/><a:cs typeface=\"\"/>" }
        let solid = "<a:solidFill><a:schemeClr val=\"phClr\"/></a:solidFill>"
        let fills = solid + solid + solid
        let lines = (1...3).map { "<a:ln w=\"\(6350 * $0)\"><a:solidFill><a:schemeClr val=\"phClr\"/></a:solidFill></a:ln>" }.joined()
        let effects = "<a:effectStyle><a:effectLst/></a:effectStyle><a:effectStyle><a:effectLst/></a:effectStyle><a:effectStyle><a:effectLst/></a:effectStyle>"
        return header + "<a:theme xmlns:a=\"\(nsA)\" name=\"Quick Shot Guide\"><a:themeElements><a:clrScheme name=\"Quick Shot Guide\">\(colors)</a:clrScheme><a:fontScheme name=\"Quick Shot Guide\"><a:majorFont>\(font(headingFace))</a:majorFont><a:minorFont>\(font(bodyFace))</a:minorFont></a:fontScheme><a:fmtScheme name=\"Quick Shot Guide\"><a:fillStyleLst>\(fills)</a:fillStyleLst><a:lnStyleLst>\(lines)</a:lnStyleLst><a:effectStyleLst>\(effects)</a:effectStyleLst><a:bgFillStyleLst>\(fills)</a:bgFillStyleLst></a:fmtScheme></a:themeElements><a:objectDefaults/><a:extraClrSchemeLst/></a:theme>"
    }

    /// The Blueprint grid drawn once at 2x as the slide background.
    static func gridImage(page: RGBA, color: RGBA, spacing: CGFloat) -> CGImage? {
        let size = LayoutEngine.slideSize
        let bg = LaidOutPage(size: size, background: page,
                             elements: [.grid(CGRect(origin: .zero, size: size), color: color, spacing: spacing)], stepIndices: [])
        return PageImage.render(bg, scale: 2, image: { _ in nil }, logo: nil)
    }

    /// Escapes text for XML and drops characters XML 1.0 does not allow.
    public static func escape(_ s: String) -> String {
        var out = ""
        out.reserveCapacity(s.count)
        for scalar in s.unicodeScalars {
            switch scalar {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "'": out += "&apos;"
            default:
                let v = scalar.value
                if v == 0x9 || v == 0xA || v == 0xD || (0x20...0xD7FF).contains(v) || (0xE000...0xFFFD).contains(v) || v >= 0x10000 {
                    out.unicodeScalars.append(scalar)
                }
            }
        }
        return out
    }
}
