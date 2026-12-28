import XCTest
@testable import ConverterCore
import TestKit

/// The rules for what the wheel offers, tried with made-up converters.
final class CatalogTests: ConverterTestCase {
    private struct Fake: FileConverter {
        let info: ConverterInfo
        var sniffs = false
        init(_ id: String, _ option: WheelOption, _ accepts: [String], sniffs: Bool = false) {
            info = ConverterInfo(id: id, option: option, accepts: accepts, produces: ["out"])
            self.sniffs = sniffs
        }
        func recognizes(_ file: URL) -> Bool { sniffs }
        func convert(_ file: URL, job: Job) throws -> Output { Output(url: file, note: info.id) }
    }

    private struct FakeJoin: CombiningConverter {
        let info: ConverterInfo
        let minimumFiles = 2
        func combine(_ files: [URL], job: Job) -> [ConversionResult] { [] }
    }

    private let small = WheelOption(id: "small", title: "Small", symbol: "s", order: 200)
    private let join = WheelOption(id: "join", title: "Join", symbol: "j", order: 900)
    private var catalog: Catalog {
        Catalog([
            FakeJoin(info: ConverterInfo(id: "join", option: join, accepts: ["img", "pdf"], produces: ["pdf"])),
            Fake("small", small, ["pdf"]), Fake("doc", .pdf, ["doc"]), Fake("img", .pdf, ["img"], sniffs: true),
        ])
    }

    private func offered(_ names: String...) -> [String] { catalog.options(for: names.map { URL(fileURLWithPath: "/x/\($0)") }).map(\.id) }

    func testOffersOnlyWhatFitsTheFiles() {
        XCTAssertEqual(offered("a.IMG"), ["pdf"])
        XCTAssertEqual(offered("a.img", "b.img"), ["pdf", "join"])
        XCTAssertEqual(offered("a.img", "b.doc"), ["pdf"])  // Two converters share the option.
        XCTAssertEqual(offered("a.pdf"), ["small"])
        XCTAssertEqual(offered("a.pdf", "b.pdf"), ["small", "join"])
        XCTAssertEqual(offered("a.pdf", "b.img"), ["join"])
        XCTAssertEqual(offered("a.pdf", "b.doc"), ["pdf"])  // Nothing fits both: the first that helps.
        XCTAssertEqual(offered("a.zip", "b.img"), ["pdf"])
        XCTAssertEqual(offered("a.zip"), [])
        XCTAssertEqual(catalog.options(for: [URL(fileURLWithPath: "/x/folder.pdf", isDirectory: true)]), [])
    }

    func testPicksTheRightConverterForEachFile() throws {
        let files = try ["a.doc", "b.img", "c.pdf", "mystery"].map { try write("x", $0) }
        let results = catalog.run(.pdf, on: files + [folder, folder.appendingPathComponent("gone.doc")]).map(\.outcome)
        XCTAssertEqual(try results[0].get().note, "doc")
        XCTAssertEqual(try results[1].get().note, "img")
        XCTAssertThrowsError(try results[2].get()) { XCTAssertEqual($0 as? ConversionError, .already("PDF")) }
        XCTAssertEqual(try results[3].get().note, "img")  // Recognised by its contents.
        XCTAssertThrowsError(try results[4].get()) { XCTAssertEqual($0 as? ConversionError, .isFolder) }
        XCTAssertThrowsError(try results[5].get()) { XCTAssertEqual($0 as? ConversionError, .missing) }
        let cancelled = Job()
        cancelled.cancel()
        XCTAssertThrowsError(try catalog.run(.pdf, on: files, job: cancelled)[0].outcome.get()) { XCTAssertEqual($0 as? ConversionError, .cancelled) }
    }

    func testMistakesAreReported() {
        XCTAssertEqual(catalog.problems(), [])
        func problem(_ converters: [any Converter], _ words: String, line: UInt = #line) {
            XCTAssertTrue(Catalog(converters).problems().contains { $0.contains(words) }, words, line: line)
        }
        problem([Fake("same", .pdf, ["a"]), Fake("same", small, ["b"])], "Duplicate converter ID \"same\"")
        problem([Fake("x", .pdf, ["a"]), Fake("y", .pdf, ["a"])], "Two converters turn .a into \"pdf\": x, y")
        problem([Fake("x", .pdf, ["a"]), Fake("y", WheelOption(id: "pdf", title: "Other", symbol: "o", order: 1), ["b"])], "described differently")
        problem([Fake("Bad ID", .pdf, ["a"])], "lower-case words")
        problem([Fake("x", .pdf, [".A"])], "without a dot")
        problem([Fake("x", .pdf, [])], "must say what it accepts")
    }

    // MARK: Saving and tools

    func testSavingNeverOverwritesAndCleansUp() throws {
        let job = Job(), big = try write("finished", "tmp.bin")
        _ = try write("mine", "a.txt")
        XCTAssertEqual(try job.save(Data("1".utf8), in: folder, name: "a", type: "txt").lastPathComponent, "a 2.txt")
        XCTAssertEqual(try job.save(fileAt: big, in: folder, name: "a", type: "txt").lastPathComponent, "a 3.txt")
        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent("a.txt"), encoding: .utf8), "mine")
        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent("a 3.txt"), encoding: .utf8), "finished")
        XCTAssertThrowsError(try job.save(fileAt: folder.appendingPathComponent("gone"), in: folder, name: "a", type: "txt"))
        let before = try names
        XCTAssertThrowsError(try job.saveFolder(in: folder, name: "half") { save in
            try save(Data("x".utf8), "one", "txt")
            throw ConversionError.renderFailed
        })
        XCTAssertEqual(try names, before)
    }

    func testToolOutputTimeoutAndCancel() throws {
        let shell = URL(fileURLWithPath: "/bin/sh")
        let result = try Job().run(shell, ["-c", "echo $WORD; pwd; head -c 300000 /dev/zero; echo oops >&2; exit 3"],
                                   in: folder, environment: ["WORD": "hello"], timeout: 10)
        XCTAssertEqual(result.status, 3)
        XCTAssertTrue(result.output.starts(with: Data("hello\n".utf8)))
        XCTAssertGreaterThan(result.output.count, 300_000)
        XCTAssertEqual(String(decoding: result.errors, as: UTF8.self), "oops\n")
        let start = Date()
        XCTAssertThrowsError(try Job().run(shell, ["-c", "trap '' TERM; while :; do sleep 0.1; done"], timeout: 0.5)) {
            XCTAssertEqual($0 as? ConversionError, .timedOut)
        }
        XCTAssertLessThan(Date().timeIntervalSince(start), 8)
        XCTAssertThrowsError(try Tool.bundled(folder: "X", name: "nothing", path: "bin/nothing").locate()) {
            XCTAssertEqual(($0 as? ConversionError)?.message, "nothing, which this needs, is missing from File Converter")
        }
    }
}
