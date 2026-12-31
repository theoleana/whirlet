import XCTest
@testable import ConverterCore

/// Uses a pretend Bin, except for one test that puts its own file in the real one and takes it out again.
final class FileBinTests: XCTestCase {
    private var root: URL!, trashed: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("FileBin-\(UUID().uuidString)")
        trashed = root.appendingPathComponent("Pretend")
        try FileManager.default.createDirectory(at: trashed, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    private func write(_ text: String, _ name: String) throws -> URL {
        let url = root.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return url
    }
    private func read(_ name: String) -> String? { try? String(contentsOf: root.appendingPathComponent(name), encoding: .utf8) }
    private var pretend: FileBin {
        var bin = FileBin(), count = 0
        bin.trash = { [trashed] file in
            count += 1
            let place = trashed!.appendingPathComponent("\(count) \(file.lastPathComponent)")  // The Bin may choose another name.
            try FileManager.default.moveItem(at: file, to: place)
            return place
        }
        return bin
    }

    func testPutsBack() throws {
        let files = [try write("a", "a.txt"), try write("b", "Folder/b.txt").deletingLastPathComponent()], (feedback, record) = pretend.run(files)
        XCTAssertEqual(feedback, Feedback(title: "Moved 2 items to the Bin"))
        XCTAssertNil(read("a.txt"))
        let undo = try XCTUnwrap(record)
        XCTAssertEqual([undo.name, undo.explanation], ["a.txt and 1 more", "Puts what the last drop put in the Bin back where it was."])
        _ = try write("new", "a.txt")
        let (back, rest) = undo.takeBack()
        XCTAssertEqual(back, Feedback(title: "Put 2 items back", details: ["There is another a.txt now, so this one is a 2.txt."]))
        XCTAssertNil(rest)
        XCTAssertEqual(["a.txt", "a 2.txt", "Folder/b.txt"].map(read), ["new", "a", "b"])
    }

    func testEmptiedBin() throws {
        let record = pretend.run([try write("a", "a.txt")]).record
        for name in try FileManager.default.contentsOfDirectory(atPath: trashed.path) { try FileManager.default.removeItem(at: trashed.appendingPathComponent(name)) }
        XCTAssertEqual(record?.takeBack().feedback, Feedback(title: "Nothing was undone", details: ["a.txt isn't in the Bin any more."], isFailure: true))
    }

    func testRefusals() throws {
        func problem(_ file: URL, _ code: Int? = nil) -> String {
            var bin = FileBin()
            bin.trash = { _ in
                guard let code else { XCTFail("must stay"); return nil }
                throw NSError(domain: NSCocoaErrorDomain, code: code)
            }
            let (feedback, record) = bin.run([file])
            XCTAssertNil(record)
            XCTAssertEqual(feedback.title, "Couldn't move this to the Bin")
            return feedback.details.first ?? ""
        }
        let file = try write("a", "a.txt"), locked = try write("l", "l.txt")
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: locked.path) }
        XCTAssertEqual(problem(root.appendingPathComponent("gone")), "gone: the file could not be found")
        XCTAssertEqual(problem(URL(fileURLWithPath: "/")), "/: a whole disk can't be moved")
        XCTAssertEqual(problem(try write("p", "Photos.photoslibrary/a.jpg")), "a.jpg: it's kept inside another app, so it stays there")
        XCTAssertEqual(problem(try write("t", ".Trash/t.txt")), "t.txt: it's already in the Bin")
        XCTAssertEqual(problem(locked), "l.txt: couldn't be moved (it's locked)")
        XCTAssertEqual(problem(file, NSFeatureUnsupportedError), "a.txt: this disk has no Bin, so it stays where it is")
        XCTAssertEqual(problem(file, NSFileWriteNoPermissionError), "a.txt: couldn't be moved (macOS doesn't allow it)")
        XCTAssertEqual(read("a.txt"), "a")
        let job = Job()
        job.cancel()
        XCTAssertEqual(pretend.run([file], job: job).feedback, Feedback(title: "Stopped", details: ["Nothing was moved."]))
    }

    func testTheRealBinGivesItBack() throws {
        let file = try write("mine", "whirlet-test-\(UUID().uuidString).txt"), (feedback, record) = FileBin().run([file])
        XCTAssertFalse(feedback.isFailure, "\(feedback)")
        XCTAssertNil(read(file.lastPathComponent))
        XCTAssertEqual(record?.takeBack().feedback.isFailure, false)
        XCTAssertEqual(read(file.lastPathComponent), "mine")
    }

    // MARK: On the wheel

    func testSettings() {
        let name = "FileConverterTests.\(UUID().uuidString)", defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = AppSettings(defaults)
        XCTAssertEqual(settings.binPlace, .below)
        settings.binPlace = .slice
        XCTAssertEqual(AppSettings(defaults).binPlace, .slice)
        for damaged in ["beside", 3, ["x"]] as [Any] { defaults.set(damaged, forKey: "BinPlace"); XCTAssertEqual(settings.binPlace, .below) }
        settings.favouriteFolders = ["/a", "/b"].map { URL(fileURLWithPath: $0, isDirectory: true) }
        settings.foldersThatCopy = ["/a", "/b"]
        settings.favouriteFolders.removeLast()
        XCTAssertEqual(settings.foldersThatCopy, ["/a"])
    }

    func testPlaceOnTheWheel() throws {
        func titles(_ options: [WheelOption]) -> [String] {
            WheelMenu(options).slices.map { switch $0 { case .option(let one): one.title; case .group(let name, _, let inside): "\(name) \(inside.count)" } }
        }
        func many(_ count: Int) -> [WheelOption] { (0..<count).map { WheelOption(id: "o\($0)", title: "\($0)", symbol: "doc", order: $0, group: $0 % 2 == 0 ? .convert : .tools) } }
        func folders(_ count: Int) -> [WheelOption] { FavouriteFolders.options((0..<count).map { URL(fileURLWithPath: "/f\($0)", isDirectory: true) }) }
        let with = try XCTUnwrap(BinPlace.folders.option), own = try XCTUnwrap(BinPlace.slice.option)
        XCTAssertNil(BinPlace.below.option)
        XCTAssertNil(BinPlace.off.option)
        for bin in [with, own] {
            XCTAssertEqual(titles(folders(2) + [bin]), ["f0", "f1", "Bin"], "the folder wheel")
            XCTAssertEqual(titles(folders(8) + [bin]).count, 9)
            XCTAssertEqual(titles([.pdf, .share, bin]), ["PDF", "Bin", "Share"])
            XCTAssertEqual(titles(many(8) + [bin]).count, 9, "arranged as without the bin")
        }
        XCTAssertEqual(titles([.pdf, .share] + folders(1) + [with]), ["PDF", "Folders 2", "Share"])
        XCTAssertEqual(titles(many(12) + [.share] + folders(8) + [with]), ["Convert 6", "Tools 6", "Folders 9", "Share"])
        XCTAssertEqual(titles(many(12) + [.share] + folders(8) + [own]), ["Convert 6", "Tools 6", "Folders 8", "Bin", "Share"])
        XCTAssertEqual(WheelMenu(many(12) + folders(3) + [with]).options(inGroup: 2).last?.title, "Bin")
    }

    func testAppearsOnlyOffTheWheel() {
        var reveal = BinReveal()
        func shown(_ distance: CGFloat, _ radius: CGFloat = 104) -> Bool { reveal.move(distance, radius: radius); return reveal.isShown }
        XCTAssertFalse(shown(200), "it was never on the wheel")
        XCTAssertFalse(shown(0))
        XCTAssertFalse(shown(110), "a tiny step over the edge")
        XCTAssertTrue(shown(113))
        XCTAssertTrue(shown(106), "no flicker")
        XCTAssertFalse(shown(103), "back on the wheel")
        XCTAssertFalse(shown(180, 190), "the open group is part of the wheel")
        XCTAssertTrue(shown(199, 190))
        let area = CGRect(x: 0, y: 0, width: 1500, height: 900)
        XCTAssertEqual(BinReveal.center(wheel: CGPoint(x: 700, y: 500), fullRadius: 190, binRadius: 34, inside: area), CGPoint(x: 700, y: 266))
        XCTAssertEqual(BinReveal.center(wheel: CGPoint(x: 700, y: 210), fullRadius: 190, binRadius: 34, inside: area), CGPoint(x: 700, y: 444), "no room below")
    }
}
