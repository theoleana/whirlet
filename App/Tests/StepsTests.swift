import AppKit
@testable import ConverterCore
import ConverterRegistry
@testable import FileConverter
import PDFKit
import SwiftUI
import XCTest

/// Combined options with the real converters, and the page in Settings where they are made.
final class StepsTests: XCTestCase {
    private let suite = "steps-\(UUID().uuidString)", catalog = Catalog(ConverterRegistry.allConverters, extras: [.share, .rename])
    private var defaults: UserDefaults { UserDefaults(suiteName: suite)! }
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("steps-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
    }

    private func pdf(_ name: String, author: String? = "Someone Else", pages: Int = 2) throws -> URL {
        let url = folder.appendingPathComponent(name), context = try XCTUnwrap(CGContext(url as CFURL, mediaBox: nil, author.map { [kCGPDFContextAuthor: $0] as CFDictionary }))
        for page in 1...pages {
            context.beginPDFPage(nil)
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            NSAttributedString(string: "Words on page \(page)", attributes: [.font: NSFont.systemFont(ofSize: 30)]).draw(at: CGPoint(x: 72, y: 500))
            NSGraphicsContext.current = nil
            context.endPDFPage()
        }
        context.closePDF()
        return url
    }

    private func make(_ ids: [String], _ kind: FileKind = .pdf, ending: CombinedOption.Ending? = nil) throws -> CombinedOption {
        let choices = StepChoices(catalog)
        var steps: [CombinedOption.Step] = []
        for id in ids {
            let next = try XCTUnwrap(choices.next(after: steps, kind: kind).first { $0.id == id }, "\(id) isn't offered after \(steps.map(\.option))")
            steps.append(.init(next, answer: choices.question(id, kind)?.usualAnswer))
        }
        return CombinedOption(name: "Mine", kind: kind, steps: steps, ending: ending)
    }

    private func run(_ option: CombinedOption, _ files: [URL], job: Job = Job()) throws -> Output {
        let all = catalog.with([option]), offered = try XCTUnwrap(all.options(for: files).first { $0.id == option.id })
        let done = expectation(description: "done")
        var results: [ConversionResult] = []
        DispatchQueue.global().async {
            results = all.run(offered, on: files, job: job)
            done.fulfill()
        }
        wait(for: [done], timeout: 60)
        return try results[0].outcome.get()
    }

    func testExamplesWithRealConverters() throws {
        let model = StepsModel(catalog, AppSettings(defaults)) {}, original = try pdf("letter.pdf"), before = try Data(contentsOf: original)
        XCTAssertEqual(model.examples.count, 2)
        let clean = try run(model.examples[0].option, [original])
        XCTAssertEqual(clean.url.lastPathComponent, "letter Ready to email.pdf")
        XCTAssertNil(PDFDocument(url: clean.url)?.documentAttributes?[PDFDocumentAttribute.authorAttribute])
        XCTAssertEqual(PDFDocument(url: clean.url)?.string?.contains("Words on page 2"), true)
        // It is searchable and small already, so there is nothing to do, and that is said.
        do { _ = try run(model.examples[1].option, [original]) } catch { XCTAssertTrue((error as? ConversionError)?.isNothingToDo == true, "\(error)") }
        XCTAssertEqual(try Data(contentsOf: original), before)
    }

    func testRealChains() throws {
        let a = try pdf("a.pdf"), b = try pdf("b.pdf"), place = folder.appendingPathComponent("Done")
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        let merged = try run(make(["merge", "page-numbers"], ending: .init(folder: place)), [a, b])
        XCTAssertEqual(merged.url, place.appendingPathComponent("Mine.pdf"))
        XCTAssertEqual(PDFDocument(url: merged.url)?.pageCount, 4)
        let pictures = try run(make(["split", "jpg"]), [a])
        XCTAssertEqual(pictures.fileCount, 2)
        XCTAssertEqual(pictures.url.lastPathComponent, "a")
        let marked = try run(make(["dark", "handout-2"]), [a])
        XCTAssertEqual(PDFDocument(url: marked.url)?.pageCount, 1)
        let locked = try run(make(["clean-for-sharing", "password"]), [a], job: Job(password: Secret("made-up-9")))
        XCTAssertEqual(PDFDocument(url: locked.url)?.isLocked, true)
        XCTAssertEqual(PDFDocument(url: locked.url)?.unlock(withPassword: "made-up-9"), true)
    }

    /// Make a scan searchable, compress it, move it to a folder; then Undo.
    func testScanToFolderAndUndo() throws {
        let place = folder.appendingPathComponent("Done"), scan = folder.appendingPathComponent("scan.pdf")
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        let page = try XCTUnwrap(PDFDocument(url: pdf("typed.pdf", pages: 1))?.page(at: 0)), box = page.bounds(for: .mediaBox), side = 3
        let canvas = try XCTUnwrap(CGContext(data: nil, width: Int(box.width) * side, height: Int(box.height) * side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        canvas.setFillColor(.white)
        canvas.fill(CGRect(x: 0, y: 0, width: canvas.width, height: canvas.height))
        canvas.scaleBy(x: CGFloat(side), y: CGFloat(side))
        page.draw(with: .mediaBox, to: canvas)
        var frame = box
        let context = try XCTUnwrap(CGContext(scan as CFURL, mediaBox: &frame, nil))
        context.beginPDFPage(nil)
        context.draw(try XCTUnwrap(canvas.makeImage()), in: box)
        context.endPDFPage()
        context.closePDF()
        XCTAssertEqual(PDFDocument(url: scan)?.string?.contains("Words"), false)

        let before = try Data(contentsOf: scan), job = Job(), result = try run(make(["searchable", "compress"], ending: .init(folder: place)), [scan], job: job)
        XCTAssertEqual(result.url, place.appendingPathComponent("scan.pdf"))
        XCTAssertEqual(PDFDocument(url: result.url)?.string?.contains("Words on page 1"), true)
        XCTAssertEqual(try Data(contentsOf: scan), before)
        XCTAssertFalse(try XCTUnwrap(UndoRecord(job.saved)).undo { try FileManager.default.removeItem(at: $0) }.feedback.isFailure)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: place.path), [])
    }

    /// Anything that needs a person must stay out. If this fails after a new kind of question was added to `InputRequest`,
    /// add it to `isPassword` there: otherwise it looks like a password here.
    func testWhatCanBeAStep() {
        let choices = StepChoices(catalog), all = Set(StepsModel.kinds.flatMap { choices.next(after: [], kind: $0).map(\.id) })
        XCTAssertTrue(all.isDisjoint(with: ["black-out", "fill", "sign", "crop-margins", "crop", "rename", "edit-pages", "trim", "compare", "unzip", "share"]), "\(all)")
        XCTAssertTrue(all.isSuperset(of: ["compress", "searchable", "clean-for-sharing", "merge", "password", "zip", "resize", "watermark", "pdf"]), "\(all)")
        XCTAssertEqual(all.filter { id in StepsModel.kinds.contains { choices.asksAtEachDrop(id, $0) } }, ["password"])
        for kind in StepsModel.kinds { XCTAssertFalse(choices.next(after: [], kind: kind).isEmpty, "\(kind)") }
    }

    /// A step has the name that the wheel shows, and works at that speed.
    func testAStepShowsTheChosenSpeed() throws {
        let settings = AppSettings(defaults), model = StepsModel(catalog, settings) {}, option = try make(["speed-2"], .video)
        XCTAssertEqual(model.title(option.steps[0]), "2x speed")
        settings.converterSettings["video-speed-2/speed"] = "3x"
        XCTAssertEqual(model.title(option.steps[0]), "3x speed")
        XCTAssertEqual(option.steps[0].called("Other").option, option.steps[0].option)
    }

    /// With eight of the owner's own, eight folders and the bin, still nothing under "More".
    func testFullestPDFWheelHasNothingUnderMore() throws {
        let own = try (0..<8).map { _ in try make(["compress"]) }, all = catalog.with(own)
        for names in [["a.pdf"], ["a.pdf", "b.pdf"]] {
            let folders = FavouriteFolders.options((0..<8).map { URL(fileURLWithPath: "/x/Folder \($0)") })
            let menu = WheelMenu(all.options(for: names.map { URL(fileURLWithPath: "/x/\($0)") }) + folders, favourites: ["compress", "merge"])
            for case .group(let title, _, _) in menu.slices { XCTAssertNotEqual(title, "More") }
            XCTAssertTrue(menu.slices.contains { if case .group("My steps", _, let options) = $0 { return options.count == 8 } else { return false } })
        }
    }

    func testMakingOneInSettings() throws {
        let settings = AppSettings(defaults)
        var changes = 0
        let model = StepsModel(catalog, settings) { changes += 1 }
        model.add()
        XCTAssertTrue(catalog.with(settings.combinedOptions).options == catalog.options, "without a step it isn't on the wheel")
        func now() -> CombinedOption { model.options[0] }
        func add(_ id: String) throws { model.addStep(try XCTUnwrap(model.next(now()).first { $0.id == id }), to: now()) }
        model.rename(now(), "A name that is much too long")
        XCTAssertEqual(now().name.count, CombinedOption.longestName)
        try add("watermark")
        XCTAssertNotNil(model.problem(now()), "it needs its words")
        let unfinished = catalog.with(settings.combinedOptions)
        XCTAssertThrowsError(try unfinished.input(for: XCTUnwrap(unfinished.options.first { $0.id == now().id }), files: [pdf("a.pdf")]))
        model.answer(0, in: now(), .text("Draft"))
        XCTAssertNil(model.problem(now()))
        try add("password")
        XCTAssertEqual(model.next(now()).map(\.id), ["zip"], "nothing else opens a locked PDF")
        XCTAssertFalse(model.canMove(1, by: -1, in: now()))
        XCTAssertFalse(String(describing: defaults.dictionaryRepresentation()["CombinedOptions"]).lowercased().contains("secret"))

        model.pickFolder = { nil }
        model.setEnd(.move, of: now())
        XCTAssertNil(now().ending, "Cancel changes nothing")
        model.pickFolder = { [folder] in folder }
        model.setEnd(.copy, of: now())
        XCTAssertEqual(now().ending, .init(folder: folder, copies: true))
        XCTAssertEqual(settings.combinedOptions, model.options)

        model.setKind(now(), .photo)
        XCTAssertEqual(now().steps, [], "photos have no watermark step")
        settings.starred = [now().id, "pdf"]
        model.delete(now())
        XCTAssertEqual(settings.combinedOptions, [])
        XCTAssertEqual(settings.starred, ["pdf"])
        XCTAssertGreaterThan(changes, 5)
    }

    /// Writes pictures of the page if STEPS_PICTURES names a folder.
    func testPagePictures() throws {
        guard let target = ProcessInfo.processInfo.environment["STEPS_PICTURES"] else { throw XCTSkip("only on request") }
        let settings = AppSettings(defaults)
        settings.combinedOptions = [try make(["watermark", "size-limit", "password"], ending: .init(folder: folder)), try make(["resize", "jpg"], .photo)]
        // The most crowded wheel there can be.
        let all = catalog.with(settings.combinedOptions + [try make(["compress"])]), folders = FavouriteFolders.options((0..<8).map { URL(fileURLWithPath: "/x/Folder \($0)") })
        var tracker = WheelTracker(WheelMenu(all.options(for: [URL(fileURLWithPath: "/x/a.pdf")]) + folders + [BinPlace.slice.option].compactMap { $0 }, favourites: ["compress", "merge"]))
        let place = try XCTUnwrap(tracker.menu.slices.firstIndex { if case .group("My steps", _, _) = $0 { return true } else { return false } })
        tracker.point(at: .segment(place))
        let face = WheelFace(frame: NSRect(x: 0, y: 0, width: 2 * tracker.fullRadius, height: 2 * tracker.fullRadius))
        face.tracker = tracker
        face.isOpaqueWanted = { true }
        let drawn = try XCTUnwrap(face.bitmapImageRepForCachingDisplay(in: face.bounds))
        face.cacheDisplay(in: face.bounds, to: drawn)
        try drawn.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: target).appendingPathComponent("wheel.png"))
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            let model = SettingsModel(catalog: catalog, settings: settings, login: LoginItem(defaults: defaults, isAllowed: false, build: "x")), view = NSHostingView(rootView: SettingsView(model: model, tab: .steps).background(Color(nsColor: .windowBackgroundColor)))
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: SettingsWindow.width, height: 980), styleMask: [.borderless], backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: name)
            window.contentView = view
            RunLoop.main.run(until: Date() + 0.5)
            let picture = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: picture)
            try picture.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: target).appendingPathComponent("steps-\(name == .aqua ? "light" : "dark").png"))
        }
    }
}
