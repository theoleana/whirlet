import XCTest
@testable import ConverterCore
import TestKit

final class FolderTreeTests: ConverterTestCase {
    private var made: URL { folder.appendingPathComponent("made") }

    private func put(_ text: String, _ path: String, mode: Int = 0o644) throws {
        let url = made.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: mode, .modificationDate: Date(timeIntervalSince1970: 1_000_000_000)], ofItemAtPath: url.path)
    }

    private func sample() throws {
        try put("a", "a.txt")
        try put("run", "bin/tool", mode: 0o4777)
        try put("deep", "one/two/three/deep.txt")
        try FileManager.default.createDirectory(at: made.appendingPathComponent("empty"), withIntermediateDirectories: true)
    }

    private func tree(_ url: URL) throws -> [String] { try FileManager.default.subpathsOfDirectory(atPath: url.path).sorted() }
    private func mode(_ url: URL) throws -> Int { try XCTUnwrap(FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int) }

    func testKeepsTheTreeAndNeverOverwrites() throws {
        try sample()
        let first = try Job().saveFolder(copying: made, in: folder, name: "out"), second = try Job().saveFolder(copying: made, in: folder, name: "out")
        XCTAssertEqual([first.url.lastPathComponent, second.url.lastPathComponent], ["out", "out 2"])
        XCTAssertEqual(first.fileCount, 3)
        XCTAssertNil(first.note)
        XCTAssertEqual(try tree(first.url), ["a.txt", "bin", "bin/tool", "empty", "one", "one/two", "one/two/three", "one/two/three/deep.txt"])
        XCTAssertEqual(try mode(first.url.appendingPathComponent("bin/tool")), 0o755, "runnable, but without special rights")
        XCTAssertEqual(try mode(first.url.appendingPathComponent("a.txt")), 0o644)
        let date = try FileManager.default.attributesOfItem(atPath: first.url.appendingPathComponent("a.txt").path)[.modificationDate] as? Date
        XCTAssertEqual(date?.timeIntervalSince1970, 1_000_000_000)
    }

    func testLinksAreLeftOut() throws {
        try sample()
        let outside = try write("private", "outside.txt")
        try FileManager.default.createSymbolicLink(at: made.appendingPathComponent("link.txt"), withDestinationURL: outside)
        try FileManager.default.createSymbolicLink(atPath: made.appendingPathComponent("one/up").path, withDestinationPath: "../../..")
        let output = try Job().saveFolder(copying: made, in: folder, name: "out")
        XCTAssertEqual(output.note, "2 links were left out")
        XCTAssertEqual(output.fileCount, 3)
        XCTAssertFalse(try tree(output.url).contains { $0.hasSuffix("link.txt") || $0.hasSuffix("up") })
        XCTAssertEqual(try Job().saveFolder(copying: made, in: folder, name: "../sneaky/name").url.deletingLastPathComponent().path, folder.path)
    }

    func testBigFilesArriveWhole() throws {
        let big = Data((0..<5_000_001).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        try put("", "big.bin")
        try big.write(to: made.appendingPathComponent("big.bin"))
        XCTAssertEqual(try Data(contentsOf: Job().saveFolder(copying: made, in: folder, name: "out").url.appendingPathComponent("big.bin")), big)
    }

    func testFailureAndCancelLeaveNothing() throws {
        try sample()
        try put("x", "z-locked.txt", mode: 0)
        let before = try names, job = Job()
        XCTAssertThrowsError(try job.saveFolder(copying: made, in: folder, name: "out"))
        XCTAssertEqual(try names, before)
        XCTAssertTrue(job.saved.isEmpty)
        let cancelled = Job()
        cancelled.cancel()
        XCTAssertThrowsError(try cancelled.saveFolder(copying: made, in: folder, name: "out")) { XCTAssertEqual($0 as? ConversionError, .cancelled) }
        XCTAssertEqual(try names, before)
    }

    func testChosenFolder() throws {
        try sample()
        let job = Job()
        job.destination = folder.appendingPathComponent("Missing")
        XCTAssertEqual(try job.saveFolder(copying: made, in: folder, name: "out").url.path, folder.appendingPathComponent("out").path)
        XCTAssertTrue(job.missedFolder)
    }

    func testDownloadMarkIsCarriedOver() throws {
        struct Unpack: FileConverter {
            let finished: URL
            let info = ConverterInfo(id: "unpack", option: .pdf, accepts: ["zip"], produces: ["x"])
            func convert(_ file: URL, job: Job) throws -> Output { try job.saveFolder(copying: finished, in: file.deletingLastPathComponent(), name: file.baseName) }
        }
        func mark(_ url: URL) -> String? {
            var bytes = [UInt8](repeating: 0, count: 200)
            let count = getxattr(url.path, "com.apple.quarantine", &bytes, 200, 0, 0)
            return count > 0 ? String(decoding: bytes.prefix(count), as: UTF8.self) : nil
        }
        try sample()
        let plain = try write("z", "plain.zip"), loaded = try write("z", "loaded.zip"), value = "0083;5f000000;Safari;"
        XCTAssertEqual(setxattr(loaded.path, "com.apple.quarantine", value, value.utf8.count, 0, 0), 0)
        let results = Catalog([Unpack(finished: made)]).run(.pdf, on: [plain, loaded])
        let clean = try results[0].outcome.get().url, marked = try results[1].outcome.get().url
        XCTAssertNil(mark(clean.appendingPathComponent("bin/tool")))
        for path in ["", "bin", "bin/tool", "one/two/three/deep.txt", "empty"] {
            let found = mark(path.isEmpty ? marked : marked.appendingPathComponent(path))
            XCTAssertTrue(found?.contains("Safari") == true, "\(path): \(found ?? "none")")
        }
    }

    func testUndoGoesDeepButLeavesChanges() throws {
        try sample()
        let trash = folder.appendingPathComponent("Trash"), job = Job()
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        func toTrash(_ url: URL) throws { try FileManager.default.moveItem(at: url, to: trash.appendingPathComponent(url.lastPathComponent)) }
        let first = try job.saveFolder(copying: made, in: folder, name: "out").url
        XCTAssertEqual(UndoRecord(job.saved)?.undo(trash: toTrash).feedback, Feedback(title: "Moved out to the Trash"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: first.path))

        let again = Job(), second = try again.saveFolder(copying: made, in: folder, name: "again").url
        _ = try write("mine", "again/one/two/mine.txt")
        let feedback = try XCTUnwrap(UndoRecord(again.saved)).undo(trash: toTrash).feedback
        XCTAssertEqual(feedback.details, ["The folder “again” stays, because something in it was added or changed."])
        XCTAssertEqual(try tree(second), ["one", "one/two", "one/two/mine.txt"])
    }
}
