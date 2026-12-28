import Foundation

/// Writes a .docx: real headings, lists and tables, so that Word's own tools work on them.
enum WordWriter {
    static func data(_ document: Document) throws -> Data {
        var links: [String] = [], pictures: [Picture] = [], lists: [Int] = []  // First number of each numbered list.
        func inline(_ runs: [Run]) -> String {
            runs.map { run in
                var style = ""
                if run.link != nil { style += "<w:rStyle w:val=\"Hyperlink\"/>" }
                if run.bold { style += "<w:b/>" }
                if run.italic { style += "<w:i/>" }
                let text = "<w:r>\(style.isEmpty ? "" : "<w:rPr>\(style)</w:rPr>")<w:t xml:space=\"preserve\">\(xml(run.text))</w:t></w:r>"
                guard let link = run.link else { return text }
                links.append(link.absoluteString)
                return "<w:hyperlink r:id=\"link\(links.count)\">\(text)</w:hyperlink>"
            }.joined()
        }
        func paragraph(_ properties: String, _ content: String) -> String { "<w:p>\(properties.isEmpty ? "" : "<w:pPr>\(properties)</w:pPr>")\(content)</w:p>" }

        let isWide = document.paper.width > document.paper.height
        let margin: CGFloat = isWide ? 36 : min(72, document.paper.width * 0.12)
        let room = CGSize(width: max(document.paper.width - 2 * margin, 72), height: max(document.paper.height - 2 * margin, 72))
        var body = "", open: [Int: Int] = [:]  // The numbered list that is running on each level.
        for block in document.blocks {
            if case .item = block {} else { open = [:] }
            switch block {
            case .heading(let level, let runs): body += paragraph("<w:pStyle w:val=\"Heading\(level)\"/>", inline(runs))
            case .paragraph(let runs, let centred): body += paragraph(centred ? "<w:jc w:val=\"center\"/>" : "", inline(runs))
            case .item(let level, let number, let runs):
                let level = min(level, 8)
                open = open.filter { $0.key <= level }
                var list = 1
                if let number {
                    if open[level] == nil || number == 1 { lists.append(number); open[level] = lists.count + 1 }
                    list = open[level]!
                }
                body += paragraph("<w:pStyle w:val=\"ListParagraph\"/><w:numPr><w:ilvl w:val=\"\(level)\"/><w:numId w:val=\"\(list)\"/></w:numPr>", inline(runs))
            case .code(let lines):
                let text = lines.map { "<w:t xml:space=\"preserve\">\(xml($0))</w:t>" }.joined(separator: "<w:br/>")
                body += paragraph("<w:pStyle w:val=\"Code\"/>", "<w:r>\(text)</w:r>")
            case .table(let rows):
                let columns = rows.map(\.count).max() ?? 1, width = Int(room.width * 20) / columns
                body += "<w:tbl><w:tblPr><w:tblStyle w:val=\"TableGrid\"/><w:tblW w:w=\"0\" w:type=\"auto\"/></w:tblPr><w:tblGrid>"
                body += String(repeating: "<w:gridCol w:w=\"\(width)\"/>", count: columns) + "</w:tblGrid>"
                for row in rows {
                    body += "<w:tr>" + row.map { "<w:tc><w:tcPr><w:tcW w:w=\"\(width)\" w:type=\"dxa\"/></w:tcPr>\(paragraph("<w:spacing w:after=\"0\"/>", inline($0)))</w:tc>" }.joined() + "</w:tr>"
                }
                body += "</w:tbl>" + paragraph("<w:spacing w:after=\"0\"/>", "")
            case .picture(let picture):
                pictures.append(picture)
                let scale = min(1, room.width / picture.size.width, room.height * 0.95 / picture.size.height)
                body += paragraph("", drawing(pictures.count, CGSize(width: picture.size.width * scale, height: picture.size.height * scale)))
            case .pageBreak: body += paragraph("", "<w:r><w:br w:type=\"page\"/></w:r>")
            }
        }
        let twips = { (points: CGFloat) in Int((points * 20).rounded()) }
        let section = "<w:sectPr><w:pgSz w:w=\"\(twips(document.paper.width))\" w:h=\"\(twips(document.paper.height))\"\(isWide ? " w:orient=\"landscape\"" : "")/>"
            + "<w:pgMar w:top=\"\(twips(margin))\" w:right=\"\(twips(margin))\" w:bottom=\"\(twips(margin))\" w:left=\"\(twips(margin))\" w:header=\"400\" w:footer=\"400\" w:gutter=\"0\"/></w:sectPr>"

        let head = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n"
        let word = "xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\""
        let office = "http://schemas.openxmlformats.org/officeDocument/2006/relationships", package = "http://schemas.openxmlformats.org/package/2006"
        var relations = "<Relationship Id=\"styles\" Type=\"\(office)/styles\" Target=\"styles.xml\"/><Relationship Id=\"numbering\" Type=\"\(office)/numbering\" Target=\"numbering.xml\"/>"
        for (index, link) in links.enumerated() { relations += "<Relationship Id=\"link\(index + 1)\" Type=\"\(office)/hyperlink\" Target=\"\(xml(link))\" TargetMode=\"External\"/>" }
        for (index, picture) in pictures.enumerated() { relations += "<Relationship Id=\"picture\(index + 1)\" Type=\"\(office)/image\" Target=\"media/picture\(index + 1).\(picture.type)\"/>" }

        var zip = ZipFile()
        func add(_ name: String, _ content: String) throws { try zip.add(name, Data((head + content).utf8)) }
        try add("[Content_Types].xml", """
            <Types xmlns="\(package)/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>\
            <Default Extension="xml" ContentType="application/xml"/><Default Extension="png" ContentType="image/png"/><Default Extension="jpg" ContentType="image/jpeg"/>\
            <Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>\
            <Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/>\
            <Override PartName="/word/numbering.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.numbering+xml"/></Types>
            """)
        try add("_rels/.rels", "<Relationships xmlns=\"\(package)/relationships\"><Relationship Id=\"document\" Type=\"\(office)/officeDocument\" Target=\"word/document.xml\"/></Relationships>")
        try add("word/document.xml", "<w:document \(word) xmlns:r=\"\(office)\"><w:body>\(body)\(section)</w:body></w:document>")
        try add("word/_rels/document.xml.rels", "<Relationships xmlns=\"\(package)/relationships\">\(relations)</Relationships>")
        try add("word/styles.xml", "<w:styles \(word)>\(styles(document))</w:styles>")
        try add("word/numbering.xml", "<w:numbering \(word)>\(numbering(lists))</w:numbering>")
        for (index, picture) in pictures.enumerated() { try zip.add("word/media/picture\(index + 1).\(picture.type)", picture.data) }
        return zip.finish()
    }

    static func xml(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.filter { $0.value >= 0x20 && $0.value != 0xFFFE && $0.value != 0xFFFF }))
            .replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static func drawing(_ number: Int, _ size: CGSize) -> String {
        let extent = "cx=\"\(Int(size.width * 12700))\" cy=\"\(Int(size.height * 12700))\"", main = "http://schemas.openxmlformats.org/drawingml/2006"
        return """
            <w:r><w:drawing><wp:inline xmlns:wp="\(main)/wordprocessingDrawing" distT="0" distB="0" distL="0" distR="0"><wp:extent \(extent)/>\
            <wp:docPr id="\(number)" name="Picture \(number)"/><a:graphic xmlns:a="\(main)/main"><a:graphicData uri="\(main)/picture">\
            <pic:pic xmlns:pic="\(main)/picture"><pic:nvPicPr><pic:cNvPr id="\(number)" name="Picture \(number)"/><pic:cNvPicPr/></pic:nvPicPr>\
            <pic:blipFill><a:blip r:embed="picture\(number)"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill>\
            <pic:spPr><a:xfrm><a:off x="0" y="0"/><a:ext \(extent)/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></pic:spPr>\
            </pic:pic></a:graphicData></a:graphic></wp:inline></w:drawing></w:r>
            """
    }

    private static func styles(_ document: Document) -> String {
        let size = min(max(document.bodySize, 8), 20), half = { (points: CGFloat) in Int((points * 2).rounded()) }
        let font = xml(document.bodyFont)
        var result = """
            <w:docDefaults><w:rPrDefault><w:rPr><w:rFonts w:ascii="\(font)" w:hAnsi="\(font)" w:cs="\(font)" w:eastAsia="\(font)"/><w:sz w:val="\(half(size))"/><w:szCs w:val="\(half(size))"/></w:rPr></w:rPrDefault>\
            <w:pPrDefault><w:pPr><w:spacing w:after="140" w:line="264" w:lineRule="auto"/></w:pPr></w:pPrDefault></w:docDefaults>\
            <w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/><w:qFormat/></w:style>\
            <w:style w:type="character" w:default="1" w:styleId="DefaultParagraphFont"><w:name w:val="Default Paragraph Font"/></w:style>\
            <w:style w:type="table" w:default="1" w:styleId="TableNormal"><w:name w:val="Normal Table"/><w:tblPr><w:tblInd w:w="0" w:type="dxa"/><w:tblCellMar><w:top w:w="0" w:type="dxa"/><w:left w:w="108" w:type="dxa"/><w:bottom w:w="0" w:type="dxa"/><w:right w:w="108" w:type="dxa"/></w:tblCellMar></w:tblPr></w:style>
            """
        for (index, scale) in [1.8, 1.5, 1.25, 1.1, 1, 1].enumerated() {
            result += "<w:style w:type=\"paragraph\" w:styleId=\"Heading\(index + 1)\"><w:name w:val=\"heading \(index + 1)\"/><w:basedOn w:val=\"Normal\"/><w:next w:val=\"Normal\"/><w:qFormat/>"
                + "<w:pPr><w:keepNext/><w:spacing w:before=\"240\" w:after=\"100\"/><w:outlineLvl w:val=\"\(index)\"/></w:pPr><w:rPr><w:b/><w:sz w:val=\"\(half(size * scale))\"/><w:szCs w:val=\"\(half(size * scale))\"/></w:rPr></w:style>"
        }
        let edges = ["top", "left", "bottom", "right", "insideH", "insideV"].map { "<w:\($0) w:val=\"single\" w:sz=\"4\" w:space=\"0\" w:color=\"auto\"/>" }.joined()
        return result + """
            <w:style w:type="paragraph" w:styleId="ListParagraph"><w:name w:val="List Paragraph"/><w:basedOn w:val="Normal"/><w:qFormat/><w:pPr><w:spacing w:after="60"/></w:pPr></w:style>\
            <w:style w:type="paragraph" w:customStyle="1" w:styleId="Code"><w:name w:val="Code"/><w:basedOn w:val="Normal"/><w:qFormat/><w:pPr><w:shd w:val="clear" w:color="auto" w:fill="F2F2F2"/><w:spacing w:line="240" w:lineRule="auto"/></w:pPr><w:rPr><w:rFonts w:ascii="Courier New" w:hAnsi="Courier New" w:cs="Courier New"/><w:sz w:val="\(half(size * 0.9))"/></w:rPr></w:style>\
            <w:style w:type="character" w:styleId="Hyperlink"><w:name w:val="Hyperlink"/><w:rPr><w:color w:val="0563C1"/><w:u w:val="single"/></w:rPr></w:style>\
            <w:style w:type="table" w:styleId="TableGrid"><w:name w:val="Table Grid"/><w:basedOn w:val="TableNormal"/><w:tblPr><w:tblBorders>\(edges)</w:tblBorders></w:tblPr></w:style>
            """
    }

    /// List 1 has bullets. Each numbered list gets its own entry, so that it starts at the right number.
    private static func numbering(_ lists: [Int]) -> String {
        func levels(_ body: (Int) -> String) -> String {
            (0..<9).map { "<w:lvl w:ilvl=\"\($0)\"><w:start w:val=\"1\"/>\(body($0))<w:lvlJc w:val=\"left\"/><w:pPr><w:ind w:left=\"\(720 * ($0 + 1))\" w:hanging=\"360\"/></w:pPr></w:lvl>" }.joined()
        }
        var result = "<w:abstractNum w:abstractNumId=\"0\"><w:multiLevelType w:val=\"hybridMultilevel\"/>" + levels { "<w:numFmt w:val=\"bullet\"/><w:lvlText w:val=\"\(["•", "◦", "▪"][$0 % 3])\"/>" } + "</w:abstractNum>"
        result += "<w:abstractNum w:abstractNumId=\"1\"><w:multiLevelType w:val=\"hybridMultilevel\"/>" + levels { "<w:numFmt w:val=\"decimal\"/><w:lvlText w:val=\"%\($0 + 1).\"/>" } + "</w:abstractNum>"
        result += "<w:num w:numId=\"1\"><w:abstractNumId w:val=\"0\"/></w:num>"
        for (index, start) in lists.enumerated() {
            let overrides = (0..<9).map { "<w:lvlOverride w:ilvl=\"\($0)\"><w:startOverride w:val=\"\(start)\"/></w:lvlOverride>" }.joined()
            result += "<w:num w:numId=\"\(index + 2)\"><w:abstractNumId w:val=\"1\"/>\(overrides)</w:num>"
        }
        return result
    }
}
