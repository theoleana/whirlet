import XCTest
@testable import ConverterCore
import TestKit

/// Where results go, and taking them back. Nothing here touches the real Trash or the real settings.
final class SavedTests: ConverterTestCase {
    private struct Copier: FileConverter {
        let info = ConverterInfo(id: "copier", option: .pdf, accepts: ["txt"], produces: ["pdf"])
        func convert(_ file: URL, job: Job) throws -> Output { Output(url: try job.save(Data(contentsOf: file), beside: file, type: "pdf")) }
    }
    private struct Pages: FileConverter {
        let info = ConverterInfo(id: "pages", option: .jpg, accepts: ["txt"], produces: ["jpg"])
        func convert(_ file: URL, job: Job) throws -> Output {
            try job.saveFolder(in: file.deletingLastPathComponent(), name: "\(file.baseName) pages") { save in
                for page in 1...3 { try save(Data("\(page)".utf8), "page \(page)", "jpg") }
            }
        }
    }
    private let catalog = Catalog([Copier(), Pages()])
    private var trash: URL { folder.appendingPathComponent("Trash") }
    private var chosen: URL { folder.appendingPathComponent("Chosen") }

    override func setUpWithError() throws {
        try super.setUpWithError()
        for place in [trash, chosen] { try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true) }
    }

    private func toTrash(_ url: URL) throws { try FileManager.default.moveItem(at: url, to: trash.appendingPathComponent(url.lastPathComponent)) }
    private func list(_ url: URL) throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: url.path).sorted() }
    private func drop(_ files: [URL], _ option: WheelOption = .pdf, to destination: URL? = nil) -> (job: Job, feedback: Feedback) {
        let job = Job()
        job.destination = destination
        let results = catalog.run(option, on: files, job: job)
        return (job, Feedback(option, files: files.count, results: results, place: job.place))
    }

    // MARK: One folder for results

    func testNothingChangesWithoutAChosenFolder() throws {
        let (job, feedback) = try drop([write("a", "a.txt")])
        XCTAssertEqual(feedback, Feedback(title: "Saved a.pdf"))
        XCTAssertNil(job.place)
        XCTAssertEqual(try names, ["Chosen", "Trash", "a.pdf", "a.txt"])
    }

    func testResultsGoToTheChosenFolderAndNeverOverwrite() throws {
        _ = try write("mine", "Chosen/a.pdf")
        let file = try write("a", "a.txt")
        XCTAssertEqual(drop([file], to: chosen).feedback, Feedback(title: "Saved a 2.pdf", details: ["In the folder “Chosen”."]))
        XCTAssertEqual(drop([file], .jpg, to: chosen).feedback.title, "Saved 3 files in the folder “a pages”")
        XCTAssertEqual(drop([file], .jpg, to: chosen).feedback.title, "Saved 3 files in the folder “a pages 2”")
        XCTAssertEqual(try list(chosen), ["a 2.pdf", "a pages", "a pages 2", "a.pdf"])
        XCTAssertEqual(try list(chosen.appendingPathComponent("a pages")), ["page 1.jpg", "page 2.jpg", "page 3.jpg"])
        XCTAssertEqual(try String(contentsOf: chosen.appendingPathComponent("a.pdf"), encoding: .utf8), "mine")
        XCTAssertEqual(try names, ["Chosen", "Trash", "a.txt"])
    }

    func testAnUnusableFolderLosesNothing() throws {
        let file = try write("a", "a.txt"), readOnly = folder.appendingPathComponent("Locked"), notFolder = try write("x", "plain")
        try FileManager.default.createDirectory(at: readOnly, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o555])
        for bad in [folder.appendingPathComponent("Missing"), readOnly, notFolder] {
            for option in [WheelOption.pdf, .jpg] {
                let (job, feedback) = drop([file], option, to: bad)
                XCTAssertTrue(job.missedFolder)
                XCTAssertFalse(feedback.isFailure)
                XCTAssertEqual(feedback.details, ["The folder “\(bad.lastPathComponent)” couldn't be used, so I saved next to the original instead. Check Settings."])
            }
        }
        XCTAssertEqual(try names.filter { $0.hasPrefix("a") }, ["a 2.pdf", "a 3.pdf", "a pages", "a pages 2", "a pages 3", "a.pdf", "a.txt"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("Missing").path), "an unplugged disk must not be faked")
    }

    func testBigFilesArriveWholeAfterASecondTry() throws {
        let big = try save(Data((0..<3_000_000).map { UInt8(truncatingIfNeeded: $0 &* 7) }), "big.bin"), job = Job()
        job.destination = folder.appendingPathComponent("Missing")
        let copy = try job.save(fileAt: big, in: folder, name: "copy", type: "bin")
        XCTAssertEqual(try Data(contentsOf: copy), try Data(contentsOf: big))
    }

    // MARK: Undo

    func testUndoTakesBackOnlyWhatTheDropMade() throws {
        _ = try write("mine", "a.pdf")
        let files = try [write("a", "a.txt"), write("b", "b.txt")]
        let record = try XCTUnwrap(UndoRecord(drop(files).job.saved))
        XCTAssertEqual(record.name, "a 2.pdf and 1 more")
        let (feedback, rest) = record.undo(trash: toTrash)
        XCTAssertEqual(feedback, Feedback(title: "Moved 2 items to the Trash"))
        XCTAssertNil(rest)
        XCTAssertEqual(try names, ["Chosen", "Trash", "a.pdf", "a.txt", "b.txt"])
        XCTAssertEqual(try list(trash), ["a 2.pdf", "b.pdf"])
        XCTAssertNil(UndoRecord([]))
    }

    func testUndoLeavesChangedReplacedAndMissingFilesAlone() throws {
        let files = try ["a", "b", "c", "d"].map { try write($0, "\($0).txt") }
        let record = try XCTUnwrap(UndoRecord(drop(files).job.saved))
        let handle = try FileHandle(forWritingTo: folder.appendingPathComponent("a.pdf"))
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("edited".utf8))
        try handle.close()
        try FileManager.default.removeItem(at: folder.appendingPathComponent("b.pdf"))
        _ = try write("b", "b.pdf")  // Same name and size, but another file.
        try FileManager.default.moveItem(at: folder.appendingPathComponent("c.pdf"), to: folder.appendingPathComponent("moved.pdf"))
        let (feedback, rest) = record.undo(trash: toTrash)
        XCTAssertEqual(feedback, Feedback(title: "Moved d.pdf to the Trash", details: [
            "a.pdf was changed since, so it stays.", "b.pdf was changed since, so it stays.", "c.pdf was already moved, renamed or deleted.",
        ], isFailure: true))
        XCTAssertNil(rest)
        XCTAssertEqual(try list(trash), ["d.pdf"])
        XCTAssertEqual(record.undo(trash: toTrash).feedback.title, "Nothing was undone")
    }

    func testUndoingAFolder() throws {
        let file = try write("a", "a.txt"), pages = folder.appendingPathComponent("a pages")
        var record = try XCTUnwrap(UndoRecord(drop([file], .jpg).job.saved))
        XCTAssertEqual(record.name, "a pages")
        _ = try write("", "a pages/.DS_Store")
        try FileManager.default.removeItem(at: pages.appendingPathComponent("page 2.jpg"))
        XCTAssertEqual(record.undo(trash: toTrash).feedback, Feedback(title: "Moved a pages to the Trash"))
        try FileManager.default.removeItem(at: trash.appendingPathComponent("a pages"))

        record = try XCTUnwrap(UndoRecord(drop([file], .jpg).job.saved))
        _ = try write("mine", "a pages/notes.txt")
        _ = try write("edited", "a pages/page 1.jpg")
        let feedback = record.undo(trash: toTrash).feedback
        XCTAssertEqual(feedback.title, "Moved 2 items to the Trash")
        XCTAssertEqual(feedback.details, ["The folder “a pages” stays, because something in it was added or changed."])
        XCTAssertEqual(try list(pages), ["notes.txt", "page 1.jpg"])
    }

    func testWhatTheTrashRefusesCanBeTriedAgain() throws {
        struct Refused: LocalizedError { var errorDescription: String? { "no Trash here" } }
        let record = try XCTUnwrap(UndoRecord(drop([write("a", "a.txt"), write("b", "b.txt")]).job.saved))
        let (feedback, rest) = record.undo { if $0.lastPathComponent == "a.pdf" { throw Refused() } else { try toTrash($0) } }
        XCTAssertEqual(feedback, Feedback(title: "Moved b.pdf to the Trash", details: ["a.pdf couldn't be moved to the Trash: no Trash here"], isFailure: true))
        XCTAssertEqual(rest?.name, "a.pdf")
        XCTAssertEqual(rest?.undo(trash: toTrash).feedback.title, "Moved a.pdf to the Trash")
    }

    func testStoppedAndFailedDrops() throws {
        struct StopsAtB: FileConverter {
            let info = ConverterInfo(id: "stops", option: .pdf, accepts: ["txt"], produces: ["pdf"])
            func convert(_ file: URL, job: Job) throws -> Output {
                if file.baseName == "b" { job.cancel() }
                return Output(url: try job.save(Data("x".utf8), beside: file, type: "pdf"))
            }
        }
        let job = Job()
        _ = try Catalog([StopsAtB()]).run(.pdf, on: ["a", "b", "c"].map { try write($0, "\($0).txt") }, job: job)
        XCTAssertEqual(job.saved.map(\.url.lastPathComponent), ["a.pdf"])

        let failed = Job()
        XCTAssertThrowsError(try failed.saveFolder(in: folder, name: "half") { save in
            try save(Data(), "one", "jpg")
            throw ConversionError.damaged
        }) { XCTAssertEqual($0 as? ConversionError, .damaged) }
        XCTAssertTrue(failed.saved.isEmpty)
        XCTAssertFalse(try names.contains("half"))
    }

    // MARK: Settings

    private func withDefaults(_ body: (UserDefaults) throws -> Void) rethrows {
        let name = "FileConverterTests.\(UUID().uuidString)", defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        try body(defaults)
    }

    func testSettingsAreKeptAndDamagedOnesIgnored() {
        withDefaults { defaults in
            let settings = AppSettings(defaults)
            XCTAssertNil(settings.saveFolder)
            XCTAssertEqual(settings.hidden, HiddenOptions())
            settings.saveFolder = chosen
            settings.hidden.set(.jpg, for: .pdf, hidden: true)
            XCTAssertEqual(AppSettings(defaults).saveFolder?.path, chosen.path)
            XCTAssertTrue(AppSettings(defaults).hidden.contains(.jpg, for: .pdf))
            XCTAssertFalse(AppSettings(defaults).hidden.contains(.jpg, for: .photo))
            for (folder, hidden) in [(42, "x"), (["a"], 7), (Data(), ["a": 1]), ("relative/path", [1, 2]), ("", Date())] as [(Any, Any)] {
                defaults.set(folder, forKey: "SaveFolder")
                defaults.set(hidden, forKey: "HiddenOptions")
                XCTAssertNil(settings.saveFolder)
                XCTAssertEqual(settings.hidden, HiddenOptions())
            }
            defaults.set([3, "pdf/jpg", "nonsense"], forKey: "HiddenOptions")
            XCTAssertTrue(settings.hidden.contains(.jpg, for: .pdf))
        }
    }

    func testHiddenOptionsLeaveTheWheel() throws {
        struct Fake: FileConverter {
            let info: ConverterInfo
            init(_ id: String, _ option: WheelOption, _ accepts: [String]) { info = ConverterInfo(id: id, option: option, accepts: accepts, produces: ["x"]) }
            func convert(_ file: URL, job: Job) throws -> Output { throw ConversionError.unsupported }
        }
        let catalog = Catalog([Fake("a", .sizeLimit, ["jpg", "heic"]), Fake("b", .sizeLimit, ["mov", "mkv"]), Fake("c", .png, ["jpg", "heic"]), Fake("d", .pdf, ["docx"])])
        XCTAssertEqual(catalog.choices.map(\.kind), [.photo, .video, .document])
        XCTAssertEqual(catalog.choices[0].options, [.sizeLimit, .png])
        func files(_ names: String...) -> [URL] { names.map { URL(fileURLWithPath: "/\($0)") } }
        var hidden = HiddenOptions()
        hidden.set(.sizeLimit, for: .video, hidden: true)
        XCTAssertEqual(catalog.options(for: files("a.jpg"), hiding: hidden), [.sizeLimit, .png])
        XCTAssertEqual(catalog.options(for: files("a.mkv"), hiding: hidden), [])
        XCTAssertEqual(catalog.allHidden(for: files("a.mkv"), hiding: hidden)?.title, "Nothing to choose for videos")
        XCTAssertNil(catalog.allHidden(for: files("a.jpg"), hiding: hidden))
        XCTAssertNil(catalog.allHidden(for: files("a.zip"), hiding: hidden), "never had any choices")
        XCTAssertTrue(catalog.summary(hiding: hidden)[1].contains("Size limit"), "photos still have it")
        hidden.set(.sizeLimit, for: .photo, hidden: true)
        XCTAssertEqual(catalog.summary(hiding: hidden), ["Convert: PDF, PNG"])
        XCTAssertEqual(FileKind.pdf.words, "PDFs")
    }
}
