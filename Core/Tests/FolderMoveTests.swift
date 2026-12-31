import XCTest
@testable import ConverterCore

final class FolderMoveTests: XCTestCase {
    private var root: URL!, start: URL!, target: URL!, trashed: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("FolderMove-\(UUID().uuidString)")
        (start, target, trashed) = (root.appendingPathComponent("Start"), root.appendingPathComponent("Invoices"), root.appendingPathComponent("Trash"))
        for folder in [start!, target!, trashed!] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    private func write(_ text: String, _ name: String, in folder: URL? = nil) throws -> URL {
        let url = (folder ?? start).appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return url
    }
    private func read(_ folder: URL, _ name: String) -> String? { try? String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8) }
    private func list(_ folder: URL) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted() }

    /// The three ways a move can go: in one step, on a disk that can't refuse a taken name, and to another disk.
    private func everyWay(_ body: (FolderMove) throws -> Void) throws {
        for way in 0..<3 {
            var move = FolderMove(to: target)
            move.trash = { [trashed] in try FileManager.default.moveItem(at: $0, to: trashed!.appendingPathComponent($0.lastPathComponent)) }
            (move.lacksExclusiveRename, move.alwaysCopies) = (way == 1, way == 2)
            try body(move)
            for folder in [start!, target!, trashed!] { for name in list(folder) { try FileManager.default.removeItem(at: folder.appendingPathComponent(name)) } }
        }
    }

    func testMovesAndPutsBack() throws {
        try everyWay { move in
            let file = try write("mine", "Lease.pdf"), (feedback, record) = move.run([file])
            XCTAssertEqual(feedback.title, "Moved Lease.pdf to Invoices")
            XCTAssertFalse(feedback.isFailure)
            XCTAssertEqual(list(start), [])
            XCTAssertEqual(list(target), ["Lease.pdf"])
            XCTAssertEqual(read(target, "Lease.pdf"), "mine")
            XCTAssertEqual(list(trashed), move.alwaysCopies ? ["Lease.pdf"] : [])
            let back = try XCTUnwrap(record).takeBack()
            XCTAssertEqual(back.feedback, Feedback(title: "Put Lease.pdf back"))
            XCTAssertNil(back.rest)
            XCTAssertEqual(read(start, "Lease.pdf"), "mine")
            XCTAssertEqual(list(target), [])
        }
    }

    func testNeverOverwrites() throws {
        try everyWay { move in
            _ = try write("theirs", "Lease.pdf", in: target)
            _ = try write("theirs too", "Lease 2.pdf", in: target)
            _ = try write("kept", "Notes 1.2/a.txt", in: target)
            let files = [try write("mine", "Lease.pdf"), try write("new", "Notes 1.2/a.txt").deletingLastPathComponent()]
            let (feedback, record) = move.run(files)
            XCTAssertEqual(feedback.title, "Moved 2 items to Invoices")
            XCTAssertTrue(feedback.details.contains("Invoices already has a Lease.pdf, so this one is now Lease 3.pdf."))
            XCTAssertEqual(["Lease.pdf", "Lease 2.pdf", "Lease 3.pdf", "Notes 1.2/a.txt", "Notes 1.2 2/a.txt"].map { read(target, $0) }, ["theirs", "theirs too", "mine", "kept", "new"])
            _ = try write("newer", "Lease.pdf")  // Its old name was taken meanwhile.
            let back = try XCTUnwrap(record).takeBack().feedback
            XCTAssertEqual(back.title, "Put 2 items back")
            XCTAssertEqual(back.details, ["There is another Lease.pdf now, so this one is Lease 2.pdf."])
            XCTAssertEqual(["Lease.pdf", "Lease 2.pdf", "Notes 1.2/a.txt"].map { read(start, $0) }, ["newer", "mine", "new"])
            XCTAssertEqual(list(target), ["Lease 2.pdf", "Lease.pdf", "Notes 1.2"])
        }
    }

    func testFoldersKeepEverythingAndAppsKeepTheirEnding() throws {
        try everyWay { move in
            _ = try write("app", "Tool.app/Contents/x", in: target)
            let deep = try write("deep", "Tool.app/Contents/x")
            try FileManager.default.setAttributes([.posixPermissions: 0o755, .modificationDate: Date(timeIntervalSince1970: 1_000_000)], ofItemAtPath: deep.path)
            try FileManager.default.createSymbolicLink(atPath: start.appendingPathComponent("Tool.app/link").path, withDestinationPath: "/nowhere")
            XCTAssertFalse(move.run([start.appendingPathComponent("Tool.app")]).feedback.isFailure)
            XCTAssertEqual(list(target), ["Tool 2.app", "Tool.app"])
            let moved = target.appendingPathComponent("Tool 2.app"), facts = try FileManager.default.attributesOfItem(atPath: moved.appendingPathComponent("Contents/x").path)
            XCTAssertEqual(facts[.posixPermissions] as? Int, 0o755)
            XCTAssertEqual((facts[.modificationDate] as? Date)?.timeIntervalSince1970, 1_000_000)
            XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: moved.appendingPathComponent("link").path), "/nowhere")
        }
    }

    func testRefusals() throws {
        let inside = try write("x", "Lease.pdf", in: target), outer = start.appendingPathComponent("Outer"), inner = outer.appendingPathComponent("Inner")
        try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
        let picture = try write("p", "Photos.photoslibrary/originals/a.jpg"), file = try write("mine", "b.txt")
        func problem(_ file: URL, _ folder: URL) -> String { FolderMove(to: folder).run([file]).feedback.details.first ?? "" }
        XCTAssertEqual(problem(inside, target), "Lease.pdf: it's already in Invoices")
        XCTAssertEqual(problem(outer, inner), "Outer: a folder can't go into itself")
        XCTAssertEqual(problem(outer, outer), "Outer: a folder can't go into itself")
        XCTAssertEqual(problem(start.appendingPathComponent("gone"), target), "gone: the file could not be found")
        XCTAssertEqual(problem(file, root.appendingPathComponent("Old")), "b.txt: the folder “Old” isn't there any more")
        XCTAssertEqual(problem(picture, target), "a.jpg: it's kept inside another app, so it stays there")
        XCTAssertEqual(problem(URL(fileURLWithPath: "/"), target), "/: a whole disk can't be moved")
        XCTAssertEqual(list(target), ["Lease.pdf"])
        let home = URL(fileURLWithPath: "/Users/sam")
        XCTAssertTrue(FolderMove.belongsToAnApp(home.appendingPathComponent("Library/Mail/a.pdf"), home: home))
        XCTAssertFalse(FolderMove.belongsToAnApp(home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs/a.pdf"), home: home))
        XCTAssertFalse(FolderMove.belongsToAnApp(home.appendingPathComponent("Downloads/a.pdf"), home: home))
    }

    func testAnotherDiskNeverLosesTheOriginal() throws {
        struct Refused: Error {}
        let file = try write("mine", "a.txt")
        var move = FolderMove(to: target)
        move.alwaysCopies = true
        move.trash = { _ in throw Refused() }
        let (feedback, record) = move.run([file])
        XCTAssertTrue(feedback.isFailure)
        XCTAssertEqual([read(start, "a.txt"), read(target, "a.txt")], ["mine", "mine"])
        XCTAssertEqual(try XCTUnwrap(record).takeBack().feedback.title, "Nothing was undone")
        XCTAssertEqual(read(start, "a.txt"), "mine")

        try FileManager.default.removeItem(at: target.appendingPathComponent("a.txt"))
        move.trash = { _ in XCTFail("must stay") }
        move.afterCopying = { try? Data("edited".utf8).write(to: file) }
        XCTAssertTrue(move.run([file]).feedback.isFailure)
        XCTAssertEqual(read(start, "a.txt"), "edited")
        XCTAssertEqual(list(target), [], "no unfinished copy stays")

        let job = Job()
        job.cancel()
        XCTAssertEqual(move.run([file], job: job).feedback, Feedback(title: "Stopped", details: ["Nothing was moved."]))
        XCTAssertEqual(read(start, "a.txt"), "edited")
    }

    func testCopies() throws {
        _ = try write("theirs", "Lease.pdf", in: target)
        var copy = FolderMove(to: target, keepsOriginal: true)
        copy.trash = { _ in XCTFail("the original stays") }
        let inside = try write("p", "Photos.photoslibrary/a.jpg"), trip = start.appendingPathComponent("Trip")
        _ = try write("deep", "Trip/Day 1/a.txt")
        let files = [try write("mine", "Lease.pdf"), trip, inside], (feedback, record) = copy.run(files)
        XCTAssertEqual(feedback, Feedback(title: "Copied 3 items to Invoices", details: ["Invoices already has a Lease.pdf, so this one is now Lease 2.pdf."]))
        XCTAssertEqual(list(start), ["Lease.pdf", "Photos.photoslibrary", "Trip"])
        XCTAssertEqual(list(target), ["Lease 2.pdf", "Lease.pdf", "Trip", "a.jpg"])
        XCTAssertEqual(["Lease.pdf", "Lease 2.pdf", "Trip/Day 1/a.txt"].map { read(target, $0) }, ["theirs", "mine", "deep"])
        try Data("edited".utf8).write(to: files[0])
        XCTAssertEqual(read(target, "Lease 2.pdf"), "mine", "two files, not one")

        // Undo takes only what is still as it was copied.
        _ = try write("added", "Trip/new.txt", in: target)
        var binned: [String] = []
        let undone = try XCTUnwrap(record as? UndoRecord).undo { binned.append($0.lastPathComponent) }.feedback
        XCTAssertEqual(binned.sorted(), ["Day 1", "Lease 2.pdf", "a.jpg"])
        XCTAssertTrue(undone.isFailure)
        XCTAssertEqual(record?.explanation, "Moves what the last drop made to the Trash. Your originals stay.")
        XCTAssertEqual(copy.run([target.appendingPathComponent("Lease.pdf")]).feedback, Feedback(title: "Couldn't copy this", details: ["Lease.pdf: it's already in Invoices"], isFailure: true))
    }

    /// The lock and the rule against deleting are copied too, and mustn't leave an unfinished copy behind.
    func testCopiesOfLockedAndProtectedItems() throws {
        let file = try write("mine", "a.txt"), folder = try write("x", "Kept/x").deletingLastPathComponent()
        func chmod(_ words: [String]) throws { try Process.run(URL(fileURLWithPath: "/bin/chmod"), arguments: words + [folder.path]).waitUntilExit() }
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: file.path)
        try chmod(["+a", "everyone deny delete"])
        defer {
            try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: file.path)
            try? chmod(["-N"])
        }
        let feedback = FolderMove(to: target, keepsOriginal: true).run([file, folder]).feedback
        XCTAssertFalse(feedback.isFailure, "\(feedback)")
        XCTAssertEqual(list(target), ["Kept", "a.txt"])
        XCTAssertTrue(FolderMove.isLocked(file))
        for name in list(target) { try FileManager.default.removeItem(at: target.appendingPathComponent(name)) }
        var move = FolderMove(to: target)
        move.alwaysCopies = true
        XCTAssertEqual(move.run([file]).feedback.details, ["a.txt: couldn't be moved (it's locked)"])
        XCTAssertEqual(list(target), [])
    }

    func testLockedFilesStay() throws {
        let file = try write("mine", "a.txt")
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: file.path)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: file.path) }
        XCTAssertEqual(FolderMove(to: target).run([file]).feedback.details, ["a.txt: couldn't be moved (it's locked)"])
        XCTAssertEqual([list(start), list(target)], [["a.txt"], []])
    }

    func testUndoLeavesReplacedFilesAlone() throws {
        let files = [try write("a", "a.txt"), try write("b", "b.txt"), try write("c", "c.txt")], (_, record) = FolderMove(to: target).run(files)
        XCTAssertEqual(record?.name, "a.txt and 2 more")
        try FileManager.default.removeItem(at: target.appendingPathComponent("a.txt"))
        try FileManager.default.moveItem(at: write("other", "x"), to: target.appendingPathComponent("a.txt"))
        try FileManager.default.removeItem(at: target.appendingPathComponent("b.txt"))
        let (feedback, rest) = try XCTUnwrap(record).takeBack()
        XCTAssertEqual(feedback, Feedback(title: "Put c.txt back", details: ["b.txt was already moved, renamed or deleted.", "a.txt was replaced since, so it stays."], isFailure: true))
        XCTAssertNil(rest)
        XCTAssertEqual(read(target, "a.txt"), "other")
    }

    // MARK: On the wheel

    func testOptions() {
        let options = FavouriteFolders.options(["/a/Invoices", "/a/Photos", "/b/Photos", "/a/A very long folder name"].map { URL(fileURLWithPath: $0, isDirectory: true) })
        XCTAssertEqual(options.map(\.title), ["Invoices", "a/Photos", "b/Photos", "A very l…r name"])
        XCTAssertEqual(options.map { FavouriteFolders.folder($0)?.path }, ["/a/Invoices", "/a/Photos", "/b/Photos", "/a/A very long folder name"])
        XCTAssertNil(FavouriteFolders.folder(.pdf))
        let mixed = FavouriteFolders.options(["/a/One", "/a/Two"].map { URL(fileURLWithPath: $0, isDirectory: true) }, copying: ["/a/Two", "/gone"])
        XCTAssertEqual(mixed.map(FavouriteFolders.copies), [false, true])
        XCTAssertEqual(mixed.map { FavouriteFolders.folder($0)?.path }, ["/a/One", "/a/Two"])
    }

    func testFoldersStayTogether() {
        func titles(_ options: [WheelOption]) -> [String] {
            WheelMenu(options).slices.map { switch $0 { case .option(let one): one.title; case .group(let name, _, let inside): "\(name) \(inside.count)" } }
        }
        func many(_ count: Int) -> [WheelOption] { (0..<count).map { WheelOption(id: "o\($0)", title: "\($0)", symbol: "doc", order: $0, group: $0 % 2 == 0 ? .convert : .tools) } }
        let folders = FavouriteFolders.options(["/a/One", "/a/Two", "/a/Three"].map { URL(fileURLWithPath: $0, isDirectory: true) })
        XCTAssertEqual(titles(folders), ["One", "Two", "Three"], "the shortcut")
        XCTAssertEqual(titles([.pdf, .share] + folders), ["PDF", "Folders 3", "Share"])
        XCTAssertEqual(titles([.pdf, .share, folders[0]]), ["PDF", "One", "Share"])
        XCTAssertEqual(titles(many(5) + folders), ["0", "1", "2", "3", "4", "Folders 3"])
        XCTAssertEqual(titles(many(6) + folders), ["Convert 3", "Tools 3", "Folders 3"])
        XCTAssertEqual(titles(many(12) + [.share] + folders), ["Convert 6", "Tools 6", "Folders 3", "Share"])
        XCTAssertEqual(titles(many(8)).count, 8, "as before without folders")
    }

    func testSettingsAndWarning() {
        let name = "FileConverterTests.\(UUID().uuidString)", defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = AppSettings(defaults)
        XCTAssertEqual(settings.favouriteFolders, [])
        XCTAssertFalse(settings.knowsAboutMoving)
        defaults.set(["/a", 3, "b", "/a"] + (0..<20).map { "/\($0)" } as [Any], forKey: "FavouriteFolders")
        XCTAssertEqual(settings.favouriteFolders.count, 8)
        XCTAssertEqual(settings.favouriteFolders[0].path, "/a")
        defaults.set("x", forKey: "FavouriteFolders")
        XCTAssertEqual(settings.favouriteFolders, [])
        let request = InputRequest.moving([URL(fileURLWithPath: "/Downloads/Lease.pdf")], to: target)
        XCTAssertEqual(request.title, "Move to Invoices?")
        XCTAssertTrue(request.isAgreement)
        XCTAssertTrue(request.hint!.hasPrefix("Lease.pdf leaves Downloads and goes into Invoices. No copy stays behind."))
    }
}
