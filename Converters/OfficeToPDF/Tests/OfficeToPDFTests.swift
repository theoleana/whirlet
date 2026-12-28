import ConverterCore
import TestKit
import PDFKit
import XCTest
@testable import OfficeToPDFConverter

final class OfficeToPDFTests: ConverterTestCase {
    override var converters: [any Converter] { OfficeToPDFConverter.converters }

    private static let program = "/Applications/LibreOffice.app/Contents/MacOS/soffice"

    /// Samples written by LibreOffice itself and, for text documents, also by Apple's textutil.
    private func requireOffice() throws {
        try XCTSkipUnless(FileManager.default.fileExists(atPath: Self.program), "LibreOffice is not installed")
    }

    private func officeSamples(from source: URL, to formats: [String]) throws {
        let profile = FileManager.default.temporaryDirectory.appendingPathComponent("samples-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: profile) }
        for format in formats {
            try tool(Self.program, ["-env:UserInstallation=\(profile.absoluteString)", "--headless", "--convert-to", format, "--outdir", folder.path, source.path])
        }
    }

    private static let odf = """
        xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" xmlns:style="urn:oasis:names:tc:opendocument:xmlns:style:1.0" \
        xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0" xmlns:table="urn:oasis:names:tc:opendocument:xmlns:table:1.0" \
        xmlns:draw="urn:oasis:names:tc:opendocument:xmlns:drawing:1.0" xmlns:presentation="urn:oasis:names:tc:opendocument:xmlns:presentation:1.0" \
        xmlns:fo="urn:oasis:names:tc:opendocument:xmlns:xsl-fo-compatible:1.0" xmlns:svg="urn:oasis:names:tc:opendocument:xmlns:svg-compatible:1.0" \
        xmlns:of="urn:oasis:names:tc:opendocument:xmlns:of:1.2" office:version="1.2"
        """

    func testTextDocuments() throws {
        try requireOffice()
        let html = try write("""
            <html><head><meta charset=utf-8></head><body><h1>Quarterly report</h1><p>Some <b>bold</b> and <i>italic</i> words, naïve café.</p>
            <ul><li>First point</li><li>Second point</li></ul>
            <table border=1><tr><th>Item</th><th>Cost</th></tr><tr><td>Paper</td><td>£12</td></tr></table></body></html>
            """, "source.html")
        for format in ["docx", "doc", "odt", "rtf"] {
            let file = folder.appendingPathComponent("apple \(format).\(format)")
            try tool("/usr/bin/textutil", ["-convert", format, "-output", file.path, html.path])
            let pdf = try convert(file)
            keep(pdf, "word-\(format)")
            for part in ["Quarterly report", "naïve café", "Second point", "£12"] { XCTAssertTrue(try text(pdf).contains(part), "\(format): \(part)") }
        }
    }

    func testSpreadsheets() throws {
        try requireOffice()
        let cells = (1...30).map { """
            <table:table-row><table:table-cell office:value-type="string"><text:p>Item \($0)</text:p></table:table-cell>\
            <table:table-cell office:value-type="float" office:value="\($0 * 3)"/><table:table-cell table:formula="of:=[.B\($0)]*2" office:value-type="float" office:value="\($0 * 6)"/></table:table-row>
            """ }.joined()
        let source = try write("""
            <?xml version="1.0"?><office:document \(Self.odf) office:mimetype="application/vnd.oasis.opendocument.spreadsheet"><office:body><office:spreadsheet>
            <table:table table:name="Budget">\(cells)</table:table><table:table table:name="Two"><table:table-row><table:table-cell office:value-type="string"><text:p>Second sheet</text:p></table:table-cell></table:table-row></table:table>
            </office:spreadsheet></office:body></office:document>
            """, "budget.fods")
        try officeSamples(from: source, to: ["xlsx", "xls", "ods"])
        for format in ["xlsx", "xls", "ods"] {
            let pdf = try convert(folder.appendingPathComponent("budget.\(format)"))
            keep(pdf, "sheet-\(format)")
            for part in ["Item 30", "180", "Second sheet"] { XCTAssertTrue(try text(pdf).contains(part), "\(format): \(part)") }
        }
        XCTAssertEqual(try names.filter { $0.hasSuffix(".pdf") }, ["budget 2.pdf", "budget 3.pdf", "budget.pdf"])
    }

    func testPresentations() throws {
        try requireOffice()
        func slide(_ n: Int) -> String { """
            <draw:page draw:name="p\(n)" draw:master-page-name="M"><draw:frame svg:x="2cm" svg:y="1cm" svg:width="20cm" svg:height="3cm"><draw:text-box><text:p>Slide \(n) title</text:p></draw:text-box></draw:frame>\
            <draw:rect draw:style-name="blue" svg:x="3cm" svg:y="6cm" svg:width="8cm" svg:height="5cm"><text:p>Box \(n)</text:p></draw:rect></draw:page>
            """ }
        let source = try write("""
            <?xml version="1.0"?><office:document \(Self.odf) office:mimetype="application/vnd.oasis.opendocument.presentation">
            <office:automatic-styles><style:page-layout style:name="L"><style:page-layout-properties fo:page-width="28cm" fo:page-height="15.75cm"/></style:page-layout>
            <style:style style:name="blue" style:family="graphic"><style:graphic-properties draw:fill="solid" draw:fill-color="#3377cc"/></style:style></office:automatic-styles>
            <office:master-styles><style:master-page style:name="M" style:page-layout-name="L"/></office:master-styles>
            <office:body><office:presentation>\(slide(1))\(slide(2))</office:presentation></office:body></office:document>
            """, "talk.fodp")
        try officeSamples(from: source, to: ["pptx", "ppt", "odp"])
        for format in ["pptx", "ppt", "odp"] {
            let pdf = try convert(folder.appendingPathComponent("talk.\(format)"))
            keep(pdf, "slides-\(format)")
            XCTAssertEqual(PDFDocument(url: pdf)?.pageCount, 2, format)
            for part in ["Slide 1 title", "Box 2"] { XCTAssertTrue(try text(pdf).contains(part), "\(format): \(part)") }
        }
    }

    /// Written by hand, so neither LibreOffice nor Apple shaped them to its own liking.
    func testHandWrittenOfficeFiles() throws {
        try requireOffice()
        for (name, parts, expected) in [
            ("sample.docx", OfficeSamples.docx, ["Project summary", "Revenue", "£1,250", "Second page"]),
            ("sample.xlsx", OfficeSamples.xlsx, ["Item", "Notebook", "£12.50", "£37.50"]),
            ("sample.pptx", OfficeSamples.pptx, ["Quarterly results", "Up by 12%", "Blue box"]),
        ] {
            let source = folder.appendingPathComponent("parts \(name)")
            for (path, contents) in parts {
                let file = source.appendingPathComponent(path)
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try contents.write(to: file)
            }
            let file = folder.appendingPathComponent(name)
            try tool("/usr/bin/zip", ["-qrX", file.path, "."], in: source)
            let pdf = try convert(file)
            keep(pdf, "hand-\(file.pathExtension)")
            for part in expected { XCTAssertTrue(try text(pdf).contains(part), "\(name): \(part)") }
        }
    }

    func testDamagedOfficeFiles() throws {
        try requireOffice()
        let html = try write("<h1>Hello</h1>" + (1...300).map { "<p>Paragraph \($0) \(UUID())</p>" }.joined(), "s.html")
        for format in ["docx", "doc", "odt", "rtf"] {
            let good = folder.appendingPathComponent("good.\(format)")
            try tool("/usr/bin/textutil", ["-convert", format, "-output", good.path, html.path])
            let data = try Data(contentsOf: good)
            let cut = folder.appendingPathComponent("cut.\(format)")
            try data.prefix(data.count / 2).write(to: cut)
            let result = run([cut])[0].outcome
            XCTAssertThrowsError(try result.get(), "cut \(format)")
        }
        for kind in ["docx", "doc", "pptx", "ppt", "xlsx", "xls", "odt", "ods", "odp", "rtf"] {
            expectFailure(.damaged, try write("just some words", "junk.\(kind)"))
        }
        // A real ZIP that is not a document.
        try tool("/usr/bin/zip", ["-qj", folder.appendingPathComponent("archive.zip").path, html.path])
        let fake = folder.appendingPathComponent("fake.docx")
        try FileManager.default.copyItem(at: folder.appendingPathComponent("archive.zip"), to: fake)
        XCTAssertThrowsError(try convert(fake))
        XCTAssertEqual(try names.filter { $0.hasSuffix(".pdf") }, [])
    }

    func testMissingLibreOfficeTimeoutAndCancelling() throws {
        let file = try write("{\\rtf1 hello}", "a.rtf")
        // A stand-in that never finishes must be stopped.
        let slow = try write("#!/bin/sh\nexec sleep 60\n", "slow.sh")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: slow.path)
        func result(_ path: String, timeout: TimeInterval, job: Job = Job()) -> ConversionError? {
            let office = OfficeToPDF(libreOffice: .app(name: "LibreOffice", path: path), timeout: timeout)
            if case .failure(let error) = Catalog([office]).run(.pdf, on: [file], job: job)[0].outcome { return error }
            return nil
        }
        XCTAssertEqual(result("/nowhere/soffice", timeout: 5)?.message, "this needs LibreOffice, which isn't in your Applications folder")
        XCTAssertEqual(result(slow.path, timeout: 1), .timedOut)
        let job = Job(), start = Date()
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) { job.cancel() }
        XCTAssertEqual(result(slow.path, timeout: 30, job: job), .cancelled)
        XCTAssertLessThan(Date().timeIntervalSince(start), 5)
    }
}
