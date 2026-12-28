import AppKit
import PDFKit
import XCTest
import ConverterCore

/// Gives each test its own temporary folder and checks that every file it converts stays byte-identical.
///
/// Subclass it in a converter's Tests folder and return the module's `converters`.
open class ConverterTestCase: XCTestCase {
    public private(set) var folder: URL!

    /// The converters under test.
    open var converters: [any Converter] { [] }

    open override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("FileConverterTests \(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    open override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    public var names: [String] { get throws { try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() } }

    /// Runs a wheel option (the first converter's if none is named), in the background as the app does.
    public func run(_ files: [URL], option: String? = nil, job: Job = Job()) -> [ConversionResult] {
        let catalog = Catalog(converters)
        guard let chosen = option.map({ id in catalog.options.first { $0.id == id } }) ?? converters.first?.info.option else {
            XCTFail("no such option")
            return []
        }
        let before = files.map { try? Data(contentsOf: $0) }
        let done = expectation(description: "converted")
        var results: [ConversionResult] = []
        DispatchQueue.global().async {
            results = catalog.run(chosen, on: files, job: job)
            done.fulfill()
        }
        wait(for: [done], timeout: 200)
        XCTAssertEqual(files.map { try? Data(contentsOf: $0) }, before, "an original changed")
        return results
    }

    public func output(_ file: URL, option: String? = nil) throws -> Output { try run([file], option: option)[0].outcome.get() }

    public func convert(_ file: URL, option: String? = nil) throws -> URL { try output(file, option: option).url }

    public func expectFailure(_ expected: ConversionError, _ url: URL, option: String? = nil, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try output(url, option: option), url.lastPathComponent, file: file, line: line) {
            XCTAssertEqual($0 as? ConversionError, expected, url.lastPathComponent, file: file, line: line)
        }
    }

    public func write(_ text: String, _ name: String, _ encoding: String.Encoding = .utf8) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try XCTUnwrap(text.data(using: encoding)).write(to: url)
        return url
    }

    public func text(_ pdf: URL) throws -> String { try XCTUnwrap(XCTUnwrap(PDFDocument(url: pdf)).string) }

    /// A PDF with real text, one page for each string, optionally with a picture on each page.
    public func makePDF(pages: [String], picture: CGImage? = nil, password: String? = nil, size: CGSize = CGSize(width: 400, height: 300)) -> Data {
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
    public func keep(_ pdf: URL, _ name: String) {
        guard let target = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] else { return }
        try? Data(contentsOf: pdf).write(to: URL(fileURLWithPath: "\(target)/\(name).pdf"))
    }

    /// A picture with a smooth gradient and a little grain, like a photo.
    public func grainyPicture(_ side: Int) -> CGImage {
        var pixels = [UInt8](repeating: 255, count: side * side * 4)
        for i in 0..<(side * side) {
            let grain = Int.random(in: -8...8)
            pixels[i * 4] = UInt8(clamping: (i % side) * 255 / side + grain)
            pixels[i * 4 + 1] = UInt8(clamping: (i / side) * 255 / side + grain)
            pixels[i * 4 + 2] = UInt8(clamping: 100 + grain)
        }
        return CGContext(data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                         space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!.makeImage()!
    }

    public func save(_ data: Data, _ name: String) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    public func contents(_ output: Output) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: output.url.path).sorted()
    }

    /// Runs a command line program to make a sample.
    public func tool(_ path: String, _ arguments: [String], in folder: URL? = nil) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.currentDirectoryURL = folder
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, "\(path) \(arguments)")
    }

    /// Every converter that reads PDFs should turn these away.
    public func checkBadPDFsAreRejected(option: String? = nil) throws {
        let locked = try save(makePDF(pages: ["secret", "two"], password: "hunter"), "locked.pdf")
        let whole = makePDF(pages: (1...20).map { "Page \($0)" }, picture: grainyPicture(60))
        let cut = try save(whole.prefix(whole.count / 2), "cut.pdf")
        let junk = try write("not a pdf", "junk.pdf")
        let nothing = try save(Data(), "empty.pdf")
        let before = try names
        expectFailure(.passwordProtected, locked, option: option)
        expectFailure(.damaged, cut, option: option)
        expectFailure(.damaged, junk, option: option)
        expectFailure(.empty, nothing, option: option)
        XCTAssertEqual(try names, before)
    }
}
