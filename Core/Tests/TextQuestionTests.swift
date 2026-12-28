import XCTest
@testable import ConverterCore
import TestKit

final class TextQuestionTests: ConverterTestCase {
    private struct Stamp: FileConverter {
        let info = ConverterInfo(id: "stamp", option: .pdf, accepts: ["txt"], produces: ["pdf"])
        func input(for files: [URL]) throws -> InputRequest? { .text(title: "Stamp") { $0.count > 5 ? "Too long" : nil } }
        func convert(_ file: URL, job: Job) throws -> Output {
            let text = try job.text()
            return Output(url: try job.save(Data(text.utf8), in: file.deletingLastPathComponent(), name: "\(file.baseName) \(text)", type: "pdf"), note: text)
        }
    }
    override var converters: [any Converter] { [Stamp()] }

    func testOneTrimmedLine() {
        func read(_ text: String) -> String? { try? TextQuestion.text(from: text).get() }
        XCTAssertEqual(read("  Draft\t2\n"), "Draft 2")
        XCTAssertEqual(read("a\r\nb\u{2028}c\u{0}d"), "a  b c d")
        XCTAssertEqual(read("Ünïcode 👨‍👩‍👧 مسودة"), "Ünïcode 👨‍👩‍👧 مسودة")
        for empty in ["", "  ", "\n\t", "\u{200B}\u{0}"] { XCTAssertThrowsError(try TextQuestion.text(from: empty).get()) { XCTAssertEqual(($0 as? ConversionError)?.message, "") } }
        XCTAssertEqual(read(String(repeating: "👨‍👩‍👧", count: 200))?.count, 200)
        XCTAssertNil(read(String(repeating: "x", count: 201)))
        XCTAssertThrowsError(try Job(text: "  ").text()) { XCTAssertEqual($0 as? ConversionError, .noTextTyped) }
        XCTAssertEqual(try Job(answer: .text(" a ")).text(), "a")
    }

    func testTextReachesTheConverterAndMakesSafeNames() throws {
        let file = try write("x", "a.txt")
        XCTAssertEqual(try question([file])?.text?.check("123456"), "Too long")
        XCTAssertEqual(try output(file, text: " Draft ").note, "Draft")
        XCTAssertEqual(try convert(file, text: "../../b/c").lastPathComponent, "a ..-..-b-c.pdf")
        expectFailure(.noTextTyped, file)
        let long = String(repeating: "👨‍👩‍👧", count: 100)
        let first = try convert(file, text: long).lastPathComponent, second = try convert(file, text: long).lastPathComponent
        XCTAssertLessThanOrEqual(max(first.utf8.count, second.utf8.count), 255)
        XCTAssertTrue(second.hasSuffix(" 2.pdf"))
        XCTAssertEqual(try names.count, 5)
    }

    func testOrdinaryNamesStayAsTheyAre() {
        for name in ["Photo 1", ".hidden", "a:b", "é — 日本", ""] { XCTAssertEqual(Job.fileName(name, ending: ".pdf"), name + ".pdf") }
    }
}
