import AppKit
import ConverterCore
import TestKit
import XCTest
@testable import CompressOfficeConverter

final class CompressOfficeTests: ConverterTestCase {
    override var converters: [any Converter] { CompressOfficeConverter.converters }

    private let main = "http://schemas.openxmlformats.org"
    private let head = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>"

    private func encoded(_ image: CGImage, _ type: NSBitmapImageRep.FileType, _ quality: Double = 1) -> Data {
        NSBitmapImageRep(cgImage: image).representation(using: type, properties: [.compressionFactor: quality])!
    }

    /// Flat colours with a see-through edge, or solid.
    private func drawing(_ side: Int, isClear: Bool) -> CGImage {
        let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        if !isClear { context.setFillColor(gray: 1, alpha: 1); context.fill(CGRect(x: 0, y: 0, width: side, height: side)) }
        context.setFillColor(red: 0, green: 0.5, blue: 0.2, alpha: 1)
        context.fillEllipse(in: CGRect(x: side / 4, y: side / 4, width: side / 2, height: side / 2))
        return context.makeImage()!
    }

    /// A Word file with these pictures one below the other.
    private func docx(_ pictures: [(name: String, data: Data)], _ name: String, extra: [String: Data] = [:]) throws -> URL {
        let shown = pictures.indices.map { index in
            """
            <w:p><w:r><w:t>Picture \(index + 1)</w:t></w:r></w:p><w:p><w:r><w:drawing><wp:inline><wp:extent cx="1800000" cy="1800000"/><wp:docPr id="\(index + 1)" name="p"/><a:graphic><a:graphicData uri="\(main)/drawingml/2006/picture"><pic:pic><pic:nvPicPr><pic:cNvPr id="\(index + 1)" name="p"/><pic:cNvPicPr/></pic:nvPicPr><pic:blipFill><a:blip r:embed="rId\(index + 1)"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill><pic:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="1800000" cy="1800000"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></pic:spPr></pic:pic></a:graphicData></a:graphic></wp:inline></w:drawing></w:r></w:p>
            """
        }.joined()
        let links = pictures.enumerated().map { "<Relationship Id=\"rId\($0.offset + 1)\" Type=\"\(main)/officeDocument/2006/relationships/image\" Target=\"media/\($0.element.name)\"/>" }.joined()
        var parts: [String: Data] = [
            "[Content_Types].xml": Data("\(head)<Types xmlns=\"\(main)/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Default Extension=\"png\" ContentType=\"image/png\"/><Default Extension=\"jpeg\" ContentType=\"image/jpeg\"/><Override PartName=\"/word/document.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml\"/></Types>".utf8),
            "_rels/.rels": Data("\(head)<Relationships xmlns=\"\(main)/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"\(main)/officeDocument/2006/relationships/officeDocument\" Target=\"word/document.xml\"/></Relationships>".utf8),
            "word/document.xml": Data("\(head)<w:document xmlns:w=\"\(main)/wordprocessingml/2006/main\" xmlns:r=\"\(main)/officeDocument/2006/relationships\" xmlns:wp=\"\(main)/drawingml/2006/wordprocessingDrawing\" xmlns:a=\"\(main)/drawingml/2006/main\" xmlns:pic=\"\(main)/drawingml/2006/picture\"><w:body>\(shown)</w:body></w:document>".utf8),
            "word/_rels/document.xml.rels": Data("\(head)<Relationships xmlns=\"\(main)/package/2006/relationships\">\(links)</Relationships>".utf8),
        ]
        for picture in pictures { parts["word/media/\(picture.name)"] = picture.data }
        parts.merge(extra) { $1 }
        return try zip(parts, name)
    }

    private func zip(_ parts: [String: Data], _ name: String) throws -> URL {
        let staging = FileManager.default.temporaryDirectory.appendingPathComponent("parts-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: staging) }
        for (path, data) in parts {
            let url = staging.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url)
        }
        let result = folder.appendingPathComponent(name)
        try tool("/usr/bin/zip", ["-q", "-r", "-X", result.path, "."], in: staging)
        return result
    }

    private func picture(_ archive: Archive, _ name: String) throws -> NSBitmapImageRep { try XCTUnwrap(NSBitmapImageRep(data: archive.read(name)), name) }

    func testShrinksPicturesAndKeepsEverythingElse() throws {
        let source = try docx([
            ("image1.png", encoded(grainyPicture(1500), .png)),             // A photo pasted as PNG: becomes a JPEG.
            ("image2.jpeg", encoded(grainyPicture(3000), .jpeg)),           // Too many pixels.
            ("image3.png", encoded(drawing(2600, isClear: true), .png)),    // See-through: must stay PNG.
            ("image4.png", encoded(drawing(300, isClear: false), .png)),    // Small already: left alone.
            ("image1.jpg", encoded(grainyPicture(100), .jpeg, 0.5)),        // Has the name that image1.png would get.
        ], "essay.docx", extra: ["word/media/clip.mp4": Data((0..<5000).map { UInt8(truncatingIfNeeded: $0 * 7) })])
        let result = try output(source)
        XCTAssertEqual(result.url.lastPathComponent, "essay compressed.docx")
        XCTAssertNotNil(result.note)
        if let target = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] {
            for (url, name) in [(source, "office-before"), (result.url, "office-after")] { try? Data(contentsOf: url).write(to: URL(fileURLWithPath: "\(target)/\(name).docx")) }
        }
        let before = try Archive(Data(contentsOf: source)), after = try Archive(Data(contentsOf: result.url))
        XCTAssertLessThan(try Data(contentsOf: result.url).count, try Data(contentsOf: source).count / 4)
        try tool("/usr/bin/unzip", ["-t", result.url.path])

        XCTAssertFalse(after.contains("word/media/image1.png"))
        XCTAssertEqual(try picture(after, "word/media/image1_2.jpg").pixelsWide, 1500)
        XCTAssertEqual(try picture(after, "word/media/image2.jpeg").pixelsWide, 2000)
        let clear = try picture(after, "word/media/image3.png")
        XCTAssertEqual(try XCTUnwrap(clear.colorAt(x: 2, y: 2)).alphaComponent, 0)
        XCTAssertEqual(try XCTUnwrap(clear.colorAt(x: clear.pixelsWide / 2, y: clear.pixelsHigh / 2)).alphaComponent, 1)
        for name in ["word/document.xml", "word/media/image4.png", "word/media/image1.jpg", "word/media/clip.mp4", "_rels/.rels"] {
            XCTAssertEqual(try after.read(name), try before.read(name), name)
        }
        // Every link leads to a picture, and its type is listed.
        let links = try XMLDocument(data: after.read("word/_rels/document.xml.rels")), types = try XMLDocument(data: after.read("[Content_Types].xml"))
        let targets = try links.nodes(forXPath: "//@Target").compactMap(\.stringValue)
        XCTAssertEqual(targets, ["media/image1_2.jpg", "media/image2.jpeg", "media/image3.png", "media/image4.png", "media/image1.jpg"])
        for target in targets { XCTAssertTrue(after.contains("word/" + target), target) }
        XCTAssertEqual(try types.nodes(forXPath: "//*[local-name()='Default'][@Extension='jpg']/@ContentType").map(\.stringValue), ["image/jpeg"])
        // Again: a new name. And the result has nothing left to gain.
        XCTAssertEqual(try convert(source).lastPathComponent, "essay compressed 2.docx")
        expectFailure(.nothingToShrink, result.url)
    }

    func testSizeOfPictures() throws {
        let source = try docx([("image1.jpeg", encoded(grainyPicture(3600), .jpeg))], "essay.docx")
        var sizes: [Int] = []
        for (choice, width) in [("smaller", 1200), ("standard", 2000), ("sharper", 3000)] {
            let data = try Data(contentsOf: output(source, option: "compress", settings: ["compress-office/quality": choice]).url)
            XCTAssertEqual(try picture(Archive(data), "word/media/image1.jpeg").pixelsWide, width)
            sizes.append(data.count)
        }
        XCTAssertEqual(sizes, sizes.sorted())
    }

    func testSlidesUsePathsWithDots() throws {
        let slide = "ppt/slides/_rels/slide1.xml.rels"
        func links(_ target: String) -> Data { Data("<Relationships xmlns=\"\(main)/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"x\" Target=\"\(target)\"/><Relationship Id=\"rId2\" Type=\"y\" Target=\"https://example.com/ppt/media/a.png\" TargetMode=\"External\"/></Relationships>".utf8) }
        let source = try zip([
            "[Content_Types].xml": Data("<Types xmlns=\"\(main)/package/2006/content-types\"><Default Extension=\"png\" ContentType=\"image/png\"/></Types>".utf8),
            "ppt/media/a.png": encoded(grainyPicture(1200), .png), slide: links("../media/a.png"), "ppt/slideMasters/_rels/m.xml.rels": links("/ppt/media/a.png"),
        ], "talk.pptx")
        let after = try Archive(Data(contentsOf: convert(source)))
        XCTAssertTrue(after.contains("ppt/media/a.jpg"))
        XCTAssertTrue(String(decoding: try after.read(slide), as: UTF8.self).contains("\"../media/a.jpg\""))
        XCTAssertTrue(String(decoding: try after.read("ppt/slideMasters/_rels/m.xml.rels"), as: UTF8.self).contains("\"/ppt/media/a.jpg\""))
        XCTAssertTrue(String(decoding: try after.read(slide), as: UTF8.self).contains("https://example.com/ppt/media/a.png"))
    }

    func testBadFilesAreExplained() throws {
        let good = try Data(contentsOf: docx([("image1.png", encoded(grainyPicture(900), .png))], "good.docx"))
        let plain = try docx([], "plain.docx"), signed = try docx([], "signed.docx", extra: ["_xmlsignatures/sig1.xml": Data("<a/>".utf8)])
        let cut = try save(good.prefix(good.count / 2), "cut.docx"), junk = try write("not a zip", "junk.pptx"), nothing = try save(Data(), "empty.docx")
        let locked = try save(Data([0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]) + Data(count: 600), "locked.docx")
        var bent = good
        let start = try XCTUnwrap(bent.range(of: Data("image1.png".utf8))).upperBound + 5000
        for index in start..<start + 50 { bent[index] ^= 0xFF }
        let bad = try save(bent, "bent.docx"), before = try names
        expectFailure(.nothingToShrink, plain)
        expectFailure(.signed, signed)
        expectFailure(.damaged, cut)
        expectFailure(.damaged, junk)
        expectFailure(.empty, nothing)
        expectFailure(.passwordProtected, locked)
        expectFailure(.damaged, bad)
        XCTAssertEqual(try names, before)
    }
}
