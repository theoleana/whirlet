import ConverterCore
import PDFKit
import TestKit
import XCTest
@testable import PDFToSlidesConverter

final class PDFToSlidesTests: ConverterTestCase {
    override var converters: [any Converter] { PDFToSlidesConverter.converters }

    /// Unpacks with macOS's own unzip, which also checks every checksum.
    private func unpacked(_ file: URL) throws -> URL {
        let target = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: folder, create: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: target) }
        try tool("/usr/bin/unzip", ["-q", file.path, "-d", target.path])
        return target
    }

    private func xml(_ folder: URL, _ path: String) throws -> String { try XMLDocument(contentsOf: folder.appendingPathComponent(path)).xmlString }

    func testOneSlideForEachPage() throws {
        let made = try XCTUnwrap(PDFDocument(data: makePDF(pages: ["Fish & <chips>", "Second"], size: CGSize(width: 960, height: 540))))
        let tall = try XCTUnwrap(PDFDocument(data: makePDF(pages: ["Tall"], picture: grainyPicture(200), size: CGSize(width: 300, height: 600)))?.page(at: 0))
        made.insert(tall, at: 2)
        let result = try output(save(XCTUnwrap(made.dataRepresentation()), "Lecture.pdf"))
        XCTAssertEqual(result.url.lastPathComponent, "Lecture.pptx")
        XCTAssertEqual(result.note, "Each slide is a picture of its page, with the words in the notes")
        keep(result.url, "slides")

        let parts = try unpacked(result.url)
        XCTAssertTrue(try xml(parts, "ppt/presentation.xml").contains(#"<p:sldSz cx="12192000" cy="6858000""#))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: parts.path + "/ppt/media").count, 3)
        let notes = try XMLDocument(contentsOf: parts.appendingPathComponent("ppt/notesSlides/notesSlide1.xml"))
        XCTAssertEqual(notes.stringValue, "Fish & <chips>")
        // The tall page is in the middle, as high as the slide.
        XCTAssertTrue(try xml(parts, "ppt/slides/slide3.xml").contains(#"<a:off x="4381500" y="0"></a:off><a:ext cx="3429000" cy="6858000">"#))
        let picture = try XCTUnwrap(NSBitmapImageRep(data: Data(contentsOf: parts.appendingPathComponent("ppt/media/image1.png"))))
        XCTAssertEqual([picture.pixelsWide, picture.pixelsHigh], [2880, 1620])

        // Every part is named in the list of contents, everything referred to is there, and all of it is proper XML.
        let types = try xml(parts, "[Content_Types].xml")
        for name in try FileManager.default.subpathsOfDirectory(atPath: parts.path) {
            let path = "/" + name, file = parts.appendingPathComponent(name)
            if file.pathExtension == "xml" {
                XCTAssertNoThrow(try XMLDocument(contentsOf: file), path)
                if !path.contains("[") { XCTAssertTrue(types.contains("PartName=\"\(path)\""), path) }
            } else if file.pathExtension == "rels" {
                let base = file.deletingLastPathComponent().deletingLastPathComponent()
                for link in try XMLDocument(contentsOf: file).nodes(forXPath: "//@Target") {
                    let target = base.appendingPathComponent(try XCTUnwrap(link.stringValue)).standardizedFileURL
                    XCTAssertTrue(FileManager.default.fileExists(atPath: target.path), "\(path): \(target.path)")
                }
            }
        }
    }

    func testTurnedAndTinyPages() throws {
        let made = try XCTUnwrap(PDFDocument(data: makePDF(pages: ["A"], size: CGSize(width: 20, height: 40))))
        made.page(at: 0)?.rotation = 90
        let parts = try unpacked(convert(save(XCTUnwrap(made.dataRepresentation()), "a.pdf")))
        XCTAssertTrue(try xml(parts, "ppt/presentation.xml").contains(#"<p:sldSz cx="1828800" cy="914400""#))
    }

    func testScanHasNoWords() throws {
        let result = try output(save(makePDF(pages: [""], picture: grainyPicture(50)), "scan.pdf"))
        XCTAssertEqual(result.note, "Each slide is a picture of its page")
    }

    func testNeverOverwrites() throws {
        _ = try write("mine", "a.pptx")
        XCTAssertEqual(try convert(save(makePDF(pages: ["A"]), "a.pdf")).lastPathComponent, "a 2.pptx")
    }

    func testStoppingLeavesNothing() throws {
        try checkStoppingLeavesNothing([save(makePDF(pages: (1...60).map { "Page \($0)" }), "long.pdf")])
    }

    func testControlCharacters() { XCTAssertEqual(Presentation.escaped("a\u{0}\u{C}\tb "), "a b") }

    func testLockedAndDamagedPDFsFail() throws { try checkBadPDFsAreRejected() }
}
