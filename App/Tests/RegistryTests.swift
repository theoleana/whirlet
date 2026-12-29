import ConverterCore
import ConverterRegistry
import XCTest

/// The real converters together. New converters may add options, so this checks that the original
/// ones are still offered, in the same order, and never needs changing when a converter is added.
final class RegistryTests: XCTestCase {
    private let catalog = Catalog(ConverterRegistry.allConverters)

    func testNoMistakes() { XCTAssertEqual(catalog.problems(), []) }

    /// Beyond 8 in a group, the last ones move under "More", where few people look.
    func testNothingForPDFsIsUnderMore() {
        for names in [["a.pdf"], ["a.pdf", "b.pdf"], ["a.pdf", "b.pdf", "c.pdf"]] {
            for case .group(let title, _, let options) in WheelMenu(catalog.options(for: names.map { URL(fileURLWithPath: "/x/\($0)") })).slices {
                XCTAssertNotEqual(title, "More", "\(names): \(options.map(\.title)). Give an option another group, or oneFileOnly.")
            }
        }
    }

    func testOriginalOptionsAreStillOffered() {
        let tools = ["compress", "split", "jpg", "png", "text"]
        let expected: [([String], [String])] = [
            (["a.jpg"], ["pdf"]), (["a.jpg", "b.HEIC"], ["pdf", "merge"]), (["a.docx"], ["pdf"]),
            (["a.docx", "b.md", "c.png"], ["pdf"]), (["a.pdf"], tools), (["a.pdf", "b.pdf"], tools + ["merge"]),
            (["a.pdf", "b.png"], ["merge"]), (["a.pdf", "b.docx"], ["pdf"]),
        ]
        for (names, options) in expected {
            let offered = catalog.options(for: names.map { URL(fileURLWithPath: "/x/\($0)") }).map(\.id)
            XCTAssertEqual(offered.filter(options.contains), options, "\(names)")
        }
    }
}
