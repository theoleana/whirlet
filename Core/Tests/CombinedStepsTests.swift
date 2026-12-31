@testable import ConverterCore
import XCTest

/// Adds words to a file, so that the result tells which steps ran.
private struct Adds: FileConverter {
    let info: ConverterInfo
    var ask: InputRequest?
    var work: (URL, Job) throws -> Output

    init(_ id: String, _ accepts: [String], _ produces: [String], ask: InputRequest? = nil, tools: [Tool] = [], _ work: ((URL, Job) throws -> Output)? = nil) {
        info = ConverterInfo(id: accepts == ["zz"] ? "\(id)-other" : "\(id)-converter", option: WheelOption(id: id, title: id.capitalized, symbol: "doc", order: 1), accepts: accepts, produces: produces, tools: tools)
        self.ask = ask
        self.work = work ?? { file, job in
            let text = try String(contentsOf: file, encoding: .utf8) + "+\(id)"
            return Output(url: try job.save(Data(text.utf8), in: file.deletingLastPathComponent(), name: "\(file.baseName) \(id)", type: produces[0]), note: "\(id) done")
        }
    }

    func input(for files: [URL]) throws -> InputRequest? { ask }
    func convert(_ file: URL, job: Job) throws -> Output { try work(file, job) }
}

private struct Joins: CombiningConverter {
    let info = ConverterInfo(id: "joins", option: WheelOption(id: "join", title: "Join", symbol: "doc", order: 2), accepts: ["aaq", "bbq"], produces: ["bbq"])
    let minimumFiles = 2
    func combine(_ files: [URL], job: Job) -> [ConversionResult] {
        let good = files.filter { (try? String(contentsOf: $0, encoding: .utf8))?.contains("bad") == false }
        let text = good.map { try! String(contentsOf: $0, encoding: .utf8) }.joined(separator: "|")
        return [ConversionResult(source: files[0], outcome: ConversionError.catching { Output(url: try job.save(Data(text.utf8), in: files[0].deletingLastPathComponent(), name: "Joined", type: "bbq")) })]
            + files.filter { !good.contains($0) }.map { ConversionResult(source: $0, outcome: .failure(.damaged)) }
    }
}

final class CombinedStepsTests: XCTestCase {
    private var folder: URL!, place: URL!, temporary: Set<String> = []

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("steps-\(UUID().uuidString)")
        place = folder.appendingPathComponent("Done")
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        temporary = work()
    }

    override func tearDown() {
        XCTAssertEqual(work(), temporary, "work between steps was left behind")
        try? FileManager.default.removeItem(at: folder)
    }

    private func work() -> Set<String> { Set((try? FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path))?.filter { $0.hasPrefix("whirlet-work-\(getpid())-") } ?? []) }
    private func names(_ folder: URL) throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0 != "Done" }.sorted() }
    private func text(_ url: URL) throws -> String { try String(contentsOf: url, encoding: .utf8) }
    private func file(_ name: String, _ text: String = "start") throws -> URL {
        let url = folder.appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        return url
    }

    /// aaq and bbq are made-up types, which count as documents.
    private let one = Adds("one", ["aaq"], ["aaq"]), two = Adds("two", ["aaq"], ["bbq"]), three = Adds("three", ["bbq"], ["bbq"])
    private let fails = Adds("fails", ["aaq", "bbq"], ["aaq", "bbq"]) { file, job in
        guard try String(contentsOf: file, encoding: .utf8).contains("bad") else { return Output(url: try job.save(Data("fine".utf8), in: file.deletingLastPathComponent(), name: "fine", type: file.pathExtension)) }
        throw ConversionError("it broke")
    }
    private let pages = Adds("pages", ["aaq"], ["aaq"]) { file, job in
        try job.saveFolder(in: file.deletingLastPathComponent(), name: "\(file.baseName) pages") { save in for page in 1...3 { try save(Data("p\(page)".utf8), "Page \(page)", "aaq") } }
    }
    private let idle = Adds("idle", ["aaq", "bbq"], ["aaq", "bbq"]) { _, _ in throw ConversionError.nothingToDo("it's fine already, so nothing was saved", stillInside: ["a name"]) }

    private func run(_ converters: [any Converter], _ ids: [String], _ files: [URL], ending: CombinedOption.Ending? = nil, answers: [String: CombinedOption.Answer] = [:], job: Job = Job(), name: String = "Mine") throws -> [ConversionResult] {
        let base = Catalog(converters)
        let steps = ids.map { id in CombinedOption.Step(base.options.first { $0.id == id }!, answer: answers[id]) }
        let option = CombinedOption(name: name, kind: .document, steps: steps, ending: ending), catalog = base.with([option])
        return catalog.run(catalog.options.first { $0.id == option.id }!, on: files, job: job)
    }

    func testStepsRunInOrderAndOnlyTheResultIsSaved() throws {
        let original = try file("a.aaq"), job = Job()
        let output = try run([one, two, three], ["one", "two", "three"], [original], job: job)[0].outcome.get()
        XCTAssertEqual(try text(output.url), "start+one+two+three")
        XCTAssertEqual(try names(folder), ["a.aaq", "a.bbq"])
        XCTAssertEqual(try text(original), "start")
        XCTAssertEqual(output.note, "One: one done · Two: two done · Three: three done")
        XCTAssertEqual(job.saved.map(\.url), [output.url])
    }

    func testSameTypeGetsTheOptionsNameAndClashesGetANumber() throws {
        let original = try file("a.aaq")
        for expected in ["a Mine.aaq", "a Mine 2.aaq"] { XCTAssertEqual(try run([one], ["one"], [original])[0].outcome.get().url.lastPathComponent, expected) }
    }

    func testMoveAndCopyAreForTheResult() throws {
        let original = try file("a.aaq")
        for expected in ["a.aaq", "a 2.aaq"] { XCTAssertEqual(try run([one], ["one"], [original], ending: .init(folder: place))[0].outcome.get().url.lastPathComponent, expected) }
        XCTAssertEqual(try names(folder), ["a.aaq"])
        XCTAssertEqual(try text(original), "start")

        let job = Job(), output = try run([two], ["two"], [original], ending: .init(folder: place, copies: true), job: job)[0].outcome.get()
        XCTAssertEqual(output.url, folder.appendingPathComponent("a.bbq"))
        XCTAssertEqual(try names(place), ["a 2.aaq", "a.aaq", "a.bbq"])
        XCTAssertEqual(job.results, [output.url], "sharing must not send it twice")
        // One Undo for both.
        var binned: [String] = []
        let undone = UndoRecord(job.saved)!.undo { binned.append($0.path); try FileManager.default.removeItem(at: $0) }
        XCTAssertFalse(undone.feedback.isFailure)
        XCTAssertEqual(Set(binned), [folder.appendingPathComponent("a.bbq").path, place.appendingPathComponent("a.bbq").path])
        XCTAssertEqual(try text(original), "start")
    }

    func testCopyLeavesNothingIfTheSecondPlaceFails() throws {
        let locked = folder.appendingPathComponent("Locked")
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
        let original = locked.appendingPathComponent("a.aaq")
        try Data("start".utf8).write(to: original)
        chmod(locked.path, 0o555)
        defer { chmod(locked.path, 0o755) }
        let job = Job(), result = try run([one], ["one"], [original], ending: .init(folder: place, copies: true), job: job)[0]
        XCTAssertThrowsError(try result.outcome.get())
        XCTAssertEqual(try names(place), [])
        XCTAssertEqual(job.saved, [])
    }

    func testFailureInTheMiddleNamesFileAndStepAndKeepsTheOthers() throws {
        let files = [try file("a.aaq"), try file("b.aaq", "bad"), try file("c.aaq")]
        let results = try run([one, fails, two], ["one", "fails", "two"], files)
        XCTAssertEqual(results.map { (try? $0.outcome.get())?.url.lastPathComponent }, ["a.bbq", nil, "c.bbq"])
        let option = CombinedOption(name: "Mine", kind: .document).wheelOption(0), feedback = Feedback(option, files: 3, results: results)
        XCTAssertEqual(feedback.title, "Converted 2 of 3 files")
        XCTAssertEqual(feedback.details, ["b.aaq: step 2, Fails: it broke"])
        XCTAssertEqual(try names(folder), ["a.aaq", "a.bbq", "b.aaq", "c.aaq", "c.bbq"])
    }

    func testStopNamesFileAndStepAndLeavesNothing() throws {
        let job = Job(), stops = Adds("stops", ["aaq"], ["aaq"]) { file, inner in
            job.cancel()
            XCTAssertTrue(inner.isCancelled, "Stop must reach the step that is running")
            return Output(url: try inner.save(Data(), beside: file, type: "aaq"))
        }
        let files = [try file("a.aaq"), try file("b.aaq")], results = try run([one, stops, two], ["one", "stops", "two"], files, job: job)
        XCTAssertEqual(try names(folder), ["a.aaq", "b.aaq"])
        let feedback = Feedback(CombinedOption(name: "Mine", kind: .document).wheelOption(0), files: 2, results: results)
        XCTAssertEqual(feedback.title, "Stopped")
        XCTAssertEqual(feedback.details, ["a.aaq: stopped during step 2, Stops", "Nothing was saved."])
    }

    func testNothingToDoGoesOnAndItsWarningArrives() throws {
        let original = try file("a.aaq"), output = try run([idle, two], ["idle", "two"], [original])[0].outcome.get()
        XCTAssertEqual(try text(output.url), "start+two")
        XCTAssertEqual(output.stillInside, ["a name"])
        XCTAssertEqual(output.note, "Idle: it's fine already · Two: two done")
        // Nothing at all to do: no copy, unless it was meant for a folder.
        XCTAssertThrowsError(try run([idle], ["idle"], [original])[0].outcome.get())
        XCTAssertEqual(try run([idle], ["idle"], [original], ending: .init(folder: place))[0].outcome.get().url, place.appendingPathComponent("a.aaq"))
        XCTAssertEqual(try text(original), "start")
    }

    func testStepThatMakesSeveralFiles() throws {
        let job = Job(), output = try run([pages, two], ["pages", "two"], [try file("a.aaq")], job: job)[0].outcome.get()
        XCTAssertEqual(output.url.lastPathComponent, "a")
        XCTAssertEqual(output.fileCount, 3)
        XCTAssertEqual(try names(output.url), ["Page 1.bbq", "Page 2.bbq", "Page 3.bbq"])
        XCTAssertEqual(try text(output.url.appendingPathComponent("Page 2.bbq")), "p2+two")
        XCTAssertEqual(job.saved.count, 1)
    }

    func testStepThatNeedsAllFiles() throws {
        let files = [try file("a.aaq"), try file("b.aaq", "bad"), try file("c.aaq")]
        let results = try run([one, Joins(), three], ["one", "join", "three"], files), output = try results[0].outcome.get()
        XCTAssertEqual(try text(output.url), "start+one|start+one+three")
        XCTAssertEqual(output.url.lastPathComponent, "Mine.bbq")
        XCTAssertEqual(results.dropFirst().map(\.source), [files[1]])
        XCTAssertThrowsError(try results[1].outcome.get()) { XCTAssertEqual(($0 as? ConversionError)?.message, "step 2, Join: \(ConversionError.damaged.message)") }
        let feedback = Feedback(CombinedOption(name: "Mine", kind: .document).wheelOption(0), combines: true, files: 3, results: results)
        XCTAssertEqual(feedback.title, "Turned 2 of 3 items into Mine.bbq")
        // Several from one file can be joined too.
        XCTAssertEqual(try text(run([pages, Joins()], ["pages", "join"], [files[0]])[0].outcome.get().url), "p1|p2|p3")
    }

    func testMissingStepAndFolderAreSaidAtOnce() throws {
        let gone = CombinedOption.Step(WheelOption(id: "gone", title: "Gone", symbol: "doc", order: 1)), original = try file("a.aaq")
        for (option, words) in [(CombinedOption(name: "Mine", kind: .document, steps: [.init(one.info.option), gone]), "Step 2, Gone, no longer exists"),
                                (CombinedOption(name: "Mine", kind: .document, steps: [.init(one.info.option)], ending: .init(folder: folder.appendingPathComponent("Nowhere"))), "The folder “Nowhere” was moved")] {
            let catalog = Catalog([one]).with([option]), offered = try XCTUnwrap(catalog.options(for: [original]).first { $0.id == option.id })
            XCTAssertThrowsError(try catalog.input(for: offered, files: [original])) { XCTAssertTrue(($0 as! ConversionError).message.hasPrefix(words), "\($0)") }
            XCTAssertThrowsError(try catalog.run(offered, on: [original])[0].outcome.get())
        }
        XCTAssertEqual(try names(folder), ["a.aaq"])
    }

    func testAnswers() throws {
        let words = Adds("words", ["aaq"], ["bbq"], ask: .text(title: "Words") { $0 == "no" ? "not that" : nil }) { file, job in Output(url: try job.save(Data(job.text().utf8), beside: file, type: "bbq")) }
        let original = try file("a.aaq")
        XCTAssertEqual(try text(run([words], ["words"], [original], answers: ["words": .text("hello")])[0].outcome.get().url), "hello")
        for answer in [CombinedOption.Answer.text("no"), .choice("x")] { XCTAssertThrowsError(try run([words], ["words"], [original], answers: ["words": answer])[0].outcome.get()) }

        // A password is asked for at the drop, reaches its step and is never stored.
        let locks = Adds("locks", ["aaq"], ["bbq"], ask: .password(title: "Lock")) { file, job in Output(url: try job.save(Data(job.password().reveal().utf8), beside: file, type: "bbq")) }
        let base = Catalog([one, locks]), option = CombinedOption(name: "Mine", kind: .document, steps: [.init(one.info.option), .init(locks.info.option)]), catalog = base.with([option])
        let offered = catalog.options.first { $0.id == option.id }!
        XCTAssertEqual(try catalog.input(for: offered, files: [original])?.title, "Lock")
        XCTAssertEqual(try text(catalog.run(offered, on: [original], job: Job(password: Secret("hunter2")))[0].outcome.get().url), "hunter2")
        XCTAssertThrowsError(try catalog.run(offered, on: [original])[0].outcome.get())
    }

    func testOnlyFittingStepsAreOffered() {
        let eyes = Adds("eyes", ["aaq"], ["aaq"], ask: .timeRange(title: "When", length: nil)), locks = Adds("locks", ["aaq"], ["aaq"], ask: .password(title: "Lock"))
        let choices = StepChoices(Catalog([one, two, three, eyes, locks]))
        func next(_ steps: [WheelOption]) -> [String] { choices.next(after: steps.map { .init($0) }, kind: .document).map(\.id).sorted() }
        XCTAssertEqual(next([]), ["locks", "one", "three", "two"])
        XCTAssertEqual(next([one.info.option]), ["locks", "two"])
        XCTAssertEqual(next([two.info.option]), ["three"])
        XCTAssertEqual(next([locks.info.option]), [], "nothing can open it any more")
        XCTAssertTrue(choices.asksAtEachDrop("locks", .document))
        XCTAssertNil(choices.question("locks", .document))
        XCTAssertEqual(choices.next(after: [], kind: .pdf).map(\.id), [])
    }

    func testWheelAndLineTreatItLikeAnyOption() throws {
        let option = CombinedOption(name: "Mine", kind: .document, steps: [.init(one.info.option), .init(two.info.option)]), catalog = Catalog([one, two, three]).with([option])
        let a = URL(fileURLWithPath: "/x/a.aaq"), b = URL(fileURLWithPath: "/x/b.bbq"), offered = catalog.options.first { $0.id == option.id }!
        XCTAssertTrue(catalog.options(for: [a, a]).contains(offered))
        XCTAssertFalse(catalog.options(for: [b]).contains(offered))
        XCTAssertFalse(catalog.options(for: [a], hiding: HiddenOptions(["document/\(option.id)"])).contains(offered))
        XCTAssertEqual(catalog.workers(for: offered, files: [a]), [option.id, "one-converter", "two-converter"])
        XCTAssertEqual(catalog.with([]).options, Catalog([one, two, three]).options, "making it again leaves nothing of the old ones")
        // Eight of them still fit in their own ring.
        let many = Catalog([one, two, three]).with((0..<9).map { CombinedOption(name: "\($0)", kind: .document, steps: [.init(one.info.option)]) })
        for case .group(let title, _, _) in WheelMenu(many.options(for: [a])).slices { XCTAssertNotEqual(title, "More") }
        XCTAssertEqual(many.options.filter { $0.group == .steps }.count, 8)
    }

    func testDownloadsOfEveryStepAreAskedForFirst() {
        func program(_ id: String) -> Tool {
            .download(Download(id: id, name: id, maker: "", purpose: "", version: "1", address: URL(string: "https://example.com/\(id).zip")!, bytes: 1, installedBytes: 1, sha256: "", root: id, programs: "bin", main: "no-such-program-\(id)", own: [], team: "", signed: []), program: "no-such-program-\(id)")
        }
        // "last" has two converters; only the one for bb is ever used here.
        let first = Adds("first", ["aaq"], ["bbq"]), last = Adds("last", ["bbq"], ["bbq"], tools: [program("needed")]), other = Adds("last", ["zz"], ["zz"], tools: [program("other")])
        let option = CombinedOption(name: "Mine", kind: .document, steps: [.init(first.info.option), .init(last.info.option)]), catalog = Catalog([first, last, other]).with([option])
        XCTAssertEqual(catalog.missing(for: catalog.options.first { $0.id == option.id }!, files: [URL(fileURLWithPath: "/x/a.aaq")]).map(\.id), ["needed"])
    }

    /// If the private folder can't be written to, a step fails instead of saving beside the original.
    func testUnfinishedWorkNeverGoesBesideTheOriginal() throws {
        let original = try file("a.aaq"), job = Job()
        job.destination = folder.appendingPathComponent("Nowhere")
        job.savesOnlyInDestination = true
        XCTAssertThrowsError(try job.save(Data(), beside: original, type: "bbq"))
        XCTAssertEqual(try names(folder), ["a.aaq"])
    }

    func testStoredAndDamaged() {
        let name = "steps-tests-\(UUID().uuidString)", defaults = UserDefaults(suiteName: name)!, settings = AppSettings(defaults)
        defer { defaults.removePersistentDomain(forName: name) }
        let option = CombinedOption(name: "Mine", kind: .pdf, steps: [.init(one.info.option, answer: .picture(width: 10, height: nil))], ending: .init(folder: place, copies: true))
        settings.combinedOptions = [option]
        XCTAssertEqual(settings.combinedOptions, [option])
        defaults.set(["{broken"] + (defaults.stringArray(forKey: "CombinedOptions") ?? []), forKey: "CombinedOptions")
        XCTAssertEqual(settings.combinedOptions, [option])
    }

    /// The work lies in a folder that the next start clears up after a crash.
    func testWorkIsWhereACrashIsTidiedUp() throws {
        var seen: URL?
        let looks = Adds("looks", ["aaq"], ["bbq"]) { file, job in
            seen = job.destination
            return Output(url: try job.save(Data(), beside: file, type: "bbq"))
        }
        _ = try run([one, looks], ["one", "looks"], [try file("a.aaq")])
        let parts = try XCTUnwrap(seen).deletingLastPathComponent().lastPathComponent
        XCTAssertTrue(parts.hasPrefix("whirlet-work-\(getpid())-"), parts)
        // The same folder, left by a process that is gone.
        let crashed = folder.appendingPathComponent(parts.replacingOccurrences(of: "-\(getpid())-", with: "-99999999-"))
        try FileManager.default.createDirectory(at: crashed.appendingPathComponent("1-1"), withIntermediateDirectories: true)
        TemporaryFolder.removeAbandoned(in: folder)
        XCTAssertFalse(FileManager.default.fileExists(atPath: crashed.path))
    }
}
