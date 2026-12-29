import ConverterCore
import TestKit
import XCTest
@testable import OfficeAndMarkdownConverter

final class OfficeAndMarkdownTests: ConverterTestCase {
    override var converters: [any Converter] { OfficeAndMarkdownConverter.converters }

    /// `FC_PANDOC` may name a copy that isn't installed.
    override func setUpWithError() throws {
        try super.setUpWithError()
        if let copy = ProcessInfo.processInfo.environment["FC_PANDOC"] { Pandoc.tool = .app(name: "pandoc", path: copy) }
    }

    private func needPandoc() throws {
        try XCTSkipIf((try? Pandoc.tool.locate()) == nil, "pandoc is not installed")
    }

    func testWithoutPandocItSaysHowToGetIt() throws {
        let tool = Pandoc.tool
        defer { Pandoc.tool = tool }
        Pandoc.tool = .app(name: "pandoc", path: "/nowhere/pandoc")
        let missing = ConversionError("this needs pandoc, which isn't in your Applications folder")
        expectFailure(missing, try write("hello", "a.md"), option: "word")
        expectFailure(missing, try write("hello", "b.md"), option: "powerpoint")
        expectFailure(missing, try save(Data([0x50, 0x4B, 3, 4]), "c.docx"), option: "markdown")
        // An old one, which answers that it doesn't know slides.
        let old = try write("#!/bin/sh\nexit 21\n", "old")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: old.path)
        Pandoc.tool = .app(name: "pandoc", path: old.path)
        expectFailure(.oldPandoc, try save(Data([0x50, 0x4B, 3, 4]), "d.pptx"), option: "markdown")
    }

    private let sample = """
        # Café report

        Intro with **bold**, *italic* and a [link](https://example.com).

        ## Steps
        1. First
           - inner
        2. Second

        | Name | Count |
        |---|---:|
        | Pears | 12 |

        ```
        let a = 1
          b
        ```

        Formula $x^2$ here.

        ![My picture](my%20pic.png)
        ![Far](https://example.com/none.png)
        ![Gone](gone.png)

        """

    private func picture() throws {
        let image = NSBitmapImageRep(cgImage: grainyPicture(40))
        _ = try save(XCTUnwrap(image.representation(using: .png, properties: [:])), "my pic.png")
    }

    /// A part of an Office file, which is a ZIP.
    private func part(_ file: URL, _ name: String) throws -> String {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = ["-p", file.path, name]
        process.standardOutput = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    func testThereAndBack() throws {
        try needPandoc()
        try picture()
        for type in ["docx", "pptx"] {
            let made = try output(write(sample, "\(type).md"), option: type == "docx" ? "word" : "powerpoint")
            XCTAssertEqual(made.url.lastPathComponent, "\(type).\(type)")
            XCTAssertEqual(made.note, "2 pictures left out: online or not found")
            let back = try output(made.url, option: "markdown")
            XCTAssertEqual(back.url.lastPathComponent, "\(type) markdown")
            XCTAssertEqual(back.note, "The text and 1 picture")
            XCTAssertEqual(Set(try contents(back)), ["\(type).md", "picture-1.png"])
            let text = try String(contentsOf: back.url.appendingPathComponent("\(type).md"), encoding: .utf8)
            for piece in ["# Café report", "**bold**, *italic*", "[link](https://example.com)", "## Steps", "1.  First", "- inner", "| Pears", "picture-1.png)", "$x^{2}$", "Far", "Gone"] {
                XCTAssertTrue(text.contains(piece), "\(type): \(piece)\n\(text)")
            }
            XCTAssertFalse(text.contains("<img"), type)
            if type == "docx" { XCTAssertTrue(text.contains("```\nlet a = 1\n  b\n```"), text) }
        }
    }

    func testWithoutPicturesItIsOneFile() throws {
        try needPandoc()
        let word = try convert(write("Hello *there*", "a.md"), option: "word")
        let back = try convert(word, option: "markdown")
        XCTAssertEqual(back.lastPathComponent, "a 2.md")
        XCTAssertEqual(try String(contentsOf: back, encoding: .utf8), "Hello *there*\n")
    }

    func testLongTextGoesOnToMoreSlides() throws {
        try needPandoc()
        let points = (1...30).map { "- point \($0)" }.joined(separator: "\n"), prose = (1...60).map { "This is sentence number \($0) of many." }.joined(separator: " ")
        let file = try convert(write("## Long\n\n\(points)\n\n## Prose\n\n\(prose)\n\n---\n\nLast", "a.md"), option: "powerpoint")
        var slides: [String] = []
        while case let slide = try part(file, "ppt/slides/slide\(slides.count + 1).xml"), !slide.isEmpty { slides.append(slide) }
        XCTAssertEqual(slides.filter { $0.contains(">Long<") }.count, 4)
        XCTAssertGreaterThan(slides.filter { $0.contains(">Prose<") }.count, 3)
        for number in 1...30 { XCTAssertEqual(slides.filter { $0.contains("point \(number)<") || $0.contains(">\(number)<") }.isEmpty, false, "\(number)") }
        XCTAssertLessThanOrEqual(slides.map { $0.components(separatedBy: "<a:p>").count - 2 }.max() ?? 0, 10)
        XCTAssertTrue(try XCTUnwrap(slides.last).contains("Last"))
    }

    /// The document can't make pandoc read other files, run anything or go online.
    func testNothingHidden() throws {
        try needPandoc()
        let secret = try write("TOP-SECRET", "secret.txt")
        let text = "---\ntitle: T\nbibliography: \(secret.path)\ninclude-before: \(secret.path)\n---\n\n![x](secret.txt)\n\n<iframe src=\"\(secret.path)\"></iframe>\n\nBody"
        for (option, main) in [("word", "word/document.xml"), ("powerpoint", "ppt/slides/slide2.xml")] {
            let file = try convert(write(text, "\(option).md"), option: option)
            XCTAssertFalse(try part(file, "*").contains("TOP-SECRET"))
            XCTAssertTrue(try part(file, main).contains("Body"), option)
        }
        let pandoc = try Pandoc(folder), planted = FileManager.default.temporaryDirectory.appendingPathComponent("planted-\(UUID().uuidString)")
        XCTAssertThrowsError(try pandoc.run(["-f", "gfm", secret.path, "-o", planted.path], in: folder, job: Job()))
        XCTAssertFalse(FileManager.default.fileExists(atPath: planted.path))
    }

    func testNeverOverwrites() throws {
        try needPandoc()
        let existing = try write("mine", "a.docx")
        XCTAssertEqual(try convert(write("hello", "a.md"), option: "word").lastPathComponent, "a 2.docx")
        XCTAssertEqual(try String(contentsOf: existing, encoding: .utf8), "mine")
    }

    func testOtherEncodings() throws {
        try needPandoc()
        for (name, encoding) in [("wide", String.Encoding.utf16), ("old", .windowsCP1252)] {
            let word = try convert(write("Café", "\(name).md", encoding), option: "word")
            XCTAssertTrue(try part(word, "word/document.xml").contains("Café"), name)
        }
    }

    func testBadFilesFailCleanly() throws {
        try needPandoc()
        let good = try Data(contentsOf: convert(write(sample, "good.md"), option: "word"))
        expectFailure(.empty, try save(Data(), "empty.md"), option: "word")
        expectFailure(.empty, try write(" \n", "blank.md"), option: "powerpoint")
        expectFailure(.damaged, try save(Data([1, 0, 2, 0]), "junk.md"), option: "word")
        expectFailure(.empty, try save(Data(), "empty.docx"), option: "markdown")
        expectFailure(.damaged, try write("junk", "junk.pptx"), option: "markdown")
        expectFailure(.damaged, try save(good.prefix(good.count / 2), "cut.docx"), option: "markdown")
        expectFailure(.passwordProtected, try save(Data([0xD0, 0xCF, 0x11, 0xE0]) + "EncryptedPackage".data(using: .utf16LittleEndian)!, "locked.docx"), option: "markdown")
        XCTAssertEqual(try names, ["blank.md", "cut.docx", "empty.docx", "empty.md", "good.docx", "good.md", "junk.md", "junk.pptx", "locked.docx"])
    }
}
