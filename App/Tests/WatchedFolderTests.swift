import ConverterCore
import ConverterRegistry
import TestKit
import XCTest
@testable import FileConverter

final class WatchedFolderTests: ConverterTestCase {
    override var converters: [any Converter] { ConverterRegistry.allConverters }

    private func ready(_ files: inout NewFiles, _ seconds: TimeInterval) throws -> [String] {
        try files.look(now: Date(timeIntervalSince1970: seconds)).ready.map(\.lastPathComponent)
    }

    func testOnlyNewAndCompleteFiles() throws {
        _ = try write("old", "old.txt")
        var files = try NewFiles(folder)
        XCTAssertNil(try files.look().again, "nothing to wait for, so nothing may run")
        _ = try write("part one", "new.txt")
        for name in [".hidden", "~$lock.docx", "film.mp4.crdownload", "a.part"] { _ = try write("x", name) }
        _ = try write("", "empty.txt")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("sub"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("link.txt"), withDestinationURL: folder.appendingPathComponent("old.txt"))
        XCTAssertEqual(try ready(&files, 0), [])
        XCTAssertEqual(try ready(&files, 1), [])
        _ = try write("part one and two", "new.txt")
        XCTAssertEqual(try ready(&files, 3), [], "it was still growing")
        XCTAssertEqual(try ready(&files, 6), ["new.txt"])
        XCTAssertEqual(try ready(&files, 9), [], "once only")
        XCTAssertNil(try files.look().again)
    }

    func testRenamingAndSavingAgainAreNotNew() throws {
        _ = try write("a", "a.txt")
        _ = try write("x", "film.crdownload")
        var files = try NewFiles(folder)
        try FileManager.default.moveItem(at: folder.appendingPathComponent("a.txt"), to: folder.appendingPathComponent("b.txt"))
        XCTAssertEqual(try ready(&files, 0) + ready(&files, 5), [])
        try "changed".write(to: folder.appendingPathComponent("b.txt"), atomically: true, encoding: .utf8)
        XCTAssertEqual(try ready(&files, 6) + ready(&files, 9), [])
        // A finished download gets its real name.
        try FileManager.default.moveItem(at: folder.appendingPathComponent("film.crdownload"), to: folder.appendingPathComponent("film.txt"))
        XCTAssertEqual(try ready(&files, 10) + ready(&files, 15), ["film.txt"])
    }

    func testAStalledCopyGetsAnotherTry() throws {
        var files = try NewFiles(folder)
        _ = try write("half", "slow.txt")
        XCTAssertEqual(try ready(&files, 0) + ready(&files, 3), ["slow.txt"])
        files.couldNotUse("slow.txt")
        XCTAssertEqual(try ready(&files, 6) + ready(&files, 99), [], "not again and again")
        XCTAssertNil(try files.look().again)
        _ = try write("half and the rest", "slow.txt")
        XCTAssertEqual(try ready(&files, 100) + ready(&files, 103), ["slow.txt"])
    }

    func testFinderCopiesAreWaitedFor() throws {
        var files = try NewFiles(folder)
        let file = try write("x", "copy.txt")
        var mark = Array("brokMACS".utf8) + [UInt8](repeating: 0, count: 24)
        setxattr(file.path, "com.apple.FinderInfo", &mark, 32, 0, 0)
        XCTAssertEqual(try ready(&files, 0) + ready(&files, 60), [])
        removexattr(file.path, "com.apple.FinderInfo", 0)
        XCTAssertEqual(try ready(&files, 100) + ready(&files, 200), ["copy.txt"])
    }

    func testEventsAndAMissingFolder() throws {
        let inner = folder.appendingPathComponent("watched"), files = FileManager.default
        try files.createDirectory(at: inner, withIntermediateDirectories: true)
        var found: [String] = []
        let arrived = expectation(description: "a new file"), missing = expectation(description: "missing"), again = expectation(description: "back")
        let watcher = FolderWatcher(inner, onFiles: { urls in
            found += urls.map(\.lastPathComponent)
            if found.count == 1 { arrived.fulfill() } else { again.fulfill() }
        }, onMissing: missing.fulfill)
        defer { watcher.stop() }
        try "1".write(to: inner.appendingPathComponent("one.txt"), atomically: true, encoding: .utf8)
        wait(for: [arrived], timeout: 15)
        let away = folder.appendingPathComponent("away")
        try files.moveItem(at: inner, to: away)
        wait(for: [missing], timeout: 15)
        try files.moveItem(at: away, to: inner)
        RunLoop.main.run(until: Date().addingTimeInterval(2))
        try "2".write(to: inner.appendingPathComponent("two.txt"), atomically: true, encoding: .utf8)
        wait(for: [again], timeout: 15)
        XCTAssertEqual(found, ["one.txt", "two.txt"])
    }

    func testQueue() throws {
        let catalog = Catalog(converters)
        let photo = try save(jpeg(grainyPicture(60)), "photo.jpg"), text = try write("words", "words.txt"), sheet = try write("x", "unknown.zzz")
        let job = Job(), png = try XCTUnwrap(catalog.options.first { $0.id == "png" })
        _ = try XCTUnwrap(catalog.run(png, on: [photo], job: job).first).outcome.get()
        let own = try XCTUnwrap(job.saved.first).url
        var queue = WatchedQueue()
        queue.made(job.saved)
        queue.add([own, text, sheet, photo])
        let next = queue.next([.photo: "jpg", .video: "png"], catalog)
        XCTAssertNil(next, "its own result, no choice, unknown, and already a JPG")
        queue.add([own, photo])
        let real = try XCTUnwrap(queue.next([.photo: "png"], catalog))
        XCTAssertEqual([real.file.lastPathComponent, real.option.id], ["photo.jpg", "png"])
        XCTAssertNil(queue.next([.photo: "png"], catalog))
    }

    func testOnlyOptionsWithoutQuestions() {
        let choices = Dictionary(uniqueKeysWithValues: Catalog(converters).unattended.map { ($0.kind, Set($0.options.map(\.id))) })
        XCTAssertTrue(choices[.photo]?.contains("png") ?? false)
        XCTAssertTrue(choices[.pdf]?.contains("compress") ?? false, "\(choices[.pdf] ?? [])")
        for id in ["edit-pages", "black-out", "sign", "enlarge", "size-limit", "merge", "zip", "password"] { XCTAssertFalse(choices.values.contains { $0.contains(id) }, id) }
        XCTAssertNil(choices[.other])
    }

    func testSettings() throws {
        let name = "FileConverterTests.\(UUID().uuidString)", defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = AppSettings(defaults)
        XCTAssertNil(settings.watchedFolder)
        settings.watchedFolder = folder
        settings.watchedOptions = [.photo: "png"]
        XCTAssertEqual(AppSettings(defaults).watchedFolder?.path, folder.path)
        XCTAssertEqual(AppSettings(defaults).watchedOptions, [.photo: "png"])
    }

    private func jpeg(_ image: CGImage) -> Data { NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [:])! }
}
