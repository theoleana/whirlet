import CoreGraphics
import Foundation

/// Writes a PowerPoint file in which every slide is one picture with notes. Follows ECMA-376, the published format.
struct Presentation {
    private var zip = ZipFile()
    private var count = 0
    /// In PowerPoint's unit: 12700 to a point.
    private let width: Int, height: Int

    /// All slides of a presentation have the same size.
    init(slideSize: CGSize) {
        // PowerPoint takes 1 to 56 inches.
        let least = 914_400.0, most = 51_206_400.0
        let long = Double(max(slideSize.width, slideSize.height, 1)) * 12700, short = Double(max(min(slideSize.width, slideSize.height), 1)) * 12700
        let scale = min(max(1, least / short), most / long)
        func side(_ length: CGFloat) -> Int { Int(min(max(Double(length) * 12700 * scale, least), most).rounded()) }
        (width, height) = (side(slideSize.width), side(slideSize.height))
    }

    /// A page of another shape is put in the middle, as large as fits.
    mutating func add(_ picture: Data, type: String, size: CGSize, notes: String) throws {
        count += 1
        let scale = min(Double(width) / size.width, Double(height) / size.height)
        let wide = min(width, Int((size.width * scale).rounded())), high = min(height, Int((size.height * scale).rounded()))
        try zip.add("ppt/media/image\(count).\(type)", picture)
        try add("ppt/slides/slide\(count).xml", """
            <p:sld \(Self.spaces)><p:cSld><p:spTree>\(Self.noGroup)<p:pic><p:nvPicPr><p:cNvPr id="2" name="Page \(count)" descr="Page \(count)"/><p:cNvPicPr><a:picLocks noChangeAspect="1"/></p:cNvPicPr><p:nvPr/></p:nvPicPr>\
            <p:blipFill><a:blip r:embed="rId2"/><a:stretch><a:fillRect/></a:stretch></p:blipFill>\
            <p:spPr><a:xfrm><a:off x="\((width - wide) / 2)" y="\((height - high) / 2)"/><a:ext cx="\(wide)" cy="\(high)"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></p:spPr></p:pic>\
            </p:spTree></p:cSld><p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sld>
            """)
        try relations("ppt/slides/slide\(count).xml", [("slideLayout", "../slideLayouts/slideLayout1.xml"), ("image", "../media/image\(count).\(type)"),
                                                      ("notesSlide", "../notesSlides/notesSlide\(count).xml")])
        let paragraphs = notes.components(separatedBy: .newlines).map { line in
            let text = Self.escaped(line)
            return text.isEmpty ? "<a:p/>" : "<a:p><a:r><a:rPr lang=\"en-GB\"/><a:t>\(text)</a:t></a:r></a:p>"
        }.joined()
        try add("ppt/notesSlides/notesSlide\(count).xml", """
            <p:notes \(Self.spaces)><p:cSld><p:spTree>\(Self.noGroup)\
            <p:sp><p:nvSpPr><p:cNvPr id="2" name="Slide"/><p:cNvSpPr><a:spLocks noGrp="1" noRot="1" noChangeAspect="1"/></p:cNvSpPr><p:nvPr><p:ph type="sldImg"/></p:nvPr></p:nvSpPr><p:spPr/></p:sp>\
            <p:sp><p:nvSpPr><p:cNvPr id="3" name="Notes"/><p:cNvSpPr><a:spLocks noGrp="1"/></p:cNvSpPr><p:nvPr><p:ph type="body" idx="1"/></p:nvPr></p:nvSpPr><p:spPr/>\
            <p:txBody><a:bodyPr/><a:lstStyle/>\(paragraphs)</p:txBody></p:sp>\
            </p:spTree></p:cSld><p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:notes>
            """)
        try relations("ppt/notesSlides/notesSlide\(count).xml", [("notesMaster", "../notesMasters/notesMaster1.xml"), ("slide", "../slides/slide\(count).xml")])
    }

    mutating func finish() throws -> Data {
        let numbers = count == 0 ? [] : Array(1...count)
        let kind = "application/vnd.openxmlformats-officedocument.presentationml."
        var parts = [("ppt/presentation.xml", kind + "presentation.main+xml"), ("ppt/slideMasters/slideMaster1.xml", kind + "slideMaster+xml"),
                     ("ppt/slideLayouts/slideLayout1.xml", kind + "slideLayout+xml"), ("ppt/notesMasters/notesMaster1.xml", kind + "notesMaster+xml"),
                     ("ppt/theme/theme1.xml", "application/vnd.openxmlformats-officedocument.theme+xml"),
                     ("ppt/theme/theme2.xml", "application/vnd.openxmlformats-officedocument.theme+xml")]
        for number in numbers {
            parts.append(("ppt/slides/slide\(number).xml", kind + "slide+xml"))
            parts.append(("ppt/notesSlides/notesSlide\(number).xml", kind + "notesSlide+xml"))
        }
        try add("[Content_Types].xml", """
            <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>\
            <Default Extension="xml" ContentType="application/xml"/><Default Extension="png" ContentType="image/png"/><Default Extension="jpg" ContentType="image/jpeg"/>\
            \(parts.map { "<Override PartName=\"/\($0.0)\" ContentType=\"\($0.1)\"/>" }.joined())</Types>
            """)
        try relations("", [("officeDocument", "ppt/presentation.xml")])

        try add("ppt/presentation.xml", """
            <p:presentation \(Self.spaces)><p:sldMasterIdLst><p:sldMasterId id="2147483648" r:id="rId1"/></p:sldMasterIdLst><p:notesMasterIdLst><p:notesMasterId r:id="rId2"/></p:notesMasterIdLst>\
            <p:sldIdLst>\(numbers.map { "<p:sldId id=\"\(255 + $0)\" r:id=\"rId\($0 + 3)\"/>" }.joined())</p:sldIdLst>\
            <p:sldSz cx="\(width)" cy="\(height)"/><p:notesSz cx="6858000" cy="9144000"/></p:presentation>
            """)
        try relations("ppt/presentation.xml", [("slideMaster", "slideMasters/slideMaster1.xml"), ("notesMaster", "notesMasters/notesMaster1.xml"), ("theme", "theme/theme1.xml")]
            + numbers.map { ("slide", "slides/slide\($0).xml") })

        let colours = "<p:clrMap bg1=\"lt1\" tx1=\"dk1\" bg2=\"lt2\" tx2=\"dk2\" accent1=\"accent1\" accent2=\"accent2\" accent3=\"accent3\" accent4=\"accent4\" accent5=\"accent5\" accent6=\"accent6\" hlink=\"hlink\" folHlink=\"folHlink\"/>"
        let white = "<p:bg><p:bgPr><a:solidFill><a:srgbClr val=\"FFFFFF\"/></a:solidFill><a:effectLst/></p:bgPr></p:bg>"
        try add("ppt/slideMasters/slideMaster1.xml", """
            <p:sldMaster \(Self.spaces)><p:cSld>\(white)<p:spTree>\(Self.noGroup)</p:spTree></p:cSld>\(colours)\
            <p:sldLayoutIdLst><p:sldLayoutId id="2147483649" r:id="rId1"/></p:sldLayoutIdLst><p:txStyles><p:titleStyle/><p:bodyStyle/><p:otherStyle/></p:txStyles></p:sldMaster>
            """)
        try relations("ppt/slideMasters/slideMaster1.xml", [("slideLayout", "../slideLayouts/slideLayout1.xml"), ("theme", "../theme/theme1.xml")])
        try add("ppt/slideLayouts/slideLayout1.xml", """
            <p:sldLayout \(Self.spaces) type="blank" preserve="1"><p:cSld name="Blank"><p:spTree>\(Self.noGroup)</p:spTree></p:cSld><p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sldLayout>
            """)
        try relations("ppt/slideLayouts/slideLayout1.xml", [("slideMaster", "../slideMasters/slideMaster1.xml")])

        // The slide on the upper half of the notes page, in its own shape.
        let scale = min(5_486_400 / Double(width), 3_886_200 / Double(height)), wide = Int(Double(width) * scale), high = Int(Double(height) * scale)
        try add("ppt/notesMasters/notesMaster1.xml", """
            <p:notesMaster \(Self.spaces)><p:cSld>\(white)<p:spTree>\(Self.noGroup)\
            <p:sp><p:nvSpPr><p:cNvPr id="2" name="Slide"/><p:cNvSpPr><a:spLocks noGrp="1" noRot="1" noChangeAspect="1"/></p:cNvSpPr><p:nvPr><p:ph type="sldImg" idx="2"/></p:nvPr></p:nvSpPr>\
            <p:spPr><a:xfrm><a:off x="\((6_858_000 - wide) / 2)" y="457200"/><a:ext cx="\(wide)" cy="\(high)"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom><a:noFill/><a:ln w="12700"><a:solidFill><a:prstClr val="black"/></a:solidFill></a:ln></p:spPr></p:sp>\
            <p:sp><p:nvSpPr><p:cNvPr id="3" name="Notes"/><p:cNvSpPr><a:spLocks noGrp="1"/></p:cNvSpPr><p:nvPr><p:ph type="body" sz="quarter" idx="3"/></p:nvPr></p:nvSpPr>\
            <p:spPr><a:xfrm><a:off x="685800" y="4572000"/><a:ext cx="5486400" cy="4114800"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></p:spPr>\
            <p:txBody><a:bodyPr/><a:lstStyle/><a:p><a:endParaRPr lang="en-GB"/></a:p></p:txBody></p:sp></p:spTree></p:cSld>\(colours)\
            <p:notesStyle><a:lvl1pPr marL="0" algn="l"><a:defRPr sz="1200"><a:solidFill><a:schemeClr val="tx1"/></a:solidFill><a:latin typeface="+mn-lt"/></a:defRPr></a:lvl1pPr></p:notesStyle></p:notesMaster>
            """)
        try relations("ppt/notesMasters/notesMaster1.xml", [("theme", "../theme/theme2.xml")])
        for number in 1...2 { try add("ppt/theme/theme\(number).xml", Self.theme) }
        return zip.finish()
    }

    // MARK: Parts

    private mutating func add(_ path: String, _ xml: String) throws {
        try zip.add(path, Data(("<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n" + xml).utf8))
    }

    /// What a part refers to, numbered rId1, rId2 and so on.
    private mutating func relations(_ part: String, _ targets: [(type: String, target: String)]) throws {
        let folder = (part as NSString).deletingLastPathComponent, name = (part as NSString).lastPathComponent
        let list = targets.enumerated().map {
            "<Relationship Id=\"rId\($0.offset + 1)\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/\($0.element.type)\" Target=\"\($0.element.target)\"/>"
        }.joined()
        try add((folder.isEmpty ? "" : folder + "/") + "_rels/\(name).rels", "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">\(list)</Relationships>")
    }

    /// Text for XML, without the control characters that it can't hold.
    static func escaped(_ text: String) -> String {
        var result = ""
        for sign in text.unicodeScalars {
            switch sign {
            case "&": result += "&amp;"
            case "<": result += "&lt;"
            case ">": result += "&gt;"
            case "\t": result += " "
            case _ where sign.value < 0x20 || (0xFFFE...0xFFFF).contains(sign.value): break
            default: result.unicodeScalars.append(sign)
            }
        }
        return result.trimmingCharacters(in: .whitespaces)
    }

    private static let spaces = "xmlns:a=\"http://schemas.openxmlformats.org/drawingml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\" xmlns:p=\"http://schemas.openxmlformats.org/presentationml/2006/main\""
    private static let noGroup = "<p:nvGrpSpPr><p:cNvPr id=\"1\" name=\"\"/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr><a:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"0\" cy=\"0\"/><a:chOff x=\"0\" y=\"0\"/><a:chExt cx=\"0\" cy=\"0\"/></a:xfrm></p:grpSpPr>"

    private static let theme: String = {
        let colours = [("dk2", "44546A"), ("lt2", "E7E6E6"), ("accent1", "4472C4"), ("accent2", "ED7D31"), ("accent3", "A5A5A5"), ("accent4", "FFC000"),
                       ("accent5", "5B9BD5"), ("accent6", "70AD47"), ("hlink", "0563C1"), ("folHlink", "954F72")]
        let fill = "<a:solidFill><a:schemeClr val=\"phClr\"/></a:solidFill>"
        let line = "<a:ln w=\"6350\">\(fill)</a:ln>", effect = "<a:effectStyle><a:effectLst/></a:effectStyle>"
        func three(_ text: String) -> String { text + text + text }
        func font(_ name: String) -> String { "<a:latin typeface=\"\(name)\"/><a:ea typeface=\"\"/><a:cs typeface=\"\"/>" }
        return """
            <a:theme xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" name="Plain"><a:themeElements><a:clrScheme name="Plain">\
            <a:dk1><a:sysClr val="windowText" lastClr="000000"/></a:dk1><a:lt1><a:sysClr val="window" lastClr="FFFFFF"/></a:lt1>\
            \(colours.map { "<a:\($0.0)><a:srgbClr val=\"\($0.1)\"/></a:\($0.0)>" }.joined())</a:clrScheme>\
            <a:fontScheme name="Plain"><a:majorFont>\(font("Arial"))</a:majorFont><a:minorFont>\(font("Arial"))</a:minorFont></a:fontScheme>\
            <a:fmtScheme name="Plain"><a:fillStyleLst>\(three(fill))</a:fillStyleLst><a:lnStyleLst>\(three(line))</a:lnStyleLst>\
            <a:effectStyleLst>\(three(effect))</a:effectStyleLst><a:bgFillStyleLst>\(three(fill))</a:bgFillStyleLst></a:fmtScheme></a:themeElements></a:theme>
            """
    }()
}
