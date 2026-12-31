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

    /// What the app would ask after dropping these files, or nil. Check its `title`, `confirm` and
    /// `check(Secret("…"))`, `size?.check(bytes)`, `text?.check("…")` or `time?.check(TimeRange(start: 1))`.
    /// For pages, look at `pages?.file`; for the others at `choice?.choices` and `picture?.check(PictureSize(width: 100))`. Throws what the user would see if the converter refuses the drop.
    public func question(_ files: [URL], option: String? = nil) throws -> InputRequest? {
        let catalog = Catalog(converters)
        let chosen = option.map { id in catalog.options.first { $0.id == id } } ?? catalog.options.first
        return try catalog.input(for: XCTUnwrap(chosen, "no option \(option ?? "")"), files: files)
    }

    private let progressLock = NSLock()
    private var reports: [JobProgress] = []
    /// What the last `run`, `output` or `convert` reported. Fast jobs may skip some reports.
    public var progress: [JobProgress] { progressLock.withLock { reports } }

    /// Stops a conversion at its first progress report with a fraction, or after `seconds`, and checks that nothing is
    /// left in the test's folder and that it ended soon. Use a sample that takes a few seconds.
    public func checkStoppingLeavesNothing(_ files: [URL], option: String? = nil, password: String? = nil, sizeLimit: Int? = nil, text: String? = nil, timeRange: TimeRange? = nil, pages: [PageChoice]? = nil, choice: String? = nil, pictureSize: PictureSize? = nil, areas: [PageArea]? = nil, signature: Signature? = nil, filling: Filling? = nil, crop: PictureCrop? = nil,
                                           after seconds: TimeInterval = 1, file: StaticString = #filePath, line: UInt = #line) throws {
        let before = try names, job = Job(password: password.map(Secret.init), sizeLimit: sizeLimit, text: text, timeRange: timeRange, pages: pages, choice: choice, pictureSize: pictureSize, areas: areas, signature: signature, filling: filling, crop: crop), catalog = Catalog(converters)
        let chosen = try XCTUnwrap(option.map { id in catalog.options.first { $0.id == id } } ?? converters.first?.info.option)
        let done = expectation(description: "stopped")
        var results: [ConversionResult] = [], stopped: Date?
        let lock = NSLock()
        func stop() {
            lock.withLock { if stopped == nil { stopped = Date() } }
            job.cancel()
        }
        job.onProgress { if ($0.fraction ?? 0) > 0 { stop() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { stop() }
        DispatchQueue.global().async { results = catalog.run(chosen, on: files, job: job); done.fulfill() }
        wait(for: [done], timeout: 200)
        guard let stopped = lock.withLock({ stopped }) else { return XCTFail("it finished before it could be stopped; use a bigger sample", file: file, line: line) }
        XCTAssertLessThan(Date().timeIntervalSince(stopped), 8, "it took too long to stop", file: file, line: line)
        for result in results {
            XCTAssertThrowsError(try result.outcome.get(), "it finished before it could be stopped; use a bigger sample", file: file, line: line) {
                XCTAssertEqual($0 as? ConversionError, .cancelled, file: file, line: line)
            }
        }
        XCTAssertEqual(try names, before, "stopping left something behind", file: file, line: line)
    }

    /// Every byte of a file, or of everything in a folder.
    private func snapshot(_ item: URL) -> [String: Data] {
        guard let paths = try? FileManager.default.subpathsOfDirectory(atPath: item.path) else { return ["": (try? Data(contentsOf: item)) ?? Data()] }
        return Dictionary(uniqueKeysWithValues: paths.map { path in
            let url = item.appendingPathComponent(path)
            if let link = try? FileManager.default.destinationOfSymbolicLink(atPath: url.path) { return (path, Data("link \(link)".utf8)) }
            return (path, (try? Data(contentsOf: url)) ?? Data("folder".utf8))
        })
    }

    /// `password`, `sizeLimit` (in bytes), `text`, `timeRange`, `pages`, `choice`, `pictureSize`, `areas`, `signature`, `filling` and `crop` stand in for what the user would answer. A password must not show up in any name
    /// or message, and no file may be larger than the limit.
    /// Runs a wheel option (the first converter's if none is named), in the background as the app does.
    public func run(_ files: [URL], option: String? = nil, password: String? = nil, sizeLimit: Int? = nil, text: String? = nil, timeRange: TimeRange? = nil, pages: [PageChoice]? = nil, choice: String? = nil, pictureSize: PictureSize? = nil, areas: [PageArea]? = nil, signature: Signature? = nil, filling: Filling? = nil, crop: PictureCrop? = nil, job: Job? = nil) -> [ConversionResult] {
        let job = job ?? Job(password: password.map(Secret.init), sizeLimit: sizeLimit, text: text, timeRange: timeRange, pages: pages, choice: choice, pictureSize: pictureSize, areas: areas, signature: signature, filling: filling, crop: crop)
        progressLock.withLock { reports = [] }
        job.onProgress { [weak self] progress in self?.progressLock.withLock { self?.reports.append(progress) } }
        let catalog = Catalog(converters)
        guard let chosen = option.map({ id in catalog.options.first { $0.id == id } }) ?? converters.first?.info.option else {
            XCTFail("no such option")
            return []
        }
        if let pages {  // As the page window would answer.
            let trouble = PageQuestion.problem(pages, pageCount: files.first.flatMap { PDFDocument(url: $0) }?.pageCount)
            XCTAssertNil(trouble, "the page window never gives this answer: \(trouble ?? "")")
        }
        if let areas {
            let trouble = PageArea.problem(areas, pageCount: files.first.flatMap { PDFDocument(url: $0) }?.pageCount)
            XCTAssertNil(trouble, "the window never gives these areas: \(trouble ?? "")")
        }
        if let filling {
            let trouble = filling.problem(pageCount: files.first.flatMap { PDFDocument(url: $0) }?.pageCount)
            XCTAssertNil(trouble, "the window never gives this: \(trouble ?? "")")
        }
        if let signature {
            let trouble = signature.problem(pageCount: files.first.flatMap { PDFDocument(url: $0) }?.pageCount)
            XCTAssertNil(trouble, "the window never gives this signature: \(trouble ?? "")")
        }
        if let choice {
            let offered = (try? catalog.input(for: chosen, files: files))?.choice?.choices.map(\.id) ?? []
            XCTAssertTrue(offered.contains(choice), "\(choice) isn't one of the choices: \(offered)")
        }
        if let crop {
            let trouble = crop.problem(in: (try? catalog.input(for: chosen, files: files))?.crop?.size)
            XCTAssertNil(trouble, "the window never gives this: \(trouble ?? "")")
        }
        if let pictureSize { XCTAssertTrue(pictureSize.isValid, "the window never gives this size: \(pictureSize)") }
        let before = files.map(snapshot)
        let done = expectation(description: "converted")
        var results: [ConversionResult] = []
        DispatchQueue.global().async {
            results = catalog.run(chosen, on: files, job: job)
            done.fulfill()
        }
        wait(for: [done], timeout: 200)
        XCTAssertEqual(files.map(snapshot), before, "an original changed")
        if let sizeLimit {
            for case .success(let output) in results.map(\.outcome) where output.fileCount == 1 {
                let size = (try? FileManager.default.attributesOfItem(atPath: output.url.path)[.size] as? Int) ?? 0
                XCTAssertLessThanOrEqual(size, sizeLimit, "\(output.url.lastPathComponent) is over the limit")
            }
        }
        if let password, !password.isEmpty {  // Use something distinctive in tests, so this can't match by accident.
            for result in results {
                let shown: String
                switch result.outcome {
                case .success(let output): shown = output.url.path + (output.note ?? "")
                case .failure(let error): shown = error.message
                }
                XCTAssertFalse(shown.contains(password), "the password leaked into: \(shown)")
            }
        }
        return results
    }

    public func output(_ file: URL, option: String? = nil, password: String? = nil, sizeLimit: Int? = nil, text: String? = nil, timeRange: TimeRange? = nil, pages: [PageChoice]? = nil, choice: String? = nil, pictureSize: PictureSize? = nil, areas: [PageArea]? = nil, signature: Signature? = nil, filling: Filling? = nil, crop: PictureCrop? = nil) throws -> Output { try run([file], option: option, password: password, sizeLimit: sizeLimit, text: text, timeRange: timeRange, pages: pages, choice: choice, pictureSize: pictureSize, areas: areas, signature: signature, filling: filling, crop: crop)[0].outcome.get() }

    /// With other choices than the usual ones in Settings, such as `["audio-to-mp3/quality": "best"]`.
    public func output(_ file: URL, option: String, settings: [String: String]) throws -> Output {
        for (key, choice) in settings {
            let offered = converters.map(\.info).flatMap { info in info.settings.filter { "\(info.id)/\($0.id)" == key } }.flatMap(\.choices).map(\.id)
            XCTAssertTrue(offered.contains(choice), "\(choice) isn't one of the choices for \(key): \(offered)")
        }
        let job = Job()
        job.settings = settings
        return try run([file], option: option, job: job)[0].outcome.get()
    }

    public func convert(_ file: URL, option: String? = nil, password: String? = nil, sizeLimit: Int? = nil, text: String? = nil, timeRange: TimeRange? = nil, pages: [PageChoice]? = nil, choice: String? = nil, pictureSize: PictureSize? = nil, areas: [PageArea]? = nil, signature: Signature? = nil, filling: Filling? = nil, crop: PictureCrop? = nil) throws -> URL { try output(file, option: option, password: password, sizeLimit: sizeLimit, text: text, timeRange: timeRange, pages: pages, choice: choice, pictureSize: pictureSize, areas: areas, signature: signature, filling: filling, crop: crop).url }

    public func expectFailure(_ expected: ConversionError, _ url: URL, option: String? = nil, password: String? = nil, sizeLimit: Int? = nil, text: String? = nil, timeRange: TimeRange? = nil, pages: [PageChoice]? = nil, choice: String? = nil, pictureSize: PictureSize? = nil, areas: [PageArea]? = nil, signature: Signature? = nil, filling: Filling? = nil, crop: PictureCrop? = nil, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try output(url, option: option, password: password, sizeLimit: sizeLimit, text: text, timeRange: timeRange, pages: pages, choice: choice, pictureSize: pictureSize, areas: areas, signature: signature, filling: filling, crop: crop), url.lastPathComponent, file: file, line: line) {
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

    /// A blue scribble as the window would give it, 1200 by 400 pixels, on pages of `pdf` with its top left corner at `corner` and
    /// `width` wide, both in fractions of the page. The height follows, so that it keeps its shape.
    public func makeSignature(on pdf: URL, pages: [Int] = [0], corner: CGPoint = CGPoint(x: 0.5, y: 0.7), width: CGFloat = 0.3) throws -> Signature {
        let context = CGContext(data: nil, width: 1200, height: 400, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setStrokeColor(CGColor(srgbRed: 0, green: 0, blue: 0.8, alpha: 1))
        context.setLineWidth(20)
        context.addLines(between: (0...24).map { CGPoint(x: 10 + $0 * 49, y: $0 % 2 == 0 ? 10 : 390) })
        context.strokePath()
        let picture = try XCTUnwrap(NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:]))
        let document = try XCTUnwrap(PDFDocument(url: pdf))
        return Signature(picture: picture, places: try pages.map { index in
            let page = try XCTUnwrap(document.page(at: index)), box = page.bounds(for: .cropBox).size, isTurned = page.rotation % 180 != 0
            let shape = isTurned ? box.height / box.width : box.width / box.height
            return PageArea(index: index, rect: CGRect(x: corner.x, y: corner.y, width: width, height: width * shape / 3))
        })
    }

    /// Keeps a copy for looking at when SNAPSHOT_DIR is set.
    public func keep(_ pdf: URL, _ name: String) {
        guard let target = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] else { return }
        try? Data(contentsOf: pdf).write(to: URL(fileURLWithPath: "\(target)/\(name).pdf"))
    }

    /// Each picture in a test differs, but every run makes the same ones, or a test could fail by chance.
    private var grain: UInt64 = 1

    /// A picture with a smooth gradient and a little grain, like a photo.
    public func grainyPicture(_ side: Int) -> CGImage {
        var pixels = [UInt8](repeating: 255, count: side * side * 4)
        for i in 0..<(side * side) {
            grain = grain &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            let change = Int(grain >> 33) % 17 - 8
            pixels[i * 4] = UInt8(clamping: (i % side) * 255 / side + change)
            pixels[i * 4 + 1] = UInt8(clamping: (i / side) * 255 / side + change)
            pixels[i * 4 + 2] = UInt8(clamping: 100 + change)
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
    public func checkBadPDFsAreRejected(option: String? = nil, password: String? = nil) throws {
        let locked = try save(makePDF(pages: ["secret", "two"], password: "hunter"), "locked.pdf")
        let whole = makePDF(pages: (1...20).map { "Page \($0)" }, picture: grainyPicture(60))
        let cut = try save(whole.prefix(whole.count / 2), "cut.pdf")
        let junk = try write("not a pdf", "junk.pdf")
        let nothing = try save(Data(), "empty.pdf")
        let before = try names
        expectFailure(.passwordProtected, locked, option: option, password: password)
        expectFailure(.damaged, cut, option: option, password: password)
        expectFailure(.damaged, junk, option: option, password: password)
        expectFailure(.empty, nothing, option: option, password: password)
        XCTAssertEqual(try names, before)
    }
}
