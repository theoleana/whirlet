import AppKit

/// The smallest realistic DOCX, XLSX and PPTX files, as the parts that go into their ZIP.
enum OfficeSamples {
    typealias Parts = [String: Data]

    private static let main = "http://schemas.openxmlformats.org"
    private static let head = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>"

    private static func types(_ parts: [(String, String)]) -> Data {
        let list = parts.map { "<Override PartName=\"/\($0.0)\" ContentType=\"application/vnd.openxmlformats-officedocument.\($0.1)+xml\"/>" }.joined()
        return Data("\(head)<Types xmlns=\"\(main)/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Default Extension=\"png\" ContentType=\"image/png\"/>\(list)</Types>".utf8)
    }

    private static func relations(_ items: [(String, String)]) -> Data {
        let list = items.enumerated().map { "<Relationship Id=\"rId\($0.offset + 1)\" Type=\"\(main)/officeDocument/2006/relationships/\($0.element.0)\" Target=\"\($0.element.1)\"/>" }.joined()
        return Data("\(head)<Relationships xmlns=\"\(main)/package/2006/relationships\">\(list)</Relationships>".utf8)
    }

    static var docx: Parts {
        func cell(_ text: String, _ fill: String) -> String {
            "<w:tc><w:tcPr><w:tcW w:w=\"4500\" w:type=\"dxa\"/><w:shd w:val=\"clear\" w:color=\"auto\" w:fill=\"\(fill)\"/></w:tcPr><w:p><w:r><w:t>\(text)</w:t></w:r></w:p></w:tc>"
        }
        let borders = ["top", "left", "bottom", "right", "insideH", "insideV"].map { "<w:\($0) w:val=\"single\" w:sz=\"6\" w:color=\"444444\"/>" }.joined()
        let body = """
            \(head)<w:document xmlns:w="\(main)/wordprocessingml/2006/main" xmlns:r="\(main)/officeDocument/2006/relationships" xmlns:wp="\(main)/drawingml/2006/wordprocessingDrawing" xmlns:a="\(main)/drawingml/2006/main" xmlns:pic="\(main)/drawingml/2006/picture"><w:body>
            <w:p><w:pPr><w:jc w:val="center"/></w:pPr><w:r><w:rPr><w:b/><w:color w:val="C00000"/><w:sz w:val="48"/></w:rPr><w:t>Project summary</w:t></w:r></w:p>
            <w:p><w:r><w:t xml:space="preserve">Normal words, then </w:t></w:r><w:r><w:rPr><w:i/><w:highlight w:val="yellow"/></w:rPr><w:t>highlighted italics</w:t></w:r><w:r><w:t>.</w:t></w:r></w:p>
            <w:tbl><w:tblPr><w:tblW w:w="9000" w:type="dxa"/><w:tblBorders>\(borders)</w:tblBorders></w:tblPr><w:tblGrid><w:gridCol w:w="4500"/><w:gridCol w:w="4500"/></w:tblGrid>
            <w:tr>\(cell("Measure", "BDD7EE"))\(cell("Amount", "BDD7EE"))</w:tr><w:tr>\(cell("Revenue", "FFFFFF"))\(cell("£1,250", "FFFFFF"))</w:tr></w:tbl>
            <w:p><w:r><w:drawing><wp:inline><wp:extent cx="1800000" cy="900000"/><wp:docPr id="1" name="p"/><a:graphic><a:graphicData uri="\(main)/drawingml/2006/picture"><pic:pic><pic:nvPicPr><pic:cNvPr id="1" name="p"/><pic:cNvPicPr/></pic:nvPicPr><pic:blipFill><a:blip r:embed="rId1"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill><pic:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="1800000" cy="900000"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></pic:spPr></pic:pic></a:graphicData></a:graphic></wp:inline></w:drawing></w:r></w:p>
            <w:p><w:r><w:br w:type="page"/></w:r><w:r><w:t>Second page</w:t></w:r></w:p>
            </w:body></w:document>
            """
        let context = CGContext(data: nil, width: 200, height: 100, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(red: 0, green: 0.6, blue: 0.3, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 200, height: 100))
        context.setFillColor(red: 1, green: 0.8, blue: 0, alpha: 1)
        context.fillEllipse(in: CGRect(x: 60, y: 10, width: 80, height: 80))
        return [
            "[Content_Types].xml": types([("word/document.xml", "wordprocessingml.document.main")]),
            "_rels/.rels": relations([("officeDocument", "word/document.xml")]),
            "word/document.xml": Data(body.utf8),
            "word/_rels/document.xml.rels": relations([("image", "media/image1.png")]),
            "word/media/image1.png": NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!,
        ]
    }

    static var xlsx: Parts {
        func text(_ ref: String, _ value: String, _ style: Int) -> String { "<c r=\"\(ref)\" s=\"\(style)\" t=\"inlineStr\"><is><t>\(value)</t></is></c>" }
        let sheet = """
            \(head)<worksheet xmlns="\(main)/spreadsheetml/2006/main"><cols><col min="1" max="1" width="24" customWidth="1"/><col min="2" max="3" width="14" customWidth="1"/></cols><sheetData>
            <row r="1">\(text("A1", "Item", 1))\(text("B1", "Price", 1))\(text("C1", "Three of them", 1))</row>
            <row r="2">\(text("A2", "Notebook", 0))<c r="B2" s="2"><v>12.5</v></c><c r="C2" s="2"><f>B2*3</f><v>37.5</v></c></row>
            <row r="3">\(text("A3", "Pen", 0))<c r="B3" s="2"><v>1.2</v></c><c r="C3" s="2"><f>B3*3</f><v>3.6</v></c></row>
            </sheetData></worksheet>
            """
        let styles = """
            \(head)<styleSheet xmlns="\(main)/spreadsheetml/2006/main"><numFmts count="1"><numFmt numFmtId="164" formatCode="&quot;£&quot;0.00"/></numFmts>
            <fonts count="2"><font><sz val="11"/><name val="Arial"/></font><font><b/><sz val="11"/><color rgb="FFFFFFFF"/><name val="Arial"/></font></fonts>
            <fills count="3"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill><fill><patternFill patternType="solid"><fgColor rgb="FF1F4E79"/></patternFill></fill></fills>
            <borders count="1"><border/></borders><cellStyleXfs count="1"><xf/></cellStyleXfs>
            <cellXfs count="3"><xf/><xf fontId="1" fillId="2" applyFont="1" applyFill="1"/><xf numFmtId="164" applyNumberFormat="1"/></cellXfs></styleSheet>
            """
        return [
            "[Content_Types].xml": types([("xl/workbook.xml", "spreadsheetml.sheet.main"), ("xl/worksheets/sheet1.xml", "spreadsheetml.worksheet"), ("xl/styles.xml", "spreadsheetml.styles")]),
            "_rels/.rels": relations([("officeDocument", "xl/workbook.xml")]),
            "xl/workbook.xml": Data("\(head)<workbook xmlns=\"\(main)/spreadsheetml/2006/main\" xmlns:r=\"\(main)/officeDocument/2006/relationships\"><sheets><sheet name=\"Prices\" sheetId=\"1\" r:id=\"rId1\"/></sheets></workbook>".utf8),
            "xl/_rels/workbook.xml.rels": relations([("worksheet", "worksheets/sheet1.xml"), ("styles", "styles.xml")]),
            "xl/worksheets/sheet1.xml": Data(sheet.utf8),
            "xl/styles.xml": Data(styles.utf8),
        ]
    }

    static var pptx: Parts {
        let spaces = "xmlns:a=\"\(main)/drawingml/2006/main\" xmlns:r=\"\(main)/officeDocument/2006/relationships\" xmlns:p=\"\(main)/presentationml/2006/main\""
        let root = "<p:nvGrpSpPr><p:cNvPr id=\"1\" name=\"\"/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr/>"
        func shape(_ id: Int, _ x: Int, _ y: Int, _ w: Int, _ h: Int, _ fill: String?, _ size: Int, _ color: String, _ words: String) -> String {
            let paint = fill.map { "<a:solidFill><a:srgbClr val=\"\($0)\"/></a:solidFill>" } ?? "<a:noFill/>"
            return "<p:sp><p:nvSpPr><p:cNvPr id=\"\(id)\" name=\"s\(id)\"/><p:cNvSpPr/><p:nvPr/></p:nvSpPr><p:spPr><a:xfrm><a:off x=\"\(x)\" y=\"\(y)\"/><a:ext cx=\"\(w)\" cy=\"\(h)\"/></a:xfrm><a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom>\(paint)</p:spPr><p:txBody><a:bodyPr anchor=\"ctr\"/><a:p><a:pPr algn=\"ctr\"/><a:r><a:rPr sz=\"\(size)\" b=\"1\"><a:solidFill><a:srgbClr val=\"\(color)\"/></a:solidFill></a:rPr><a:t>\(words)</a:t></a:r></a:p></p:txBody></p:sp>"
        }
        let slide = shape(2, 600_000, 400_000, 11_000_000, 1_200_000, nil, 4000, "1F1F1F", "Quarterly results")
            + shape(3, 1_000_000, 2_400_000, 4_500_000, 2_500_000, "2E75B6", 2400, "FFFFFF", "Blue box")
            + shape(4, 6_500_000, 2_400_000, 4_500_000, 2_500_000, "FFC000", 2400, "000000", "Up by 12%")
        let colors = ["dk1", "lt1", "dk2", "lt2", "accent1", "accent2", "accent3", "accent4", "accent5", "accent6", "hlink", "folHlink"]
            .enumerated().map { "<a:\($0.element)><a:srgbClr val=\"\($0.offset % 2 == 0 ? "000000" : "FFFFFF")\"/></a:\($0.element)>" }.joined()
        let fill = "<a:solidFill><a:schemeClr val=\"phClr\"/></a:solidFill>", line = "<a:ln w=\"6350\">\(fill)</a:ln>", effect = "<a:effectStyle><a:effectLst/></a:effectStyle>"
        let theme = "\(head)<a:theme \(spaces) name=\"T\"><a:themeElements><a:clrScheme name=\"C\">\(colors)</a:clrScheme><a:fontScheme name=\"F\"><a:majorFont><a:latin typeface=\"Arial\"/><a:ea typeface=\"\"/><a:cs typeface=\"\"/></a:majorFont><a:minorFont><a:latin typeface=\"Arial\"/><a:ea typeface=\"\"/><a:cs typeface=\"\"/></a:minorFont></a:fontScheme><a:fmtScheme name=\"S\"><a:fillStyleLst>\(fill)\(fill)\(fill)</a:fillStyleLst><a:lnStyleLst>\(line)\(line)\(line)</a:lnStyleLst><a:effectStyleLst>\(effect)\(effect)\(effect)</a:effectStyleLst><a:bgFillStyleLst>\(fill)\(fill)\(fill)</a:bgFillStyleLst></a:fmtScheme></a:themeElements></a:theme>"
        let map = "<p:clrMap bg1=\"lt1\" tx1=\"dk1\" bg2=\"lt2\" tx2=\"dk2\" accent1=\"accent1\" accent2=\"accent2\" accent3=\"accent3\" accent4=\"accent4\" accent5=\"accent5\" accent6=\"accent6\" hlink=\"hlink\" folHlink=\"folHlink\"/>"
        return [
            "[Content_Types].xml": types([("ppt/presentation.xml", "presentationml.presentation.main"), ("ppt/slides/slide1.xml", "presentationml.slide"), ("ppt/slideLayouts/slideLayout1.xml", "presentationml.slideLayout"), ("ppt/slideMasters/slideMaster1.xml", "presentationml.slideMaster"), ("ppt/theme/theme1.xml", "theme")]),
            "_rels/.rels": relations([("officeDocument", "ppt/presentation.xml")]),
            "ppt/presentation.xml": Data("\(head)<p:presentation \(spaces)><p:sldMasterIdLst><p:sldMasterId id=\"2147483648\" r:id=\"rId1\"/></p:sldMasterIdLst><p:sldIdLst><p:sldId id=\"256\" r:id=\"rId2\"/></p:sldIdLst><p:sldSz cx=\"12192000\" cy=\"6858000\"/><p:notesSz cx=\"6858000\" cy=\"9144000\"/></p:presentation>".utf8),
            "ppt/_rels/presentation.xml.rels": relations([("slideMaster", "slideMasters/slideMaster1.xml"), ("slide", "slides/slide1.xml")]),
            "ppt/slides/slide1.xml": Data("\(head)<p:sld \(spaces)><p:cSld><p:spTree>\(root)\(slide)</p:spTree></p:cSld></p:sld>".utf8),
            "ppt/slides/_rels/slide1.xml.rels": relations([("slideLayout", "../slideLayouts/slideLayout1.xml")]),
            "ppt/slideLayouts/slideLayout1.xml": Data("\(head)<p:sldLayout \(spaces) type=\"blank\"><p:cSld><p:spTree>\(root)</p:spTree></p:cSld></p:sldLayout>".utf8),
            "ppt/slideLayouts/_rels/slideLayout1.xml.rels": relations([("slideMaster", "../slideMasters/slideMaster1.xml")]),
            "ppt/slideMasters/slideMaster1.xml": Data("\(head)<p:sldMaster \(spaces)><p:cSld><p:spTree>\(root)</p:spTree></p:cSld>\(map)<p:sldLayoutIdLst><p:sldLayoutId id=\"2147483649\" r:id=\"rId1\"/></p:sldLayoutIdLst></p:sldMaster>".utf8),
            "ppt/slideMasters/_rels/slideMaster1.xml.rels": relations([("slideLayout", "../slideLayouts/slideLayout1.xml"), ("theme", "../theme/theme1.xml")]),
            "ppt/theme/theme1.xml": Data(theme.utf8),
        ]
    }
}
