import XCTest
@testable import ConverterCore
import TestKit

final class AnyFileTests: ConverterTestCase {
    private static let zip = WheelOption(id: "zip", title: "Zip", symbol: "z", order: 900, makes: "zip", failureTitle: "Couldn't make the Zip", group: .tools, combinedVerb: "Zipped")

    private struct Zip: CombiningConverter {
        let info = ConverterInfo(id: "zip", option: AnyFileTests.zip, accepts: [], produces: ["zip"], acceptsAnyFile: true, acceptsFolders: true)
        let minimumFiles = 1
        func input(for files: [URL]) throws -> InputRequest? { .password(title: "Zip \(files.count)", confirm: true, optional: true) { _ in "Too short" } }
        func combine(_ files: [URL], job: Job) -> [ConversionResult] {
            [ConversionResult(source: files[0], outcome: ConversionError.catching {
                try files.forEach { try Inputs.check($0, allowingFolders: true) }
                let words = files.map { "\($0.baseName)\($0.hasDirectoryPath ? "/" : "")" }.joined(separator: ",") + (job.optionalPassword() == nil ? "" : " locked")
                return Output(url: try job.save(Data(words.utf8), in: files[0].deletingLastPathComponent(), name: files[0].baseName, type: "zip"))
            })]
        }
    }
    private struct Each: FileConverter {
        let info: ConverterInfo
        var known: String?
        init(_ id: String, _ option: WheelOption, _ accepts: [String], any: Bool = false, folders: Bool = false, recognizes: String? = nil) {
            info = ConverterInfo(id: id, option: option, accepts: accepts, produces: ["x"], acceptsAnyFile: any, acceptsFolders: folders)
            known = recognizes
        }
        func recognizes(_ file: URL) -> Bool { known.map { file.lastPathComponent.contains($0) } ?? false }
        func convert(_ file: URL, job: Job) throws -> Output { Output(url: file, note: info.id) }
    }
    private static let usual: [any Converter] = [Each("a", .pdf, ["docx", "jpg"], recognizes: "odd"), Each("b", .png, ["jpg"]), Each("c", .text, ["pdf"])]
    override var converters: [any Converter] { Self.usual + [Zip()] }
    private var with: Catalog { Catalog(converters) }

    private func urls(_ names: String...) -> [URL] { names.map { URL(fileURLWithPath: "/x/\($0)", isDirectory: $0.hasSuffix("/")) } }

    func testOfferedForEverythingWithoutChangingTheRest() {
        let without = Catalog(Self.usual), names = ["a.jpg", "b.docx", "c.pdf", "d.xyz", "noending", "folder/", "Some.app/"]
        var drops = names.map { [$0] }
        for first in names { for second in names { drops.append([first, second]); drops.append([first, second, "e.jpg"]) } }
        for drop in drops {
            let files = drop.map { URL(fileURLWithPath: "/x/\($0)", isDirectory: $0.hasSuffix("/")) }
            XCTAssertEqual(with.options(for: files), without.options(for: files) + [Self.zip], "\(drop)")
        }
        XCTAssertEqual(with.options(for: []), [])
        let filesOnly = Catalog([Each("z", Self.zip, [], any: true)]), foldersOnly = Catalog([Each("z", Self.zip, [], folders: true)])
        XCTAssertEqual([filesOnly.options(for: urls("a.q")).count, filesOnly.options(for: urls("f/")).count, filesOnly.options(for: urls("a.q", "f/")).count], [1, 0, 0])
        XCTAssertEqual([foldersOnly.options(for: urls("a.q")).count, foldersOnly.options(for: urls("f/")).count, foldersOnly.options(for: urls("a.q", "f/")).count], [0, 1, 0])
    }

    func testFoldersAndOddFilesReachIt() throws {
        let inner = folder.appendingPathComponent("Notes 1.2")
        try FileManager.default.createDirectory(at: inner.appendingPathComponent("sub"), withIntermediateDirectories: true)
        _ = try write("x", "Notes 1.2/sub/a.txt")
        let odd = try write("x", "odd")
        let output = try XCTUnwrap(run([inner, odd], option: "zip", password: "tiger-42").first).outcome.get()
        XCTAssertEqual(output.url.lastPathComponent, "Notes 1.2.zip")
        XCTAssertEqual(try String(contentsOf: output.url, encoding: .utf8), "Notes 1.2/,odd locked")
        XCTAssertEqual(try question([inner, odd], option: "zip")?.title, "Zip 2")
        // Others still don't get folders, and still recognize files by their contents.
        XCTAssertThrowsError(try with.run(.pdf, on: [inner])[0].outcome.get()) { XCTAssertEqual($0 as? ConversionError, .isFolder) }
        XCTAssertEqual(try with.run(.pdf, on: [odd])[0].outcome.get().note, "a")
        let each = Catalog([Each("named", Self.zip, ["txt"]), Each("any", Self.zip, [], any: true, folders: true)])
        XCTAssertEqual(try each.run(Self.zip, on: [inner, odd, inner.appendingPathComponent("sub/a.txt")]).map { try $0.outcome.get().note }, ["any", "any", "named"])
    }

    func testSettings() {
        XCTAssertEqual(with.choices.map(\.kind), [.photo, .pdf, .document, .other])
        XCTAssertTrue(with.choices.allSatisfy { $0.options.contains(Self.zip) })
        XCTAssertFalse(Catalog(Self.usual).choices.map(\.kind).contains(.other))
        var hidden = HiddenOptions()
        hidden.set(Self.zip, for: .other, hidden: true)
        XCTAssertEqual(with.options(for: urls("f/"), hiding: hidden), [])
        XCTAssertEqual(with.allHidden(for: urls("f/"), hiding: hidden)?.title, "Nothing to choose for folders and other files")
        XCTAssertEqual(with.options(for: urls("a.jpg"), hiding: hidden), [.pdf, .png, Self.zip])
        XCTAssertEqual(with.options(for: urls("a.jpg", "f/"), hiding: hidden), [.pdf, .png], "hidden for part of the drop")
    }

    func testWordsAndMistakes() {
        let saved = ConversionResult(source: URL(fileURLWithPath: "/a"), outcome: .success(Output(url: URL(fileURLWithPath: "/a.zip"))))
        XCTAssertEqual(Feedback(Self.zip, combines: true, files: 1, results: [saved]).title, "Saved a.zip")
        XCTAssertEqual(Feedback(Self.zip, combines: true, files: 3, results: [saved]).title, "Zipped 3 items into a.zip")
        XCTAssertEqual(with.problems(), [])
        XCTAssertEqual(Catalog([Each("one", Self.zip, [], any: true), Each("two", Self.zip, [], any: true)]).problems().count, 1)
        XCTAssertEqual(Catalog([Each("none", Self.zip, [])]).problems().count, 1)
    }

    func testOptionalPassword() throws {
        let optional = InputRequest.password(title: "Zip", confirm: true, optional: true), usual = InputRequest.password(title: "Lock", confirm: true)
        XCTAssertTrue(optional.typed("", repeated: "").ready)
        XCTAssertFalse(optional.typed("", repeated: "x").ready)
        XCTAssertFalse(optional.typed("x", repeated: "").ready)
        XCTAssertTrue(optional.typed("x", repeated: "x").ready)
        XCTAssertFalse(usual.typed("", repeated: "").ready)
        XCTAssertNil(Job(password: Secret("")).optionalPassword())
        XCTAssertNil(Job().optionalPassword())
        XCTAssertEqual(Job(password: Secret("x")).optionalPassword()?.reveal(), "x")
        XCTAssertThrowsError(try Job(password: Secret("")).password()) { XCTAssertEqual($0 as? ConversionError, .noPassword) }
    }
}
