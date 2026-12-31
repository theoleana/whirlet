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

    func testOneFileOnly() {
        struct Asks: FileConverter {
            let info = ConverterInfo(id: "sign", option: WheelOption(id: "sign", title: "Sign", symbol: "s", order: 1), accepts: ["pdf"], produces: ["pdf"], oneFileOnly: true)
            func convert(_ file: URL, job: Job) throws -> Output { throw ConversionError.unsupported }
        }
        let catalog = Catalog([Asks(), Fake("small", small, ["pdf"]), Fake("img", .pdf, ["img"])])
        func offered(_ names: String...) -> [String] { catalog.options(for: names.map { URL(fileURLWithPath: "/x/\($0)") }).map(\.id) }
        XCTAssertEqual(offered("a.pdf"), ["sign", "small"])
        XCTAssertEqual(offered("a.pdf", "b.pdf"), ["small"])
        XCTAssertEqual(offered("a.pdf", "b.img"), ["pdf"])
        XCTAssertEqual(offered("a.pdf", "b.other"), ["sign", "small"], "what nobody reads doesn't count")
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

    private struct Adjustable: FileConverter {
        let info: ConverterInfo
        init(_ id: String, _ option: WheelOption, _ accepts: [String], choices: [String] = ["low", "high"], usual: String = "high", count: Int = 1) {
            let setting = ConverterSetting(id: "quality", title: "Quality", choices: choices.map { .init($0, $0, "") }, usual: usual, note: "A note.")
            info = ConverterInfo(id: id, option: option, accepts: accepts, produces: ["x"], settings: Array(repeating: setting, count: count))
        }
        func convert(_ file: URL, job: Job) throws -> Output { Output(url: file, note: job.setting("quality")) }
    }

    func testEachConverterGetsItsOwnSetting() throws {
        let catalog = Catalog([Adjustable("sound", small, ["mp3", "mov"]), Adjustable("pdf", small, ["pdf"]), Fake("plain", .pdf, ["doc"])])
        XCTAssertEqual(catalog.problems(), [])
        XCTAssertEqual(catalog.settings(of: small, for: .pdf).map(\.id), ["pdf/quality"])
        XCTAssertEqual(catalog.settings(of: small, for: .pdf).first?.note, "A note.")
        XCTAssertEqual(catalog.settings(of: small, for: .video).map(\.id), ["sound/quality"])
        XCTAssertEqual(catalog.settings(of: small, for: .video).first?.note, "A note. Used for videos and sound.")
        XCTAssertEqual(catalog.settings(of: small, for: .photo), [])
        XCTAssertEqual(catalog.settings(of: .pdf, for: .document), [])
        let files = try [write("x", "a.mp3"), write("x", "b.pdf")]
        func notes(_ settings: [String: String]) throws -> [String?] {
            let job = Job()
            job.settings = settings
            return try catalog.run(small, on: files, job: job).map { try $0.outcome.get().note }
        }
        XCTAssertEqual(try notes([:]), ["high", "high"])
        XCTAssertEqual(try notes(["sound/quality": "low"]), ["low", "high"], "one converter's choice is not another's")
        XCTAssertEqual(try notes(["sound/quality": "gone", "pdf/quality": "low"]), ["high", "low"], "a choice that no longer exists")
    }

    func testSettingMistakesAreReported() {
        func problems(_ converter: Adjustable) -> String { Catalog([converter]).problems().joined() }
        XCTAssertEqual(problems(Adjustable("a", small, ["a"])), "")
        XCTAssertTrue(problems(Adjustable("a", small, ["a"], usual: "none")).contains("isn't one of its choices"))
        XCTAssertTrue(problems(Adjustable("a", small, ["a"], choices: ["high"])).contains("2 to 4 choices"))
        XCTAssertTrue(problems(Adjustable("a", small, ["a"], choices: ["high", "high"])).contains("different IDs"))
        XCTAssertTrue(problems(Adjustable("a", small, ["a"], count: 2)).contains("two settings"))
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
            XCTAssertEqual(($0 as? ConversionError)?.message, "nothing, which this needs, is missing from Whirlet")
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
        XCTAssertEqual(catalog.summary(), ["Convert: JPG, Text", "Tools: Lock"])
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

    // MARK: Size limits, progress and stopping

    /// Writes half the limit, reporting as it goes.
    private struct Shrinker: FileConverter {
        let type: String, least: Int
        var info: ConverterInfo { ConverterInfo(id: "shrink-\(type)", option: .sizeLimit, accepts: [type], produces: [type]) }
        func input(for files: [URL]) throws -> InputRequest? {
            .sizeLimit { [least, type] in $0 < least ? "The .\(type) files can't get that small." : nil }
        }
        func convert(_ file: URL, job: Job) throws -> Output {
            job.report(0.5, "Halfway")
            return Output(url: try job.save(Data(count: job.sizeLimit() / 2), beside: file, type: type))
        }
    }

    func testMixedDropAsksForOneLimitAndEachFileGoesToItsConverter() throws {
        let catalog = Catalog([Shrinker(type: "mp4", least: 3_000_000), Shrinker(type: "pdf", least: 1_000_000), Fake("shrink-img", .compress, ["img"])])
        XCTAssertEqual(catalog.problems(), [], "one option may serve different file types")
        XCTAssertFalse(Catalog([Shrinker(type: "pdf", least: 0), Fake("other", .sizeLimit, ["pdf"])]).problems().isEmpty, "but not the same type twice")
        let files = try [write("v", "a.mp4"), write("p", "b.pdf"), write("p", "c.pdf")]
        XCTAssertEqual(catalog.options(for: files), [.sizeLimit])
        let size = try XCTUnwrap(catalog.input(for: .sizeLimit, files: files)?.size)
        XCTAssertEqual(size.check(2_000_000), "The .mp4 files can't get that small.")
        XCTAssertNil(size.check(3_000_000))
        XCTAssertNil(try catalog.input(for: .sizeLimit, files: Array(files.dropFirst()))?.size?.check(2_000_000), "only the dropped types count")

        let job = Job(sizeLimit: 3_000_000)
        var seen: [JobProgress] = []
        job.onProgress { seen.append($0) }
        let made = try catalog.run(.sizeLimit, on: files, job: job).map { try $0.outcome.get().url.lastPathComponent }
        XCTAssertEqual(made, ["a 2.mp4", "b 2.pdf", "c 2.pdf"])
        XCTAssertEqual(seen.filter { $0.text != nil }.map(\.fraction), [0.5 / 3, 1.5 / 3, 2.5 / 3])
        XCTAssertEqual(seen.last, JobProgress(file: 3, files: 3, fraction: 2.5 / 3, text: "Halfway"))
        XCTAssertThrowsError(try catalog.run(.sizeLimit, on: files)[0].outcome.get()) { XCTAssertEqual($0 as? ConversionError, .noSizeLimit) }
    }

    func testReadingTheTypedLimit() {
        for (text, bytes) in [("10", 10_000_000), (" 2.5 mb", 2_500_000), ("2,5", 2_500_000), ("0.125", 125_000), ("1000", 1_000_000_000)] {
            XCTAssertEqual(try? SizeQuestion.bytes(from: text).get(), bytes, text)
        }
        for text in ["", "ten", "-5", "0", "0.01", "1,000", "1.000", "1e3", "inf", "nan", "999999999", "5 GB", "."] {
            XCTAssertNil(try? SizeQuestion.bytes(from: text).get(), text)
        }
    }

    func testReportsAreLimitedAndTidy() {
        let job = Job()
        var seen: [JobProgress] = []
        job.report(0.1)  // Nobody listens: harmless.
        job.onProgress { seen.append($0) }
        for step in 0...1000 { job.report(Double(step) / 1000, "Same words") }
        XCTAssertLessThan(seen.count, 60)
        XCTAssertEqual(seen.last?.fraction, 1)
        job.report(7, "Too far"); job.report(.nan, "Broken"); job.report(nil, "Unknown")
        XCTAssertEqual(seen.suffix(3).map(\.fraction), [1, 0, nil])
    }

    func testToolLinesArriveWhileItRuns() throws {
        var lines: [String] = [], firstAt: Date?
        let result = try Job().run(URL(fileURLWithPath: "/bin/sh"), ["-c", "printf 'one\\rtwo\\n'; sleep 0.6; printf 'last' >&2"], timeout: 5) {
            lines.append($0)
            if firstAt == nil { firstAt = Date() }
        }
        XCTAssertEqual(lines, ["one", "two", "last"])
        XCTAssertGreaterThan(Date().timeIntervalSince(firstAt!), 0.4)
        XCTAssertEqual(String(decoding: result.output, as: UTF8.self), "one\rtwo\n")
    }

    func testStoppingEndsTheToolAndLeavesNothing() throws {
        struct Slow: FileConverter {
            let info = ConverterInfo(id: "slow", option: .compress, accepts: ["mov"], produces: ["mp4"])
            func convert(_ file: URL, job: Job) throws -> Output {
                if file.baseName == "quick" { return Output(url: try job.save(Data("ok".utf8), beside: file, type: "mp4")) }
                return try job.withTemporaryFolder { folder in
                    let half = folder.appendingPathComponent("half")
                    _ = try job.run(URL(fileURLWithPath: "/bin/sh"), ["-c", "echo x > \"$0\"; echo started; exec sleep 30", half.path], timeout: 60) { _ in job.report(0.2) }
                    return Output(url: try job.save(fileAt: half, in: file.deletingLastPathComponent(), name: "never", type: "mp4"))
                }
            }
        }
        let catalog = Catalog([Slow()]), job = Job(), start = Date()
        let files = try [write("a", "quick.mov"), write("b", "slow.mov"), write("c", "later.mov")]
        job.onProgress { if $0.file == 2, ($0.fraction ?? 0) > 0.35 { job.cancel() } }
        let results = catalog.run(.compress, on: files, job: job)
        XCTAssertLessThan(Date().timeIntervalSince(start), 6)
        XCTAssertEqual(try names, ["later.mov", "quick.mov", "quick.mp4", "slow.mov"])
        let feedback = Feedback(.compress, files: 3, results: results)
        XCTAssertEqual(feedback, Feedback(title: "Stopped", details: ["quick.mp4 was already finished."]))
        XCTAssertThrowsError(try job.save(Data(), in: folder, name: "late", type: "x"), "nothing is saved after stopping")
    }

    func testSuggestingToShare() {
        struct Plain: FileConverter {
            var info: ConverterInfo
            func convert(_ file: URL, job: Job) throws -> Output { throw ConversionError.unsupported }
        }
        let clean = WheelOption(id: "clean", title: "Clean", symbol: "c", order: 1, group: .tools)
        let catalog = Catalog([Plain(info: ConverterInfo(id: "clean-a", option: clean, accepts: ["a"], produces: ["a"], suggestsSharing: true)),
                               Plain(info: ConverterInfo(id: "clean-b", option: clean, accepts: ["b"], produces: ["b"])),
                               Plain(info: ConverterInfo(id: "jpg", option: .jpg, accepts: ["a"], produces: ["jpg"]))])
        XCTAssertTrue(catalog.suggestsSharing(clean), "one converter of the option is enough")
        XCTAssertFalse(catalog.suggestsSharing(.jpg))
    }
}
