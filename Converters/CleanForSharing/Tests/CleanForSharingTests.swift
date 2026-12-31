import ConverterCore
import ImageIO
import PDFKit
import TestKit
import UniformTypeIdentifiers
import XCTest
@testable import CleanForSharingConverter

final class CleanForSharingTests: ConverterTestCase {
    override var converters: [any Converter] { CleanForSharingConverter.converters }

    // MARK: Pictures

    func photo(_ type: UTType, orientation: Int = 6, details: Bool = true) throws -> Data {
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil))
        var properties: [CFString: Any] = [kCGImagePropertyOrientation: orientation]
        if details {
            properties[kCGImagePropertyGPSDictionary] = [kCGImagePropertyGPSLatitude: 51.5, kCGImagePropertyGPSLatitudeRef: "N", kCGImagePropertyGPSLongitude: 0.12, kCGImagePropertyGPSLongitudeRef: "W"]
            properties[kCGImagePropertyExifDictionary] = [kCGImagePropertyExifDateTimeOriginal: "2026:03:14 15:30:00", kCGImagePropertyExifLensModel: "Lens Zebra", kCGImagePropertyExifUserComment: "Quagga"]
            properties[kCGImagePropertyTIFFDictionary] = [kCGImagePropertyTIFFMake: "Kamerawerk", kCGImagePropertyTIFFSoftware: "Paintbox", kCGImagePropertyTIFFArtist: "Morgan Example"]
            properties[kCGImagePropertyIPTCDictionary] = [kCGImagePropertyIPTCCity: "Rotterdam", kCGImagePropertyIPTCHeadline: "Graduation"]
        }
        CGImageDestinationAddImage(destination, grainyPicture(200), properties as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    private func pixels(_ data: Data) throws -> (Data, Int, [CFString: Any]) {
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil)), image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
        return (try XCTUnwrap(image.dataProvider?.data as Data?), properties[kCGImagePropertyOrientation] as? Int ?? 1, properties)
    }

    private func assertGone(_ words: [String], _ data: Data, _ name: String, line: UInt = #line) {
        for word in words {
            XCTAssertNil(data.range(of: Data(word.utf8)), "\(word) is still in \(name)", line: line)
            XCTAssertNil(data.range(of: word.data(using: .utf16BigEndian)!), "\(word) is still in \(name)", line: line)
        }
    }

    func testPhotosLoseTheirDetailsButNotTheirPicture() throws {
        for (ext, type) in [("jpg", UTType.jpeg), ("heic", .heic), ("png", .png), ("tiff", .tiff)] {
            let original = try photo(type), result = try output(save(original, "trip.\(ext)"))
            XCTAssertEqual(result.url.lastPathComponent, "trip clean.\(ext)")
            let clean = try Data(contentsOf: result.url), before = try pixels(original), after = try pixels(clean)
            XCTAssertEqual(after.0, before.0, "\(ext): the picture changed")
            XCTAssertEqual(after.1, 6, "\(ext): it lies on its side")
            XCTAssertNil(after.2[kCGImagePropertyGPSDictionary], ext)
            assertGone(["Rotterdam", "Graduation", "Lens Zebra", "Kamerawerk", "Paintbox", "Morgan", "2026:03:14", "Quagga"], clean, ext)
            for word in ["location", "names", "dates", "camera details"] { XCTAssertTrue(result.words?.contains(word) == true, "\(ext): \(result.words ?? "")") }
            expectFailure(.alreadyClean, result.url)
        }
    }

    func testNothingHidesBehindAPicture() throws {
        for (ext, type) in [("jpg", UTType.jpeg), ("png", .png), ("heic", .heic)] {
            let result = try output(save(photo(type, orientation: 1, details: false) + Data("a film of Morgan".utf8), "plain.\(ext)"))
            assertGone(["Morgan"], try Data(contentsOf: result.url), ext)
            XCTAssertTrue(result.words?.contains("extra picture or video data") == true, result.words ?? "")
        }
    }

    func testWebPAndGIF() throws {
        // The smallest WebP there is, 1 by 1, with a description added.
        let picture = Data(base64Encoded: "UklGRhoAAABXRUJQVlA4TA0AAAAvAAAAEAcQERGIiP4HAA==")!
        let bitmap = picture[12...], text = Data("<x>Morgan</x>".utf8) + [0]
        func little(_ value: Int) -> Data { withUnsafeBytes(of: UInt32(value).littleEndian) { Data($0) } }
        let body = Data("WEBPVP8X".utf8) + little(10) + Data([0b100, 0, 0, 0, 0, 0, 0, 0, 0, 0]) + bitmap + Data("XMP ".utf8) + little(13) + text
        let webp = try Data(contentsOf: convert(save(Data("RIFF".utf8) + little(body.count) + body, "a.webp")))
        assertGone(["Morgan"], webp, "webp")
        XCTAssertEqual(try pixels(webp).0.count, try pixels(picture).0.count)

        let data = NSMutableData()
        let film = CGImageDestinationCreateWithData(data, UTType.gif.identifier as CFString, 3, nil)!
        CGImageDestinationSetProperties(film, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        for _ in 0..<3 { CGImageDestinationAddImage(film, grainyPicture(40), [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.2]] as CFDictionary) }
        XCTAssertTrue(CGImageDestinationFinalize(film))
        let commented = (data as Data).dropLast() + Data([0x21, 0xFE, 6]) + Data("Morgan".utf8) + Data([0, 0x3B])
        let gif = try Data(contentsOf: convert(save(commented, "a.gif")))
        XCTAssertEqual(gif, data as Data)
    }

    // MARK: Office

    private let types = #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Default Extension="jpg" ContentType="image/jpeg"/><Override PartName="/docProps/core.xml" ContentType="application/vnd.openxmlformats-package.core-properties+xml"/>"#
    private let core = #"<cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:dcterms="http://purl.org/dc/terms/"><dc:creator>Morgan Example</dc:creator><cp:lastModifiedBy>Robin Sample</cp:lastModifiedBy><dc:title>Secret plan</dc:title><cp:revision>7</cp:revision><dcterms:created>2026-01-02T03:04:05Z</dcterms:created></cp:coreProperties>"#
    private let app = "<Properties xmlns=\"http://schemas.openxmlformats.org/officeDocument/2006/extended-properties\"><Company>Acme Widgets</Company><Application>Microsoft Office Word</Application></Properties>"
    private let office = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"

    private func relations(_ items: [(id: String, type: String, target: String)]) -> String {
        "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" + items.map {
            "<Relationship Id=\"\($0.id)\" Type=\"\($0.type)\" Target=\"\($0.target)\"\($0.target.contains(":") ? " TargetMode=\"External\"" : "")/>"
        }.joined() + "</Relationships>"
    }

    private func pack(_ parts: [String: Data], _ name: String) throws -> URL {
        let source = folder.appendingPathComponent("parts \(UUID().uuidString)"), url = folder.appendingPathComponent(name)
        for (path, data) in parts {
            let file = source.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file)
        }
        try tool("/usr/bin/zip", ["-q", "-r", "-X", "-D", url.path, "."], in: source)
        try FileManager.default.removeItem(at: source)
        return url
    }

    /// Everything in it, unpacked, with the names of the parts.
    private func unpacked(_ file: URL) throws -> [String: Data] {
        let archive = try Archive(try Data(contentsOf: file))
        return try Dictionary(uniqueKeysWithValues: archive.names.map { ($0, try archive.read($0)) })
    }

    private func word(body: String, extra: [String: String] = [:], links: [(id: String, type: String, target: String)] = [], overrides: String = "", name: String = "report.docx") throws -> URL {
        var parts: [String: String] = [
            "[Content_Types].xml": types + "<Override PartName=\"/word/document.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml\"/>\(overrides)</Types>",
            "_rels/.rels": relations([("rId1", office + "/officeDocument", "word/document.xml"), ("rId2", "http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties", "docProps/core.xml"), ("rId3", office + "/extended-properties", "docProps/app.xml")]),
            "docProps/core.xml": core, "docProps/app.xml": app,
            "word/document.xml": "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<w:document xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\" xmlns:r=\"\(office)\"><w:body>\(body)</w:body></w:document>",
            "word/_rels/document.xml.rels": relations(links),
        ]
        parts.merge(extra) { $1 }
        var data = parts.mapValues { Data($0.utf8) }
        data["word/media/image1.jpg"] = try photo(.jpeg)
        return try pack(data, name)
    }

    func testWord() throws {
        let namespace = "xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\""
        let body = """
        <w:p w:rsidR="00AB12CD" w:rsidRDefault="00AB12CD"><w:r w:rsidRPr="00AB12CE"><w:t>Plain &amp; visible, literally w:rsidR="1"</w:t></w:r></w:p>\
        <w:p><w:ins w:id="1" w:author="Morgan Example" w:date="2026-01-02T03:04:05Z"><w:r><w:t>added</w:t></w:r></w:ins><w:del w:id="2" w:author="Robin Sample" w:date="2026-01-02T03:04:05Z"><w:r><w:delText>dropped</w:delText></w:r></w:del></w:p>\
        <w:p><w:r><w:fldChar w:fldCharType="begin"/></w:r><w:r><w:instrText> TIT</w:instrText></w:r><w:r><w:instrText>LE </w:instrText></w:r><w:r><w:fldChar w:fldCharType="separate"/></w:r><w:r><w:t>Shown title</w:t></w:r><w:r><w:fldChar w:fldCharType="end"/></w:r><w:fldSimple w:instr=" PAGE "><w:r><w:t>1</w:t></w:r></w:fldSimple></w:p>\
        <w:sdt><w:sdtPr><w:dataBinding w:xpath="/x" w:storeItemID="{1}"/></w:sdtPr><w:sdtContent><w:p><w:r><w:t>Bound</w:t></w:r></w:p></w:sdtContent></w:sdt>\
        <w:p><w:r><w:rPr><w:vanish/></w:rPr><w:t>unseen</w:t></w:r></w:p>
        """
        let file = try word(body: body, extra: [
            "word/comments.xml": "<w:comments \(namespace)><w:comment w:id=\"0\" w:author=\"Morgan Example\" w:date=\"2026-01-02T03:04:05Z\" w:initials=\"ME\"><w:p><w:r><w:t>Too long?</w:t></w:r></w:p></w:comment><w:comment w:id=\"1\" w:author=\"Robin Sample\" w:initials=\"RS\"><w:p><w:r><w:t>Yes</w:t></w:r></w:p></w:comment></w:comments>",
            "word/people.xml": "<w15:people xmlns:w15=\"http://schemas.microsoft.com/office/word/2012/wordml\"><w15:person w15:author=\"Morgan Example\"><w15:presenceInfo w15:providerId=\"AD\" w15:userId=\"S::morgan@acme.example\"/></w15:person></w15:people>",
            "word/settings.xml": "<w:settings \(namespace) xmlns:r=\"\(office)\"><w:attachedTemplate r:id=\"rId1\"/><w:zoom w:percent=\"100\"/><w:rsids><w:rsidRoot w:val=\"00AB12CD\"/></w:rsids></w:settings>",
            "word/_rels/settings.xml.rels": relations([("rId1", office + "/attachedTemplate", "file:///C:\\Users\\morgan\\Acme.dotm")]),
            "customXml/item1.xml": "<x>Department Seven</x>",
        ], links: [("rId1", office + "/comments", "comments.xml"), ("rId2", office + "/settings", "settings.xml"), ("rId3", office + "/customXml", "../customXml/item1.xml"), ("rId4", office + "/image", "media/image1.jpg"), ("rId5", "http://schemas.microsoft.com/office/2011/relationships/people", "people.xml")])
        let result = try output(file), parts = try unpacked(result.url)
        XCTAssertEqual(result.url.lastPathComponent, "report clean.docx")
        for (name, data) in parts { assertGone(["Morgan", "morgan", "Robin", "Acme", "Secret plan", "Department Seven", "00AB12CD", "2026-01-02", "Rotterdam", "Kamerawerk"], data, name) }
        XCTAssertFalse(parts.keys.contains { $0.hasPrefix("docProps") || $0.hasPrefix("customXml") })
        let document = String(decoding: parts["word/document.xml"]!, as: UTF8.self)
        for kept in ["Plain &amp; visible, literally w:rsidR=\"1\"", "<w:del w:id=\"2\" w:author=\"Author 2\">", "<w:delText>dropped</w:delText>", "<w:fldChar w:fldLock=\"1\" w:fldCharType=\"begin\"/>", "Shown title", "w:instr=\" PAGE \"", "Bound"] {
            XCTAssertTrue(document.contains(kept), "\(kept) isn't in \(document)")
        }
        XCTAssertFalse(document.contains("dataBinding"))
        XCTAssertEqual(document.components(separatedBy: "fldLock").count, 2)
        for name in parts.keys where name.hasSuffix(".xml") || name.hasSuffix(".rels") { XCTAssertNoThrow(try XMLDocument(data: parts[name]!), name) }
        XCTAssertFalse(String(decoding: parts["word/_rels/document.xml.rels"]!, as: UTF8.self).contains("customXml"))
        let note = try XCTUnwrap(result.words)
        for words in ["names", "company", "dates", "edit history", "location", "2 comments", "tracked changes", "hidden text"] { XCTAssertTrue(note.contains(words), "\(words): \(note)") }
        // Combined steps go on after this, so the warning has to travel with it.
        expectFailure(.nothingToDo("it has no hidden details to remove, but it does have 2 comments, tracked changes, with the old wording and hidden text",
                                   stillInside: ["2 comments", "tracked changes, with the old wording", "hidden text"]), result.url)
    }

    func testANameInTheTextIsMentioned() throws {
        XCTAssertTrue(try XCTUnwrap(output(word(body: "<w:p><w:r><w:t>By Mor</w:t></w:r><w:r><w:t>gan Example</w:t></w:r></w:p>")).words).contains("a removed name in the text"))
        XCTAssertTrue(try XCTUnwrap(output(word(body: "<w:p/>", name: "CV Morgan Example.docx")).words).contains("file's own name"))
    }

    func testExcelAndTheWorkbookBehindAChart() throws {
        let main = "xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\""
        let parts: [String: String] = [
            "[Content_Types].xml": types + "<Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/><Override PartName=\"/xl/worksheets/sheet1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/></Types>",
            "_rels/.rels": relations([("rId1", office + "/officeDocument", "xl/workbook.xml")]), "docProps/core.xml": core,
            "xl/workbook.xml": "<workbook \(main) xmlns:r=\"\(office)\" xmlns:mc=\"http://schemas.openxmlformats.org/markup-compatibility/2006\"><mc:AlternateContent><mc:Choice Requires=\"x15\"><x15ac:absPath url=\"C:\\Users\\morgan\\\" xmlns:x15ac=\"http://schemas.microsoft.com/office/spreadsheetml/2010/11/ac\"/></mc:Choice></mc:AlternateContent><sheets><sheet name=\"A\" sheetId=\"1\" r:id=\"rId1\"/><sheet name=\"B\" sheetId=\"2\" state=\"hidden\" r:id=\"rId1\"/></sheets></workbook>",
            "xl/_rels/workbook.xml.rels": relations([("rId1", office + "/worksheet", "worksheets/sheet1.xml")]),
            "xl/worksheets/sheet1.xml": "<worksheet \(main) xmlns:r=\"\(office)\"><sheetData><row r=\"1\" hidden=\"1\"><c r=\"A1\"><v>42</v></c></row></sheetData><pageSetup orientation=\"portrait\" r:id=\"rId1\"/></worksheet>",
            "xl/worksheets/_rels/sheet1.xml.rels": relations([("rId1", office + "/printerSettings", "../printerSettings/printerSettings1.bin"), ("rId2", office + "/comments", "../comments1.xml")]),
            "xl/printerSettings/printerSettings1.bin": "Morgan's printer",
            "xl/comments1.xml": "<comments \(main)><authors><author>Morgan Example</author><author>tc={12}</author></authors><commentList><comment ref=\"A1\" authorId=\"0\"><text><r><t>Morgan Example:</t></r><r><t>\nCheck this</t></r></text></comment></commentList></comments>",
        ]
        let sheet = try pack(parts.mapValues { Data($0.utf8) }, "sums.xlsx"), result = try output(sheet), clean = try unpacked(result.url)
        for (name, data) in clean { assertGone(["Morgan", "morgan", "Robin"], data, name) }
        XCTAssertTrue(String(decoding: clean["xl/worksheets/sheet1.xml"]!, as: UTF8.self).contains("<v>42</v></c></row></sheetData><pageSetup orientation=\"portrait\"/>"))
        XCTAssertTrue(String(decoding: clean["xl/comments1.xml"]!, as: UTF8.self).contains("tc={12}"))
        for words in ["folder names", "1 comment", "1 hidden sheet", "hidden rows or columns"] { XCTAssertTrue(result.words?.contains(words) == true, "\(words): \(result.words ?? "")") }

        let slides: [String: Data] = [
            "[Content_Types].xml": Data((types + "</Types>").utf8), "_rels/.rels": Data(relations([]).utf8),
            "ppt/slides/slide1.xml": Data("<p:sld xmlns:p=\"p\" xmlns:a=\"a\" show=\"0\"><p:cNvPr id=\"1\" descr=\"C:\\Users\\morgan\\cat.png\"/><a:srcRect l=\"2000\"/><a:t>Hello</a:t></p:sld>".utf8),
            "ppt/notesSlides/notesSlide1.xml": Data("<p:notes xmlns:p=\"p\" xmlns:a=\"a\"><a:p><a:r><a:t>Say hi</a:t></a:r></a:p></p:notes>".utf8),
            "ppt/commentAuthors.xml": Data("<p:cmAuthorLst xmlns:p=\"p\"><p:cmAuthor id=\"0\" name=\"Morgan Example\" initials=\"ME\"/></p:cmAuthorLst>".utf8),
            "ppt/authors.xml": Data("<p188:authorLst xmlns:p188=\"q\"><p188:author id=\"{1}\" name=\"Morgan Example\" initials=\"ME\" userId=\"S::morgan@acme.example\" providerId=\"AD\"/></p188:authorLst>".utf8),
            "ppt/changesInfos/changesInfo1.xml": Data("<x>Morgan</x>".utf8),
            "ppt/_rels/presentation.xml.rels": Data(relations([("rId1", "x", "changesInfos/changesInfo1.xml")]).utf8),
            "ppt/embeddings/book.xlsx": try Data(contentsOf: sheet),
        ]
        let deck = try output(pack(slides, "talk.pptx")), cleanDeck = try unpacked(deck.url)
        for (name, data) in cleanDeck { assertGone(["Morgan", "morgan"], data, name) }
        let book = try Archive(cleanDeck["ppt/embeddings/book.xlsx"]!)
        XCTAssertFalse(book.contains("docProps/core.xml"))
        XCTAssertTrue(String(decoding: cleanDeck["ppt/slides/slide1.xml"]!, as: UTF8.self).contains("descr=\"cat.png\""))
        for words in ["1 slide with speaker notes", "1 hidden slide", "1 cropped picture", "1 embedded file"] { XCTAssertTrue(deck.words?.contains(words) == true, "\(words): \(deck.words ?? "")") }
    }

    // MARK: PDF

    /// Written by hand, so that it holds what programs hide in PDFs.
    func pdf() throws -> Data {
        let page = "/P<</MCID 0>>BDC BT /F1 20 Tf 30 250 Td (Visible words) Tj ET EMC /OC /L BDC BT /F1 20 Tf 30 200 Td (Layer) Tj ET EMC q 90 0 0 90 30 80 cm /I Do Q"
        let jpg = try photo(.jpeg), xmp = "<x:xmpmeta xmlns:x=\"adobe:ns:meta/\">Quagga</x:xmpmeta>"
        func stream(_ entries: String, _ data: Data) -> Data { Data("<<\(entries)/Length \(data.count)>>\nstream\n".utf8) + data + Data("\nendstream".utf8) }
        let objects: [Data] = [
            Data("<</Type/Catalog/Pages 2 0 R/Metadata 10 0 R/Outlines 11 0 R/Names<</EmbeddedFiles<</Names[(a.txt) 13 0 R]>>/Dests<</Names[(d1)[3 0 R/Fit]]>>>>/OCProperties<</OCGs[16 0 R]/D<</OFF[16 0 R]/Order[16 0 R]>>>>/AcroForm<</Fields[17 0 R]/DA(/F1 12 Tf)/DR<</Font<</F1 5 0 R>>>>>>/StructTreeRoot 19 0 R/MarkInfo<</Marked true>>>>".utf8),
            Data("<</Type/Pages/Kids[3 0 R]/Count 1>>".utf8),
            Data("<</Type/Page/Parent 2 0 R/MediaBox[0 0 300 300]/Contents 4 0 R/PieceInfo<</X<</Private(Zebra)/LastModified(D:20200101)>>>>/LastModified(D:20200101)/StructParents 0/Thumb 6 0 R/Resources<</Font<</F1 5 0 R>>/XObject<</I 6 0 R>>/Properties<</L 16 0 R>>>>/Annots[7 0 R 8 0 R 9 0 R 17 0 R 21 0 R]>>".utf8),
            stream("", Data(page.utf8)),
            Data("<</Type/Font/Subtype/Type1/BaseFont/Helvetica>>".utf8),
            stream("/Type/XObject/Subtype/Image/Width 200/Height 200/ColorSpace/DeviceRGB/BitsPerComponent 8/Filter/DCTDecode/Metadata 10 0 R", jpg),
            Data("<</Type/Annot/Subtype/Text/Rect[10 10 30 30]/Contents(Note \\(text\\))/T(Morgan Example)/M(D:20200101)/CreationDate(D:20200101)/NM(id-1)/Popup 8 0 R/P 3 0 R>>".utf8),
            Data("<</Type/Annot/Subtype/Popup/Rect[40 10 90 60]/Parent 7 0 R/P 3 0 R>>".utf8),
            Data("<</Type/Annot/Subtype/Link/Rect[10 200 100 220]/Border[0 0 0]/A<</S/URI/URI(https://example.com)>>>>".utf8),
            stream("/Type/Metadata/Subtype/XML", Data(xmp.utf8)),
            Data("<</Type/Outlines/First 12 0 R/Last 12 0 R/Count 1>>".utf8), Data("<</Title(Chapter)/Parent 11 0 R/Dest[3 0 R/Fit]>>".utf8),
            Data("<</Type/Filespec/F(a.txt)/UF(a.txt)/EF<</F 14 0 R>>>>".utf8), stream("/Type/EmbeddedFile/Params<</ModDate(D:20200101)>>", Data("attached".utf8)),
            Data("null".utf8), Data("<</Type/OCG/Name(Layer)>>".utf8),
            Data("<</Type/Annot/Subtype/Widget/FT/Tx/T(field1)/V(typed)/DA(/F1 12 Tf)/Rect[150 150 250 170]/P 3 0 R/F 4>>".utf8),
            Data("<</Author(Morgan Example)/Title(Secret plan)/Creator(Paintbox)/Company(Acme)/CreationDate(D:20200101000000Z)>>".utf8),
            Data("<</Type/StructTreeRoot/K 20 0 R/ParentTree<</Nums[0[20 0 R]]>>>>".utf8), Data("<</S/Figure/P 19 0 R/Pg 3 0 R/K 0/Alt(C:\\\\Users\\\\morgan\\\\cat.png)>>".utf8),
            Data("<</Type/Annot/Subtype/Link/Rect[10 230 100 240]/Border[0 0 0]/Dest(d1)>>".utf8),
        ]
        var data = Data("%PDF-1.7\n".utf8), places: [Int] = []
        for (index, object) in objects.enumerated() { places.append(data.count); data += Data("\(index + 1) 0 obj\n".utf8) + object + Data("\nendobj\n".utf8) }
        let start = data.count
        data += Data("xref\n0 \(places.count + 1)\n0000000000 65535 f \n".utf8) + Data(places.map { String(format: "%010d 00000 n \n", $0) }.joined().utf8)
        data += Data("trailer\n<</Size \(places.count + 1)/Root 1 0 R/Info 18 0 R/ID[<4142><4344>]>>\nstartxref\n\(start)\n%%EOF\n".utf8)
        // A later version with other words; the old ones stay in the file.
        let fresh = page.replacingOccurrences(of: "Visible words", with: "Current words"), place = data.count
        data += Data("4 0 obj\n".utf8) + stream("", Data(fresh.utf8)) + Data("\nendobj\n".utf8)
        let second = data.count
        data += Data("xref\n4 1\n\(String(format: "%010d", place)) 00000 n \ntrailer\n<</Size \(places.count + 1)/Root 1 0 R/Info 18 0 R/Prev \(start)>>\nstartxref\n\(second)\n%%EOF\n".utf8)
        return data
    }

    private func drawn(_ data: Data) throws -> Data {
        let page = try XCTUnwrap(PDFDocument(data: data)?.page(at: 0))
        let context = CGContext(data: nil, width: 600, height: 600, bitsPerComponent: 8, bytesPerRow: 2400, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(.white)
        context.fill(CGRect(x: 0, y: 0, width: 600, height: 600))
        context.scaleBy(x: 2, y: 2)
        page.draw(with: .mediaBox, to: context)
        return Data(bytes: context.data!, count: 600 * 2400)
    }

    func testPDF() throws {
        let original = try pdf(), result = try output(save(original, "plan.pdf")), clean = try Data(contentsOf: result.url)
        assertGone(["Morgan", "morgan", "Secret plan", "Paintbox", "Acme", "Quagga", "Zebra", "D:2020", "Visible words", "id-1", "Rotterdam", "Kamerawerk", "2026:03:14"], clean, "pdf")
        XCTAssertEqual(try drawn(clean), try drawn(original), "the page looks different")
        let document = try XCTUnwrap(PDFDocument(data: clean)), page = try XCTUnwrap(document.page(at: 0))
        XCTAssertNotNil(clean.range(of: Data("Current words".utf8)))
        XCTAssertEqual(document.outlineRoot?.child(at: 0)?.label, "Chapter")
        XCTAssertNotNil(document.outlineRoot?.child(at: 0)?.destination?.page)
        XCTAssertEqual(page.annotations.count, try XCTUnwrap(PDFDocument(data: original)?.page(at: 0)).annotations.count)
        XCTAssertEqual(page.annotations.first { $0.widgetStringValue != nil }?.widgetStringValue, "typed")
        XCTAssertNotNil(page.annotations.first { $0.url?.host == "example.com" })
        XCTAssertEqual(page.annotations.first { $0.type == "Text" }?.contents, "Note (text)")
        XCTAssertEqual(page.annotations.first { $0.type == "Text" }?.userName, "Author 1")
        for words in ["names", "location", "edit history", "1 comment", "hidden layers", "1 attached file"] { XCTAssertTrue(result.words?.contains(words) == true, "\(words): \(result.words ?? "")") }
        XCTAssertThrowsError(try output(result.url))  // Nothing left to remove.
    }

    // MARK: Trouble

    func testNeverOverwrites() throws {
        let existing = try write("mine", "a clean.pdf")
        XCTAssertEqual(try convert(save(makePDF(pages: ["Hello"]), "a.pdf")).lastPathComponent, "a clean 2.pdf")
        XCTAssertEqual(try String(contentsOf: existing, encoding: .utf8), "mine")
    }

    func testBadFilesFailCleanly() throws {
        try checkBadPDFsAreRejected()
        let files = CleanForSharing.pictures + CleanForSharing.office
        let bad = try files.map { try write("not one", "junk.\($0)") }, empty = try files.map { try save(Data(), "empty.\($0)") }
        let half = try [("jpg", UTType.jpeg), ("png", .png)].map { type -> URL in let data = try photo(type.1); return try save(data.prefix(data.count * 3 / 4), "half.\(type.0)") }
        let locked = try save(Data([0xD0, 0xCF, 0x11, 0xE0]) + Data(count: 600), "locked.docx")
        let signed = try word(body: "<w:p/>", extra: ["_xmlsignatures/sig1.xml": "<x/>"], name: "signed.docx")
        let broken = try word(body: "<w:p>", name: "broken.docx")
        let before = try names
        for file in bad + half + [broken] { expectFailure(.damaged, file) }
        for file in empty { expectFailure(.empty, file) }
        expectFailure(.passwordProtected, locked)
        expectFailure(.signed, signed)
        XCTAssertEqual(try names, before)
    }
}

private extension Output {
    /// Everything the message says.
    var words: String? { ([note].compactMap { $0 } + stillInside).joined(separator: ". ") }
}
