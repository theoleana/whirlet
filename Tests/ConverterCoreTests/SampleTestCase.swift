import AppKit
import PDFKit
import XCTest
@testable import ConverterCore

/// Gives each test its own temporary folder and checks that every file it converts stays byte-identical.
class SampleTestCase: XCTestCase {
    var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("FileConverterTests \(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    var names: [String] { get throws { try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() } }

    /// Converts in the background, as the app does, while the main thread keeps running.
    func run(_ operation: ConverterCore.Operation, _ files: [URL]) -> [ConversionResult] {
        let before = files.map { try? Data(contentsOf: $0) }
        let done = expectation(description: "converted")
        var results: [ConversionResult] = []
        DispatchQueue.global().async {
            results = Converter.run(operation, on: files)
            done.fulfill()
        }
        wait(for: [done], timeout: 200)
        XCTAssertEqual(files.map { try? Data(contentsOf: $0) }, before, "an original changed")
        return results
    }

    func output(_ operation: ConverterCore.Operation, _ file: URL) throws -> Output { try run(operation, [file])[0].outcome.get() }

    func convert(_ file: URL) throws -> URL { try output(.toPDF, file).url }

    func expectFailure(_ expected: ConversionError, _ url: URL, _ operation: ConverterCore.Operation = .toPDF, line: UInt = #line) {
        XCTAssertThrowsError(try output(operation, url), url.lastPathComponent, line: line) {
            XCTAssertEqual($0 as? ConversionError, expected, url.lastPathComponent, line: line)
        }
    }

    func write(_ text: String, _ name: String, _ encoding: String.Encoding = .utf8) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try XCTUnwrap(text.data(using: encoding)).write(to: url)
        return url
    }

    func text(_ pdf: URL) throws -> String { try XCTUnwrap(XCTUnwrap(PDFDocument(url: pdf)).string) }

    /// A PDF with real text, one page for each string, optionally with a picture on each page.
    func makePDF(pages: [String], picture: CGImage? = nil, password: String? = nil, size: CGSize = CGSize(width: 400, height: 300)) -> Data {
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: size)
        let options = password.map { [kCGPDFContextUserPassword: $0, kCGPDFContextOwnerPassword: $0] as CFDictionary }
        let context = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, options)!
        for page in pages {
            context.beginPDFPage(nil)
            if let picture { context.draw(picture, in: CGRect(x: 20, y: 20, width: 200, height: 200)) }
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: page, attributes: [.font: NSFont.systemFont(ofSize: 24)]))
            context.textPosition = CGPoint(x: 20, y: size.height - 40)
            CTLineDraw(line, context)
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }

    /// Keeps a copy for looking at when SNAPSHOT_DIR is set.
    func keep(_ pdf: URL, _ name: String) {
        guard let target = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] else { return }
        try? Data(contentsOf: pdf).write(to: URL(fileURLWithPath: "\(target)/\(name).pdf"))
    }
}
