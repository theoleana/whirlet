import ConverterCore
import TestKit
import XCTest
@testable import ZipConverter

final class ZipTests: ConverterTestCase {
    override var converters: [any Converter] { ZipConverter.converters }

    /// Unpacks with 7-Zip and gives the paths of all files and folders.
    private func unpack(_ file: URL, password: String? = nil) throws -> (status: Int32, folder: URL, paths: [String]) {
        let target = folder.appendingPathComponent("out \(UUID().uuidString)"), process = Process(), input = Pipe()
        process.executableURL = try Zip.tool.locate()
        process.arguments = ["x", "-bso0", "-bsp0", "-o\(target.path)", "--", file.path]
        process.environment = ["LC_ALL": "en_US.UTF-8"]
        process.standardInput = input
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        try input.fileHandleForWriting.write(contentsOf: Data(((password ?? "") + "\n").utf8))
        try input.fileHandleForWriting.close()
        process.waitUntilExit()
        return (process.terminationStatus, target, ((try? FileManager.default.subpathsOfDirectory(atPath: target.path)) ?? []).sorted())
    }

    private func makeFolder(_ name: String) throws -> URL {
        let root = folder.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("deep/hollow"), withIntermediateDirectories: true)
        try Data("inner".utf8).write(to: root.appendingPathComponent("deep/żółw.txt"))
        try Data("#!/bin/sh".utf8).write(to: root.appendingPathComponent("run.sh"))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.appendingPathComponent("run.sh").path)
        try Data("finder".utf8).write(to: root.appendingPathComponent(".DS_Store"))
        try FileManager.default.createSymbolicLink(atPath: root.appendingPathComponent("link").path, withDestinationPath: "run.sh")
        return root
    }

    func testOneFile() throws {
        let output = try output(write("hello", "my notes.txt"))
        XCTAssertEqual(output.url.lastPathComponent, "my notes.zip")
        XCTAssertNil(output.note)
        let result = try unpack(output.url)
        XCTAssertEqual(result.paths, ["my notes.txt"])
        XCTAssertEqual(try String(contentsOf: result.folder.appendingPathComponent("my notes.txt"), encoding: .utf8), "hello")
        try tool("/usr/bin/unzip", ["-tqq", output.url.path])
    }

    func testFolder() throws {
        let output = try output(makeFolder("Notes 1.2"))
        XCTAssertEqual(output.url.lastPathComponent, "Notes 1.2.zip")
        let result = try unpack(output.url), root = result.folder.appendingPathComponent("Notes 1.2")
        XCTAssertEqual(result.paths.map(\.precomposedStringWithCanonicalMapping), ["Notes 1.2", "Notes 1.2/deep", "Notes 1.2/deep/hollow", "Notes 1.2/deep/żółw.txt", "Notes 1.2/link", "Notes 1.2/run.sh"])
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: root.appendingPathComponent("run.sh").path))
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: root.appendingPathComponent("link").path), "run.sh")
    }

    func testSeveralItemsWithOddNames() throws {
        let items = [try makeFolder("Folder"), try write("1", "-rf"), try write("2", "@list"), try write("3", "a*b?.txt"), try write("4", "aXbY.txt"), try write("5", "no ending")]
        let results = run(Array(items.dropLast(2)) + [items[5]])
        XCTAssertEqual(results.count, 1)
        let output = try results[0].outcome.get()
        XCTAssertEqual(output.url.lastPathComponent, "Archive.zip")
        XCTAssertEqual(try unpack(output.url).paths.filter { !$0.contains("/") }, ["-rf", "@list", "Folder", "a*b?.txt", "no ending"], "and not aXbY.txt, which the star would match")
    }

    func testProblemsAreNamed() throws {
        let other = folder.appendingPathComponent("other", isDirectory: true)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        let same = other.appendingPathComponent("A.txt")
        try Data("2".utf8).write(to: same)
        let results = run([try write("1", "a.txt"), same, folder.appendingPathComponent("gone.txt")])
        XCTAssertEqual(try unpack(results[0].outcome.get().url).paths, ["a.txt"])
        XCTAssertEqual(results.dropFirst().map { result -> ConversionError? in if case .failure(let error) = result.outcome { return error } else { return nil } }, [.sameName, .missing])
    }

    func testUnreadableFilesMakeNoZip() throws {
        let root = try makeFolder("Private"), locked = root.appendingPathComponent("run.sh")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }
        expectFailure(.notEverything, root)
        XCTAssertEqual(try names, ["Private"])
    }

    func testPassword() throws {
        let question = try XCTUnwrap(question([write("x", "a.txt")]))
        XCTAssertTrue(question.confirm)
        XCTAssertTrue(question.isOptional)
        XCTAssertNil(question.check(Secret("tiger-42 !")))
        XCTAssertNotNil(question.check(Secret("żółw")))
        XCTAssertNotNil(question.check(Secret(String(repeating: "a", count: 100))))

        for item in [try write("top secret words", "s.txt"), try makeFolder("Hidden")] {
            let output = try output(item, password: "tiger-42 !")
            XCTAssertEqual(output.note, "Locked with your password")
            XCTAssertNil(try Data(contentsOf: output.url).range(of: Data("secret words".utf8)))
            XCTAssertNotEqual(try unpack(output.url, password: "wrong").status, 0)
            let result = try unpack(output.url, password: "tiger-42 !")
            XCTAssertEqual(result.status, 0)
            XCTAssertTrue(result.paths.contains { $0.hasSuffix("s.txt") || $0.hasSuffix("run.sh") })
        }
        XCTAssertNil(try output(write("x", "open.txt"), password: "").note, "an empty answer means no password")
    }

    func testCancel() throws {
        var noise = Data(count: 150_000_000)
        noise.withUnsafeMutableBytes { arc4random_buf($0.baseAddress!, $0.count) }
        try checkStoppingLeavesNothing([save(noise, "noise.bin")], after: 0.3)
    }

    func testNeverOverwrites() throws {
        let existing = try write("mine", "a.zip")
        XCTAssertEqual(try convert(write("hello", "a.txt")).lastPathComponent, "a 2.zip")
        XCTAssertEqual(try convert(existing).lastPathComponent, "a 3.zip", "a ZIP file can go into another")
        XCTAssertEqual(try String(contentsOf: existing, encoding: .utf8), "mine")
    }

    func testEmptyThings() throws {
        XCTAssertEqual(try unpack(convert(save(Data(), "nothing.txt"))).paths, ["nothing.txt"])
        let hollow = folder.appendingPathComponent("hollow", isDirectory: true)
        try FileManager.default.createDirectory(at: hollow, withIntermediateDirectories: true)
        XCTAssertEqual(try unpack(convert(hollow, password: "tiger-42")).paths, ["hollow"])
    }
}
