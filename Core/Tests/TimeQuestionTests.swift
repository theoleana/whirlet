import XCTest
@testable import ConverterCore

final class TimeQuestionTests: XCTestCase {
    func testReadingTimes() {
        for (typed, seconds) in [("90", 90), ("1:30", 90), ("1:02:05", 3725), ("1:30.5", 90.5), ("1:30,5", 90.5), (" 0:07 ", 7), ("1:3", 63), ("0", 0), ("12.", 12), ("75:00", 4500)] {
            XCTAssertEqual(try TimeQuestion.seconds(from: typed).get(), seconds, typed)
        }
        XCTAssertNil(try TimeQuestion.seconds(from: "  ").get())
        for typed in ["1:75", "1:60:00", "1:99:99"] { XCTAssertThrowsError(try TimeQuestion.seconds(from: typed).get(), typed) { XCTAssertTrue(($0 as! ConversionError).message.contains("59")) } }
        for typed in ["abc", "-5", "1:2:3:4", "1::3", "1.5:30", ".", "1e9", "1:300", "99999999", "1:30 pm"] {
            XCTAssertThrowsError(try TimeQuestion.seconds(from: typed).get(), typed) { XCTAssertTrue(($0 as! ConversionError).message.contains("such as 1:30, or"), typed) }
        }
        for typed in ["1:", "1:02:"] { XCTAssertThrowsError(try TimeQuestion.seconds(from: typed).get()) { XCTAssertEqual(($0 as! ConversionError).message, "") } }
    }

    func testRanges() {
        func range(_ from: String, _ to: String, _ length: Double? = 60.97) -> Any {
            switch InputRequest.timeRange(title: "Trim", length: length).time!.range(from: from, to: to) {
            case .success(let range): return range
            case .failure(let error): return error.message
            }
        }
        XCTAssertEqual(range("10", "") as? TimeRange, TimeRange(start: 10))
        XCTAssertEqual(range("", "20") as? TimeRange, TimeRange(start: 0, end: 20))
        XCTAssertEqual(range("10", "1:00.9") as? TimeRange, TimeRange(start: 10, end: 60.9))
        XCTAssertEqual(range("", "") as? String, "")
        XCTAssertEqual(range("0", "") as? String, "That keeps everything. Type where it should start or end.")
        XCTAssertEqual(range("20", "20") as? String, "The end must be after the start.")
        XCTAssertEqual(range("", "0") as? String, "The end can't be 0.")
        XCTAssertEqual(range("61", "") as? String, "The start must be before 1:00.9, where it ends.")
        XCTAssertEqual(range("", "1:01") as? String, "The end can't be after 1:00.9.")
        for unknown in [nil, 0, -3, Double.nan, .infinity] { XCTAssertEqual(range("5000", "", unknown) as? TimeRange, TimeRange(start: 5000)) }
        XCTAssertEqual([0, 7.4, 60, 3725, 59.99].map(TimeQuestion.words), ["0:00", "0:07.4", "1:00", "1:02:05", "0:59.9"])
        XCTAssertEqual(try Job(answer: .timeRange(TimeRange(start: 1, end: 3))).timeRange(), TimeRange(start: 1, end: 3))
        XCTAssertThrowsError(try Job().timeRange()) { XCTAssertEqual($0 as? ConversionError, .noTimeRange) }
    }
}
