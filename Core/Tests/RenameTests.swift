import XCTest
@testable import ConverterCore

final class RenameTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("Rename-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    /// Every file holds its first name, so that mix-ups show.
    @discardableResult private func make(_ names: String...) throws -> [URL] {
        try names.map { name in
            let url = root.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(name.utf8).write(to: url)
            return url
        }
    }
    /// Name now: name when it was made.
    private var files: [String: String] {
        Dictionary(uniqueKeysWithValues: ((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []).map { ($0, (try? String(contentsOf: root.appendingPathComponent($0), encoding: .utf8)) ?? "folder") })
    }
    private func names(_ rows: [RenameBatch.Row]) -> [String] { rows.map { "\($0.oldTitle) > \($0.newTitle)" } }

    func testBatchAndUndo() throws {
        let made = try make("scan 10.pdf", "scan 2.PDF", "notes.docx")
        let rows = RenameBatch(made).rows(" Lecture ")
        XCTAssertEqual(names(rows), ["notes.docx > Lecture 1.docx", "scan 2.PDF > Lecture 2.PDF", "scan 10.pdf > Lecture 3.pdf"])
        XCTAssertEqual(rows.compactMap(\.problem), [])
        XCTAssertEqual(files.count, 3)
        XCTAssertNotNil(files["notes.docx"], "nothing happens before it is agreed")
        let (feedback, record) = Renaming().run(rows)
        XCTAssertEqual(feedback, Feedback(title: "Renamed 3 items"))
        XCTAssertEqual(files, ["Lecture 1.docx": "notes.docx", "Lecture 2.PDF": "scan 2.PDF", "Lecture 3.pdf": "scan 10.pdf"])
        // Also after a change to one of them.
        try Data("edited".utf8).write(to: root.appendingPathComponent("Lecture 3.pdf"))
        let back = try XCTUnwrap(record).takeBack()
        XCTAssertFalse(back.feedback.isFailure, "\(back.feedback)")
        XCTAssertNil(back.rest)
        XCTAssertEqual(files, ["notes.docx": "notes.docx", "scan 2.PDF": "scan 2.PDF", "scan 10.pdf": "edited"])
    }

    func testOneFile() throws {
        let batch = RenameBatch(try make("draft.tar.gz"))
        XCTAssertEqual(batch.suggested, "draft")
        XCTAssertFalse(batch.rows("draft")[0].changes)
        for typed in ["Final", "Final.tar.gz", "Final.TAR.GZ", " Final\n"] { XCTAssertEqual(batch.rows(typed)[0].name, "Final.tar.gz", typed) }
        let (feedback, record) = Renaming().run(batch.rows("Bills 31/12"))
        XCTAssertEqual(feedback.title, "Renamed to Bills 31/12.tar.gz")
        XCTAssertEqual(files, ["Bills 31:12.tar.gz": "draft.tar.gz"], "as Finder does it")
        XCTAssertEqual(record?.name, "Bills 31/12.tar.gz")
        XCTAssertEqual(record?.takeBack().feedback.title, "draft.tar.gz has its old name back")
        XCTAssertEqual(files, ["draft.tar.gz": "draft.tar.gz"])
    }

    func testFoldersHaveNoEnding() throws {
        try make("Notes 1.2/a.txt", "Thing.app/Contents/Info.plist")
        XCTAssertEqual(RenameBatch([root.appendingPathComponent("Notes 1.2")]).rows("New")[0].name, "New")
        XCTAssertEqual(RenameBatch([root.appendingPathComponent("Thing.app")]).rows("New")[0].name, "New.app")
        XCTAssertFalse(Renaming().run(RenameBatch([root.appendingPathComponent("Notes 1.2")]).rows("New")).feedback.isFailure)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("New").path), ["a.txt"])
    }

    func testSuggestions() throws {
        XCTAssertEqual(RenameBatch(try make("Lecture 4.pdf", "Lecture 7.pdf")).suggested, "Lecture")
        XCTAssertEqual(RenameBatch(try make("Report.pdf", "Repair.pdf")).suggested, "")
        XCTAssertEqual(RenameBatch(try make("My report.pdf", "My repair.pdf")).suggested, "My")
    }

    func testBadNames() throws {
        let batch = RenameBatch(try make("a.pdf"))
        XCTAssertNotNil(batch.problem("a:b"))
        XCTAssertNotNil(batch.problem(".a"))
        XCTAssertNil(batch.problem("a/b"))
        XCTAssertTrue(batch.isEmpty(" .pdf"))
        XCTAssertEqual(batch.rows(String(repeating: "é", count: 200))[0].problem, "that name is too long")
        XCTAssertNil(RenameBatch(try make(".env")).problem(".env2"))
    }

    func testOrderByDate() throws {
        let made = try make("a.pdf", "b.pdf", "c.pdf")
        for (file, day) in zip(made, [2.0, 3, 1]) { try FileManager.default.setAttributes([.creationDate: Date(timeIntervalSince1970: day * 86400)], ofItemAtPath: file.path) }
        XCTAssertEqual(names(RenameBatch(made).rows("X", start: 5, order: .oldest)), ["c.pdf > X 5.pdf", "a.pdf > X 6.pdf", "b.pdf > X 7.pdf"])
        XCTAssertEqual(names(RenameBatch(made).rows("X", start: 0, order: .newest)), ["b.pdf > X 0.pdf", "a.pdf > X 1.pdf", "c.pdf > X 2.pdf"])
    }

    /// Names that the files themselves hold: a chain, a ring, a swap leading into nothing, and only other letters.
    func testNamesThatAreInUseByTheFilesThemselves() throws {
        let chain = try make("L 1.pdf", "L 2.pdf", "L 3.pdf"), rows = RenameBatch(chain).rows("l", start: 2)
        XCTAssertEqual(rows.compactMap(\.problem), [])
        let first = Renaming().run(rows)
        XCTAssertEqual(files, ["l 2.pdf": "L 1.pdf", "l 3.pdf": "L 2.pdf", "l 4.pdf": "L 3.pdf"])
        XCTAssertFalse(try XCTUnwrap(first.record).takeBack().feedback.isFailure)
        XCTAssertEqual(files, ["L 1.pdf": "L 1.pdf", "L 2.pdf": "L 2.pdf", "L 3.pdf": "L 3.pdf"])

        // 1 to 2, 2 to 3, 3 to 2 can't be typed, but a ring with others behind it can: the oldest file is number 3 now.
        for (file, day) in zip(chain, [2.0, 3, 1]) { try FileManager.default.setAttributes([.creationDate: Date(timeIntervalSince1970: day * 86400)], ofItemAtPath: file.path) }
        let ring = Renaming().run(RenameBatch(chain).rows("L", order: .oldest))
        XCTAssertEqual(ring.feedback.title, "Renamed 3 items")
        XCTAssertEqual(files, ["L 1.pdf": "L 3.pdf", "L 2.pdf": "L 1.pdf", "L 3.pdf": "L 2.pdf"])
        XCTAssertEqual(ring.record?.takeBack().feedback.title, "3 items have their old names back")
        XCTAssertEqual(files, ["L 1.pdf": "L 1.pdf", "L 2.pdf": "L 2.pdf", "L 3.pdf": "L 3.pdf"])

        let letters = Renaming().run(RenameBatch([chain[0]]).rows("l 1"))
        XCTAssertEqual(letters.feedback.title, "Renamed to l 1.pdf")
        XCTAssertEqual(files["l 1.pdf"], "L 1.pdf")
        XCTAssertNotNil(letters.record?.takeBack())
        XCTAssertEqual(files["L 1.pdf"], "L 1.pdf")
    }

    /// Two that swap, listed after one that waits for them.
    func testWaitingBehindASwap() throws {
        let made = try make("a", "b", "c"), to = { self.root.appendingPathComponent($0) }
        guard case .refused = Renaming().carryOut([.init(from: made[0], to: to("b")), .init(from: made[1], to: to("c")), .init(from: made[2], to: to("b"))]) else { return XCTFail("two can't have one name") }
        XCTAssertEqual(files, ["a": "a", "b": "b", "c": "c"])
        guard case .done = Renaming().carryOut([.init(from: made[0], to: to("d")), .init(from: made[1], to: to("c")), .init(from: made[2], to: to("b"))]) else { return XCTFail() }
        XCTAssertEqual(files, ["d": "a", "c": "b", "b": "c"])
    }

    func testTakenNamesAreShownAndNeverOverwritten() throws {
        let made = try make("a.pdf", "b.pdf")
        let early = RenameBatch(made).rows("lecture")
        try make("Lecture 2.pdf")
        let rows = RenameBatch(made).rows("lecture")
        XCTAssertEqual(rows.map(\.problem), [nil, RenameBatch.nameTaken])
        // It appeared only after the names were shown.
        let (feedback, record) = Renaming().run(early)
        XCTAssertEqual(feedback, Feedback(title: "Couldn't rename these 2 items", details: ["b.pdf: that name is already used in this folder.", "Nothing was renamed: all of them have their old names."], isFailure: true))
        XCTAssertNil(record)
        XCTAssertEqual(files, ["a.pdf": "a.pdf", "b.pdf": "b.pdf", "Lecture 2.pdf": "Lecture 2.pdf"])
    }

    /// Whichever file fails, and also in the middle of a ring, everything has its old name afterwards.
    func testAllOrNothing() throws {
        let made = try make("L 1.pdf", "L 2.pdf", "L 3.pdf"), before = files
        for (file, day) in zip(made, [2.0, 3, 1]) { try FileManager.default.setAttributes([.creationDate: Date(timeIntervalSince1970: day * 86400)], ofItemAtPath: file.path) }
        let rows = RenameBatch(made).rows("L", order: .oldest)
        for bad in 1...4 {
            var renaming = Renaming(), count = 0
            let real = renaming.rename
            renaming.rename = { count += 1; if count == bad { throw FolderMove.Problem(code: EACCES) }; try real($0, $1) }
            let (feedback, record) = renaming.run(rows)
            XCTAssertTrue(feedback.isFailure)
            XCTAssertTrue(feedback.details[0].hasPrefix("L ") && feedback.details[0].hasSuffix(".pdf: macOS doesn't allow it."), feedback.details[0])
            XCTAssertNil(record)
            XCTAssertEqual(files, before, "failing at \(bad)")
        }
        let job = Job()
        job.cancel()
        XCTAssertEqual(Renaming().run(rows, job: job).feedback.title, "Stopped")
        XCTAssertEqual(files, before)
    }

    /// If even putting back fails, the message says so and Undo can try again.
    func testStuckFilesCanBeUndoneLater() throws {
        let made = try make("a.pdf", "b.pdf")
        var renaming = Renaming(), count = 0
        let real = renaming.rename
        renaming.rename = { count += 1; if count > 1 { throw FolderMove.Problem(code: EIO) }; try real($0, $1) }
        let (feedback, record) = renaming.run(RenameBatch(made).rows("X"))
        XCTAssertTrue(feedback.details.contains("b.pdf couldn't get its old name back and is now X 2.pdf. Undo tries again."), "\(feedback.details)")
        XCTAssertFalse(try XCTUnwrap(record).takeBack().feedback.isFailure)
        XCTAssertEqual(files, ["a.pdf": "a.pdf", "b.pdf": "b.pdf"])
    }

    func testFilesThatCantBeRenamed() throws {
        let made = try make("a.pdf", "b.pdf", "Folder/c.pdf", "Thing.app/d.pdf")
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: made[0].path)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: made[0].path) }
        let batch = RenameBatch(made + [made[1], made[2].deletingLastPathComponent(), root.appendingPathComponent("gone.pdf")])
        XCTAssertEqual(batch.count, 6, "the same file twice counts once")
        let problems = Dictionary(uniqueKeysWithValues: batch.rows("X").map { ($0.oldTitle, $0.problem ?? "") })
        XCTAssertEqual(problems, ["a.pdf": "it's locked", "b.pdf": "", "c.pdf": "it's inside Folder, which is being renamed too", "d.pdf": "it's kept inside another app, so its name stays", "Folder": "", "gone.pdf": "the file could not be found"])
        let (feedback, _) = Renaming().run(batch.rows("X").filter { ["a.pdf", "b.pdf"].contains($0.oldTitle) })
        XCTAssertEqual(feedback.details.first, "a.pdf: it's locked.")
        XCTAssertNotNil(files["b.pdf"])
    }

    /// One is gone, and another's old name is taken: the third still gets its own back.
    func testUndoOfPart() throws {
        let made = try make("a.pdf", "b.pdf", "c.pdf"), record = Renaming().run(RenameBatch(made).rows("X")).record
        try FileManager.default.removeItem(at: root.appendingPathComponent("X 1.pdf"))
        try Data("new".utf8).write(to: made[1])
        let (feedback, rest) = try XCTUnwrap(record).takeBack()
        XCTAssertEqual(feedback, Feedback(title: "c.pdf has its old name back", details: ["X 1.pdf was already moved, renamed or deleted.", "There is another b.pdf now, so X 2.pdf keeps its name."], isFailure: true))
        XCTAssertEqual(files, ["b.pdf": "new", "X 2.pdf": "b.pdf", "c.pdf": "c.pdf"])
        try FileManager.default.removeItem(at: made[1])
        XCTAssertFalse(try XCTUnwrap(rest).takeBack().feedback.isFailure)
        XCTAssertEqual(files, ["b.pdf": "b.pdf", "c.pdf": "c.pdf"])
    }

    /// Beside Share, at the same place in every wheel.
    func testPlaceOnTheWheel() {
        let few = WheelMenu([.pdf, .compress, .rename, .share]).slices
        XCTAssertEqual(few.suffix(2), [.option(.rename), .option(.share)])
        let many = (0..<9).map { WheelOption(id: "o\($0)", title: "O\($0)", symbol: "star", order: $0) }
        XCTAssertEqual(WheelMenu(many + [.rename, .share]).slices.suffix(2), [.option(.rename), .option(.share)])
    }
}
