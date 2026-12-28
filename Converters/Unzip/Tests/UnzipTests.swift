import ConverterCore
import TestKit
import XCTest
@testable import UnzipConverter

final class UnzipTests: ConverterTestCase {
    override var converters: [any Converter] { UnzipConverter.converters }

    /// Files to pack, outside the test's folder.
    private var source: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        source = FileManager.default.temporaryDirectory.appendingPathComponent("unzip-source-\(UUID().uuidString)")
        for (path, text) in ["Zażółć.txt": "hello", "sub/deep/two.txt": "two", "run.sh": "#!/bin/sh"] {
            let file = source.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file)
        }
        try FileManager.default.createDirectory(at: source.appendingPathComponent("hollow"), withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: source.appendingPathComponent("run.sh").path)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: source)
        try super.tearDownWithError()
    }

    private func archive(_ name: String, _ options: [String] = [], password: String? = nil, items: [String] = ["."]) throws -> URL {
        let file = folder.appendingPathComponent(name), process = Process(), input = Pipe()
        process.executableURL = try SevenZip.tool.locate()
        process.currentDirectoryURL = source
        process.arguments = ["a", "-bso0", "-bsp0"] + options + (password == nil ? [] : ["-p"]) + [file.path] + items
        process.environment = ["LC_ALL": "en_US.UTF-8"]
        process.standardInput = input
        process.standardOutput = FileHandle.nullDevice
        try process.run()
        try input.fileHandleForWriting.write(contentsOf: Data(((password ?? "") + "\n").utf8))
        try input.fileHandleForWriting.close()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        return file
    }

    private func checkFiles(_ output: Output, line: UInt = #line) throws {
        XCTAssertEqual(try contents(output).filter { !$0.hasPrefix(".") }, ["Zażółć.txt", "hollow", "run.sh", "sub"], line: line)
        XCTAssertEqual(try String(contentsOf: output.url.appendingPathComponent("sub/deep/two.txt"), encoding: .utf8), "two", line: line)
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: output.url.appendingPathComponent("run.sh").path), line: line)
        XCTAssertEqual(output.fileCount, 3, line: line)
    }

    func testKinds() throws {
        for name in ["a.zip", "b.7z", "c.tar"] {
            let output = try output(archive(name))
            XCTAssertEqual(output.url.lastPathComponent, String(name.first!))
            try checkFiles(output)
        }
        for (name, option) in [("d.tar.gz", "-czf"), ("e.tgz", "-czf"), ("f.tar.bz2", "-cjf"), ("g.txz", "-cJf")] {
            try tool("/usr/bin/tar", [option, folder.appendingPathComponent(name).path, "."], in: source)
            let output = try output(folder.appendingPathComponent(name))
            XCTAssertEqual(output.url.lastPathComponent, String(name.first!))
            try checkFiles(output)
        }
        try tool("/usr/bin/gzip", ["-k", source.appendingPathComponent("run.sh").path])
        try FileManager.default.moveItem(at: source.appendingPathComponent("run.sh.gz"), to: folder.appendingPathComponent("h.sh.gz"))
        XCTAssertEqual(try output(folder.appendingPathComponent("h.sh.gz")).fileCount, 1)
        XCTAssertNil(try question([folder.appendingPathComponent("a.zip")]))
    }

    /// Made by macOS itself, with its extra notes.
    func testFinderZipWithOneFolder() throws {
        let file = folder.appendingPathComponent("Archive.zip")
        try tool("/usr/bin/ditto", ["-ck", "--sequesterRsrc", "--keepParent", source.path, file.path])
        let output = try output(file)
        XCTAssertEqual(output.url.lastPathComponent, source.lastPathComponent, "the folder inside, not a folder in a folder")
        try checkFiles(output)
    }

    func testPasswords() throws {
        for (name, options) in [("aes.zip", ["-mem=AES256"]), ("old.zip", ["-mem=ZipCrypto"]), ("hidden.7z", ["-mhe=on"]), ("open.7z", [])] {
            // 7-Zip itself refuses other letters for ZIP files.
            let password = name.hasSuffix("zip") ? "tiger-42" : "tiger-42-ż", file = try archive(name, options, password: password)
            let question = try XCTUnwrap(question([file]), name)
            XCTAssertEqual(question.title, "Type the password")
            XCTAssertEqual(question.check(Secret("wrong")), "That password isn't right.", name)
            XCTAssertNil(question.check(Secret(password)), name)
            expectFailure(.wrongArchivePassword, file, password: "wrong-one")
            try checkFiles(output(file, password: password))
        }
        let other = try archive("other.zip", password: "lion-7")
        let both = try XCTUnwrap(question([folder.appendingPathComponent("aes.zip"), other, archive("plain.zip")]))
        XCTAssertEqual(both.hint, "It is used for all 2 locked archives.")
        XCTAssertTrue(both.check(Secret("tiger-42"))?.contains("other.zip") == true)
        try checkFiles(output(folder.appendingPathComponent("plain.zip"), password: "tiger-42"))
    }

    /// The smallest locked file is the one the password is tried on.
    func testPasswordWithAccentsInNames() throws {
        for (name, only) in [("one", "caf\u{E9}.txt"), ("two", "cafe\u{301}.txt"), ("three", "a*\u{E9}.txt")] {
            // Packed as a folder, so that the name comes from the disk and not from an argument.
            try FileManager.default.createDirectory(at: source.appendingPathComponent(name), withIntermediateDirectories: true)
            let made = try XCTUnwrap(fopen(source.path + "/\(name)/" + only, "w"))
            fputs("hi", made)
            fclose(made)
            for ending in ["zip", "7z"] {
                let file = try archive("\(name).\(ending)", password: "tiger-42", items: [name]), question = try XCTUnwrap(question([file]))
                XCTAssertEqual(question.check(Secret("wrong")), "That password isn't right.", "\(name).\(ending)")
                XCTAssertNil(question.check(Secret("tiger-42")), "\(name).\(ending)")
            }
        }
    }

    func testLinksAreLeftOut() throws {
        for path in ["N/pkg", "N/bin"] { try FileManager.default.createDirectory(at: source.appendingPathComponent(path), withIntermediateDirectories: true) }
        try Data("real".utf8).write(to: source.appendingPathComponent("N/pkg/x"))
        for (link, goal) in [("N/bin/x", "../pkg/x"), ("N/pkg/same", "x"), ("N/whole", "pkg"), ("N/absolute", "/etc/hosts"), ("N/bin/away", "../../../away")] {
            try FileManager.default.createSymbolicLink(atPath: source.appendingPathComponent(link).path, withDestinationPath: goal)
        }
        try tool("/usr/bin/tar", ["-czf", folder.appendingPathComponent("a.tar.gz").path, "N"], in: source)
        try tool("/usr/bin/ditto", ["-ck", "--keepParent", source.appendingPathComponent("N").path, folder.appendingPathComponent("b.zip").path])
        for file in try [folder.appendingPathComponent("a.tar.gz"), folder.appendingPathComponent("b.zip"), archive("c.7z", ["-snl"], items: ["N"])] {
            let output = try output(file)
            let made = try FileManager.default.subpathsOfDirectory(atPath: output.url.path).filter { !$0.contains("._") }.sorted()
            XCTAssertEqual(made, ["bin", "pkg", "pkg/x"], file.lastPathComponent)
            XCTAssertEqual(try String(contentsOf: output.url.appendingPathComponent("pkg/x"), encoding: .utf8), "real")
        }
    }

    // MARK: Tricks

    /// A ZIP file written by hand, because no tool makes one like this.
    private func zip(_ entries: [(name: String, data: Data, mode: Int)], size: Int? = nil) -> Data {
        func number(_ value: Int, _ size: Int) -> Data { Data((0..<size).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) }) }
        func join(_ parts: [Data]) -> Data { parts.reduce(Data(), +) }
        func checksum(_ data: Data) -> Int {
            var crc: UInt32 = 0xFFFF_FFFF
            for byte in data { crc ^= UInt32(byte); for _ in 0..<8 { crc = crc & 1 == 1 ? crc >> 1 ^ 0xEDB8_8320 : crc >> 1 } }
            return Int(~crc)
        }
        var file = Data(), list = Data()
        for entry in entries {
            let name = Data(entry.name.utf8)
            let sizes = join([number(checksum(entry.data), 4), number(entry.data.count, 4), number(size ?? entry.data.count, 4), number(name.count, 2), number(0, 2)])
            list += join([number(0x0201_4B50, 4), number(0x0314, 2), number(20, 2), Data(count: 8), sizes, Data(count: 6), number(entry.mode << 16, 4), number(file.count, 4), name])
            file += join([number(0x0403_4B50, 4), number(20, 2), Data(count: 8), sizes, name, entry.data])
        }
        let end = join([number(0x0605_4B50, 4), Data(count: 4), number(entries.count, 2), number(entries.count, 2), number(list.count, 4), number(file.count, 4), Data(count: 2)])
        return join([file, list, end])
    }

    func testNothingLeavesTheFolder() throws {
        let evil = Data("evil".utf8)
        for name in ["../escaped.txt", "a/../../escaped.txt", "/tmp/fc-escaped.txt", "..\\escaped.txt"] {
            expectFailure(.leadsOutside, try save(zip([("ok.txt", evil, 0o100644), (name, evil, 0o100644)]), "slip.zip"))
        }
        // First a link to a folder outside, then a file "in" it.
        let outside = folder.appendingPathComponent("outside")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        let linked = try save(zip([("ok.txt", evil, 0o100644), ("link", Data(outside.path.utf8), 0o120755), ("link/planted.txt", evil, 0o100644)]), "link.zip")
        if let output = try? output(linked) {
            let link = try? output.url.appendingPathComponent("link").resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink
            XCTAssertNotEqual(link, true)
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: outside.path), [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: "/tmp/fc-escaped.txt"))
        XCTAssertFalse(try names.contains("escaped.txt"))
        // Even a tool gone wrong can't write anywhere else.
        let target = folder.appendingPathComponent("forbidden")
        let result = try SevenZip.run(["x", "-o\(target.path)", "--", linked.path], work: outside, timeout: 20, job: Job())
        XCTAssertNotEqual(result.status, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
    }

    func testEnormousArchives() throws {
        // It says that it holds 3 GB in a few bytes.
        expectFailure(.hugeArchive, try save(zip([("big", Data("x".utf8), 0o100644)], size: 3_000_000_000), "claims.zip"))
        // It doesn't say how much, so the system has to stop it on the way.
        let zeros = folder.appendingPathComponent("zeros"), small = folder.appendingPathComponent("zeros.gz")
        FileManager.default.createFile(atPath: zeros.path, contents: nil)
        let handle = try FileHandle(forWritingTo: zeros)
        try handle.truncate(atOffset: 40_000_000)
        try handle.close()
        try tool("/usr/bin/gzip", [zeros.path])
        let result = try SevenZip.run(["x", "-so", "--", small.path], work: folder, largest: 1_000_000, timeout: 60, job: Job())
        XCTAssertEqual(result.output.count, 40_000_000)
        let out = folder.appendingPathComponent("out").realPath
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let stopped = try SevenZip.run(["x", "-o\(out.path)", "--", small.path], work: out.realPath, largest: 1_000_000, timeout: 60, job: Job())
        XCTAssertTrue([25, 153].contains(stopped.status), "\(stopped.status)")
        for file in try FileManager.default.contentsOfDirectory(at: out, includingPropertiesForKeys: [.fileSizeKey]) {
            XCTAssertLessThanOrEqual(try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0, 1_001_024)
        }
    }

    func testCancel() throws {
        var noise = Data(count: 60_000_000)
        noise.withUnsafeMutableBytes { arc4random_buf($0.baseAddress!, $0.count) }
        try noise.write(to: source.appendingPathComponent("noise"))
        let file = try archive("big.7z", ["-mx=1", "-m0=BZip2"])
        try checkStoppingLeavesNothing([file], after: 0.2)
    }

    func testNeverOverwrites() throws {
        let file = try archive("a.zip"), existing = folder.appendingPathComponent("a")
        try FileManager.default.createDirectory(at: existing, withIntermediateDirectories: true)
        XCTAssertEqual(try convert(file).lastPathComponent, "a 2")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: existing.path), [])
    }

    func testBadFilesFailCleanly() throws {
        let whole = try Data(contentsOf: archive("whole.zip"))
        expectFailure(.empty, try save(Data(), "empty.zip"))
        expectFailure(.damaged, try write("not an archive", "junk.zip"))
        expectFailure(.damaged, try write("not an archive", "junk.rar"))
        expectFailure(.damaged, try save(whole.prefix(whole.count / 2), "cut.zip"))
        var broken = whole
        broken[broken.range(of: Data("hello".utf8))!.lowerBound] = 0
        expectFailure(.damaged, try save(broken, "broken.zip"))
        expectFailure(.emptyArchive, try save(Data([0x50, 0x4B, 5, 6]) + Data(count: 18), "none.zip"))
        XCTAssertNil(try question([folder.appendingPathComponent("junk.zip")]))
        XCTAssertEqual(try names, ["broken.zip", "cut.zip", "empty.zip", "junk.rar", "junk.zip", "none.zip", "whole.zip"])
    }
}
