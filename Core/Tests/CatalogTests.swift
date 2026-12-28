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
        XCTAssertEqual(offered("a.pdf", "b.img"), ["pdf", "join"])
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

    // MARK: Asking for a password, and groups

    private struct Asking: FileConverter {
        let info = ConverterInfo(id: "lock", option: WheelOption(id: "lock", title: "Lock", symbol: "l", order: 1, group: .tools), accepts: ["pdf"], produces: ["pdf"])
        /// Decides from the files: "locked" ones need their password, others a new one, and not both at once.
        func input(for files: [URL]) throws -> InputRequest? {
            let locked = try files.filter { try String(contentsOf: $0, encoding: .utf8) == "locked" }
            if locked.isEmpty { return .password(title: "Add a password", confirm: true, button: "Add") }
            if locked.count < files.count { throw ConversionError("some are locked and some aren't") }
            return .password(title: "Remove the password", button: "Remove") { $0.reveal() == "tiger-42" ? nil : "Wrong" }
        }
        func convert(_ file: URL, job: Job) throws -> Output {
            let tool = try job.run(URL(fileURLWithPath: "/usr/bin/wc"), ["-c"], timeout: 5, stdin: Data(job.password().reveal().utf8))
            return Output(url: file, note: String(decoding: tool.output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    func testPasswordReachesTheConverterAndIsAskedForOnce() throws {
        let catalog = Catalog([Asking(), Fake("img", .pdf, ["img"])]), lock = Asking().info.option
        let files = try [write("x", "a.pdf"), write("x", "b.pdf")]
        XCTAssertEqual(try catalog.input(for: lock, files: files)?.confirm, true)
        XCTAssertNil(try catalog.input(for: .pdf, files: files))
        let results = catalog.run(lock, on: files, job: Job(password: Secret("tiger-42")))
        XCTAssertEqual(try results.map { try $0.outcome.get().note }, ["8", "8"])
        XCTAssertThrowsError(try catalog.run(lock, on: files)[0].outcome.get()) { XCTAssertEqual($0 as? ConversionError, .noPassword) }
    }

    func testQuestionDependsOnTheDroppedFiles() throws {
        let catalog = Catalog([Asking(), Fake("img", Asking().info.option, ["img"])]), lock = Asking().info.option
        let open = try write("x", "a.pdf"), locked = try write("locked", "b.pdf"), other = try write("x", "c.img")
        XCTAssertEqual(try catalog.input(for: lock, files: [open, other])?.title, "Add a password")
        let remove = try XCTUnwrap(catalog.input(for: lock, files: [locked]))
        XCTAssertEqual([remove.title, remove.button], ["Remove the password", "Remove"])
        XCTAssertEqual(remove.check(Secret("no")), "Wrong")
        XCTAssertNil(remove.check(Secret("tiger-42")))
        XCTAssertNil(try catalog.input(for: lock, files: [other]))
        XCTAssertThrowsError(try catalog.input(for: lock, files: [open, locked])) {
            let feedback = Feedback(lock, files: 2, refused: $0 as! ConversionError)
            XCTAssertEqual(feedback, Feedback(title: "Couldn't convert these 2 files", details: ["Some are locked and some aren't."], isFailure: true))
        }
    }

    func testSummaryListsEveryOptionByGroup() {
        let catalog = Catalog([Asking(), Fake("a", .text, ["pdf"]), Fake("b", .jpg, ["pdf"])])
        XCTAssertEqual(catalog.summary, ["Convert: JPG, Text", "Tools: Lock"])
    }

    func testSecretsNeverPrint() {
        let secret = Secret("tiger-42")
        var dumped = ""
        dump([secret], to: &dumped)
        dump(Job(password: secret), to: &dumped)
        for text in ["\(secret)", String(reflecting: secret), String(describing: Optional(secret)), dumped] { XCTAssertFalse(text.contains("tiger"), text) }
    }

    func testToolThatIgnoresItsInputDoesNoHarm() throws {
        let result = try Job().run(URL(fileURLWithPath: "/usr/bin/true"), [], timeout: 5, stdin: Data(count: 5_000_000))
        XCTAssertEqual(result.status, 0)
    }

    func testGroupsDefaultToConvertAndMustAgree() {
        XCTAssertEqual(WheelOption.pdf.group, .convert)
        let other = WheelGroup(id: "tools", title: "Different", symbol: "d", order: 1)
        let clash = Catalog([Asking(), Fake("y", WheelOption(id: "y", title: "Y", symbol: "y", order: 2, group: other), ["a"])])
        XCTAssertTrue(clash.problems().contains { $0.contains("Wheel group \"tools\"") })
    }

    // MARK: Files that already are what an option makes

    func testMixedDropsIgnoreFilesThatAreAlreadyRight() throws {
        let compress = WheelOption(id: "compress", title: "Compress", symbol: "c", order: 200)
        let catalog = Catalog([Fake("office", .pdf, ["docx"]), Fake("heic-jpg", .jpg, ["heic", "png"]), Fake("small-office", compress, ["docx", "pdf"])])
        func offered(_ names: String...) -> [String] { catalog.options(for: names.map { URL(fileURLWithPath: "/\($0)") }).map(\.id) }
        XCTAssertEqual(offered("a.pdf", "b.docx"), ["pdf", "compress"])
        XCTAssertEqual(offered("a.pdf"), ["compress"], "nothing left to convert")
        XCTAssertEqual(offered("a.heic", "b.jpg"), ["jpg"])
        XCTAssertEqual(offered("a.heic", "b.JPEG", "c.png"), ["jpg"])
        XCTAssertEqual(offered("a.jpg", "b.jpeg"), [])
        XCTAssertEqual(offered("a.heic", "b.docx"), ["pdf"], "today's fallback stays")
    }

    func testMessageMentionsFilesLeftAlone() throws {
        let files = [URL(fileURLWithPath: "/a.pdf"), URL(fileURLWithPath: "/b.docx"), URL(fileURLWithPath: "/c.docx")]
        let left = ConversionResult(source: files[0], outcome: .failure(.already("PDF")))
        func ok(_ i: Int) -> ConversionResult { ConversionResult(source: files[i], outcome: .success(Output(url: files[i].deletingPathExtension().appendingPathExtension("pdf")))) }
        XCTAssertEqual(Feedback(.pdf, files: 2, results: [left, ok(1)]), Feedback(title: "Saved b.pdf", details: ["a.pdf was left alone: already PDF."]))
        let bad = ConversionResult(source: files[2], outcome: .failure(.damaged))
        let mixed = Feedback(.pdf, files: 3, results: [left, ok(1), bad])
        XCTAssertEqual([mixed.title] + mixed.details, ["Converted 1 of 2 files", "c.docx: the file is damaged or incomplete", "a.pdf was left alone: already PDF."])
        XCTAssertTrue(mixed.isFailure)
        XCTAssertEqual(Feedback(.pdf, files: 1, results: [left]).details, ["a.pdf: it's already a PDF"])
    }
}
