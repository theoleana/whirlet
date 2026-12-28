import XCTest
@testable import ConverterCore

final class ChoiceQuestionTests: XCTestCase {
    func testAnswers() throws {
        XCTAssertEqual(try Job(answer: .choice("grid")).choice(), "grid")
        XCTAssertThrowsError(try Job().choice()) { XCTAssertEqual($0 as? ConversionError, .noChoice) }
        XCTAssertEqual(try Job(answer: .pictureSize(PictureSize(width: 9))).pictureSize(), PictureSize(width: 9, height: nil, fit: .crop))
        for wrong in [nil, PictureSize(), PictureSize(width: 0), PictureSize(width: 5, height: 20_001)] {
            XCTAssertThrowsError(try Job(pictureSize: wrong).pictureSize()) { XCTAssertEqual($0 as? ConversionError, .noPictureSize) }
        }
    }

    func testTypedSizes() {
        func size(_ width: String, _ height: String) -> Any {
            switch PictureSizeQuestion.size(width: width, height: height) {
            case .success(let size): return size
            case .failure(let error): return error.message
            }
        }
        XCTAssertEqual(size(" 1080 ", "") as? PictureSize, PictureSize(width: 1080))
        XCTAssertEqual(size("", "20000") as? PictureSize, PictureSize(height: 20_000))
        XCTAssertEqual(size("", " ") as? String, "")
        for typed in ["0", "20001", "99999999999999999999"] { XCTAssertEqual(size(typed, "5") as? String, "Use 1 to 20000 pixels.") }
        for typed in ["-5", "1.5", "12px", "٣"] { XCTAssertEqual(size("5", typed) as? String, "Type whole numbers of pixels, such as 1080.") }
    }

    func testMostFiles() {
        struct Compare: CombiningConverter {
            let info = ConverterInfo(id: "compare", option: WheelOption(id: "compare", title: "Compare", symbol: "doc", order: 1), accepts: ["pdf"], produces: ["pdf"])
            let minimumFiles = 2, maximumFiles = 2
            func combine(_ files: [URL], job: Job) -> [ConversionResult] { [] }
        }
        let catalog = Catalog([Compare()])
        for count in 1...4 { XCTAssertEqual(catalog.options(for: (0..<count).map { URL(fileURLWithPath: "/\($0).pdf") }).isEmpty, count != 2) }
    }
}
