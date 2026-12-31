import AppKit
import ConverterRegistry
import XCTest
@testable import ConverterCore
@testable import FileConverter

/// Copied things from clipboards of their own, never the owner's.
final class CopiedTests: XCTestCase {
    private var board: NSPasteboard!, folder: URL!, defaults: UserDefaults!, suite = ""

    override func setUpWithError() throws {
        _ = NSApplication.shared
        board = NSPasteboard.withUniqueName()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("copied-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        suite = "CopiedTests \(UUID())"
        defaults = UserDefaults(suiteName: suite)!
    }
    override func tearDown() {
        board.releaseGlobally()
        try? FileManager.default.removeItem(at: folder)
        defaults.removePersistentDomain(forName: suite)
    }

    private func picture(_ type: NSBitmapImageRep.FileType) throws -> Data {
        let image = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 30, pixelsHigh: 20, bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        return try XCTUnwrap(image.representation(using: type, properties: [:]))
    }
    private func put(_ items: [(NSPasteboard.PasteboardType, Data)]) {
        board.clearContents()
        items.forEach { board.setData($0.1, forType: $0.0) }
    }

    func testWhatIsOffered() {
        func kind(_ types: [NSPasteboard.PasteboardType]) -> CopiedItem.Kind? { CopiedItem.kind(types) }
        XCTAssertEqual(kind([.string]), .text)
        XCTAssertEqual(kind([.tiff]), .picture)
        XCTAssertEqual(kind([.png, .html, .string]), .picture, "from a browser")
        XCTAssertEqual(kind([.rtf, .string, .tiff]), .text, "from Word or Excel")
        XCTAssertEqual(kind([.fileURL, .string, .tiff]), .files, "from Finder")
        XCTAssertNil(kind([.fileURL, .init("org.nspasteboard.ConcealedType")]))
        XCTAssertNil(kind([.fileURL, .init("com.apple.pasteboard.promised-file-url")]))
        XCTAssertNil(kind([.string, .init("org.nspasteboard.ConcealedType")]), "a password")
        XCTAssertNil(kind([.pdf]))
        XCTAssertNil(CopiedItem.kind(nil))
    }

    func testReading() throws {
        for (type, format, ending) in [(NSPasteboard.PasteboardType.png, NSBitmapImageRep.FileType.png, "png"), (.tiff, .tiff, "png"), (.init("public.jpeg"), .jpeg, "jpg")] {
            put([(type, try picture(format))])
            var item: CopiedItem? = try XCTUnwrap(CopiedItem(from: board))
            let file = try XCTUnwrap(item?.file)
            XCTAssertEqual(file.lastPathComponent, "Copied picture.\(ending)")
            XCTAssertEqual(item?.words, "30 × 20")
            XCTAssertNotNil(NSImage(contentsOf: file))
            item = nil
            XCTAssertFalse(FileManager.default.fileExists(atPath: file.deletingLastPathComponent().path), "nothing stays behind")
        }
        put([(.string, Data("  Dear   Sam,\nthanks – été".utf8))])
        let text = try XCTUnwrap(CopiedItem(from: board))
        XCTAssertEqual(text.words, "Dear Sam, thanks – été")
        XCTAssertEqual(try String(contentsOf: text.file, encoding: .utf8), "  Dear   Sam,\nthanks – été")
        for broken in [[(NSPasteboard.PasteboardType.string, Data(" \n".utf8))], [(.png, Data("no".utf8))], []] {
            put(broken)
            XCTAssertNil(CopiedItem(from: board))
        }
    }

    func testReadyToPaste() throws {
        let text = folder.appendingPathComponent("a.txt"), image = folder.appendingPathComponent("b.png"), pdf = folder.appendingPathComponent("c.pdf")
        try Data("été".utf8).write(to: text)
        try picture(.png).write(to: image)
        try Data("x".utf8).write(to: pdf)
        XCTAssertFalse(CopiedItem.copy([text], to: board))
        XCTAssertEqual(board.string(forType: .string), "été")
        XCTAssertTrue(CopiedItem.copy([image], to: board))
        XCTAssertNotNil(board.data(forType: .png))
        XCTAssertEqual(WheelView.files(on: board).map(\.lastPathComponent), ["b.png"])
        XCTAssertTrue(CopiedItem.copy([text, pdf], to: board))
        XCTAssertEqual(WheelView.files(on: board).map(\.lastPathComponent), ["a.txt", "c.pdf"])
    }

    /// From the copied picture to the result, as after a click on the wheel.
    func testTheWholeWay() throws {
        let settings = AppSettings(defaults), app = AppDelegate(defaults), place = NSPoint(x: 400, y: 400)
        settings.saveFolder = folder
        settings.countsUses = false
        app.clipboard = board
        func work(_ option: WheelOption) throws {
            put([(.png, try picture(.png))])
            app.convert([try XCTUnwrap(held?.file)], with: option, near: place, copied: held)
            let end = Date().addingTimeInterval(20)
            repeat { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) } while (app.isWorking || Date() < end.addingTimeInterval(-19.5)) && Date() < end
        }
        var held: CopiedItem?
        func copy() throws { put([(.png, try picture(.png))]); held = try XCTUnwrap(CopiedItem(from: board)) }
        func saved() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() }

        try copy()
        let first = try XCTUnwrap(held?.file)
        try work(.pdf)
        XCTAssertEqual(try saved(), ["Copied picture.pdf"])
        XCTAssertNotNil(app.lastDrop, "Undo works")
        XCTAssertNil(app.lastCopied)
        XCTAssertNotNil(board.data(forType: .png), "the clipboard is only changed by Copy It")
        held = nil
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.path))

        settings.copiedResult = .paste
        try copy()
        try work(.pdf)
        held = nil
        XCTAssertEqual(try saved(), ["Copied picture.pdf"], "nothing more was saved")
        let ready = try XCTUnwrap(WheelView.files(on: board).first)
        XCTAssertEqual(ready.lastPathComponent, "Copied picture.pdf")
        XCTAssertTrue(FileManager.default.fileExists(atPath: ready.path), "still there to be pasted")

        try copy()
        try work(FavouriteFolders.options([folder])[0])
        XCTAssertEqual(try saved(), ["Copied picture.pdf", "Copied picture.png"], "without the question about moving")
        XCTAssertFalse(settings.knowsAboutMoving)
        XCTAssertTrue(FileManager.default.fileExists(atPath: try XCTUnwrap(held?.file.path)))
    }

    /// The folder wheel itself, for each kind of thing that can be copied.
    func testCopiedIsOnTheFolderWheel() throws {
        let settings = AppSettings(defaults), app = AppDelegate(defaults), place = folder.appendingPathComponent("Favourite", isDirectory: true), file = folder.appendingPathComponent("From Finder.txt")
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        try Data("made up".utf8).write(to: file)
        settings.favouriteFolders = [place]
        settings.countsUses = false
        app.clipboard = board
        defer { app.wheelPanel.cancelChoice(); app.copiedLabel.disappear() }
        func offered() -> [WheelOption] {
            app.chooseFolder()
            defer { app.wheelPanel.cancelChoice() }
            return app.wheelPanel.wheel.tracker.menu.slices.compactMap { if case .option(let option) = $0 { option } else { nil } }
        }
        board.clearContents()
        XCTAssertFalse(offered().contains(.copied))
        put([(.string, Data("words".utf8))])
        XCTAssertTrue(offered().contains(.copied))
        put([(.tiff, try picture(.tiff)), (.html, Data("<img>".utf8))])
        XCTAssertTrue(offered().contains(.copied))
        board.clearContents()
        board.writeObjects([file as NSURL])
        XCTAssertTrue(offered().contains(.copied), "a file from Finder")
        XCTAssertNil(CopiedItem(from: board))
        XCTAssertEqual(CopiedItem.files(from: board).map(\.lastPathComponent), ["From Finder.txt"])

        // Screenshot is with the apps, and on the wheel only without them.
        XCTAssertFalse(offered().contains(.screenshot))
        app.chooseFolder()
        XCTAssertEqual(app.wheelPanel.apps.row.apps.last, .screenshot)
        app.wheelPanel.cancelChoice()
        settings.openAppsPlace = .off
        XCTAssertTrue(offered().contains(.screenshot))

        // A copied file goes to a favourite folder as a copy, although dropped files are moved there.
        app.chooseFolder()
        app.wheelPanel.wheel.onChoose(.copied)
        let end = Date().addingTimeInterval(10)
        while Date() < end, !app.copiedLabel.isVisible { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        XCTAssertTrue(app.wheelPanel.isChoosing)
        app.wheelPanel.wheel.onChoose(FavouriteFolders.options([place])[0])
        while Date() < end, app.isWorking || app.lastDrop == nil { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: place.appendingPathComponent("From Finder.txt").path))
        XCTAssertFalse(app.copiedLabel.isVisible)
    }

    /// Steps that end in a folder really save something, also when results are only pasted. Then Undo has to know.
    func testStepsThatEndInAFolder() throws {
        let settings = AppSettings(defaults), place = folder.appendingPathComponent("Done", isDirectory: true)
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        settings.countsUses = false
        settings.copiedResult = .paste
        let plain = Catalog(ConverterRegistry.allConverters), pdf = try XCTUnwrap(plain.options.first { $0.id == "pdf" })
        for copies in [true, false] {
            settings.combinedOptions = [CombinedOption(name: "File it", kind: .photo, steps: [.init(pdf)], ending: .init(folder: place, copies: copies))]
            let app = AppDelegate(defaults), option = try XCTUnwrap(plain.with(settings.combinedOptions).options.first { $0.title == "File it" })
            app.clipboard = board
            put([(.png, try picture(.png))])
            let item = try XCTUnwrap(CopiedItem(from: board)), names = { try FileManager.default.contentsOfDirectory(atPath: place.path) }, count = try names().count
            app.convert([item.file], with: option, near: NSPoint(x: 400, y: 400), copied: item)
            let end = Date().addingTimeInterval(20)
            while Date() < end, app.lastDrop == nil { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
            XCTAssertEqual(try names().count, count + 1)
            XCTAssertNotNil(app.lastDrop, "Undo works")
            XCTAssertEqual(WheelView.files(on: board).map(\.pathExtension), copies ? ["pdf"] : [], "ready to paste only if it isn't just in the folder")
        }
    }
}
