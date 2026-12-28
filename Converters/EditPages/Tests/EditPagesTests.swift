import ConverterCore
import TestKit
import PDFKit
import XCTest
@testable import EditPagesConverter

final class EditPagesTests: ConverterTestCase {
    override var converters: [any Converter] { EditPagesConverter.converters }

    private func edit(_ file: URL, _ choice: [(Int, Int)]) throws -> PDFDocument {
        try XCTUnwrap(PDFDocument(url: convert(file, pages: choice.map { PageChoice(index: $0.0, turn: $0.1) })))
    }

    private func words(_ document: PDFDocument) -> [String] {
        (0..<document.pageCount).map { document.page(at: $0)!.string!.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    func testDeleteTurnAndReorder() throws {
        let file = try save(makePDF(pages: ["A", "B", "C", "D", "E"]), "a.pdf")
        let result = try edit(file, [(4, 0), (0, 90), (3, 0), (1, 270)])
        XCTAssertEqual(words(result), ["E", "A", "D", "B"])
        XCTAssertEqual((0..<4).map { result.page(at: $0)!.rotation }, [0, 90, 0, 270])
        XCTAssertEqual(try names, ["a edited.pdf", "a.pdf"])
        // Turning adds to how the page stood already.
        let again = try edit(folder.appendingPathComponent("a edited.pdf"), [(0, 0), (1, 270), (2, 180), (3, 180)])
        XCTAssertEqual((0..<4).map { again.page(at: $0)!.rotation }, [0, 0, 180, 90])
        XCTAssertEqual(words(try edit(file, [(2, 0)])), ["C"])
        XCTAssertEqual(words(try edit(file, [4, 3, 2, 1, 0].map { ($0, 0) })), ["E", "D", "C", "B", "A"])
    }

    func testDeletedPagesAreReallyGone() throws {
        let document = PDFDocument()
        for (index, side) in [30, 900].enumerated() {
            document.insert(try XCTUnwrap(PDFDocument(data: makePDF(pages: ["P\(index)"], picture: grainyPicture(side)))?.page(at: 0)?.copy() as? PDFPage), at: index)
        }
        let file = try save(XCTUnwrap(document.dataRepresentation()), "a.pdf")
        _ = try edit(file, [(0, 0)])
        XCTAssertLessThan(try Data(contentsOf: folder.appendingPathComponent("a edited.pdf")).count, try Data(contentsOf: file).count / 5)
    }

    func testLinksAndContentsFollowTheirPages() throws {
        let source = try XCTUnwrap(PDFDocument(data: makePDF(pages: ["A", "B", "C", "D"]))), document = PDFDocument()
        for index in 0..<4 { document.insert(source.page(at: index)!.copy() as! PDFPage, at: index) }
        for (row, target) in [2, 1].enumerated() {
            let link = PDFAnnotation(bounds: CGRect(x: 20, y: 20 + row * 40, width: 80, height: 20), forType: .link, withProperties: nil)
            link.action = PDFActionGoTo(destination: PDFDestination(page: document.page(at: target)!, at: CGPoint(x: 0, y: 200)))
            document.page(at: 0)!.addAnnotation(link)
        }
        func entry(_ label: String, _ page: Int) -> PDFOutline {
            let item = PDFOutline()
            item.label = label; item.destination = PDFDestination(page: document.page(at: page)!, at: .zero)
            return item
        }
        let root = PDFOutline(), chapter = entry("Chapter B", 1)
        chapter.insertChild(entry("Section C", 2), at: 0)
        for (index, item) in [entry("Start", 0), chapter, entry("End", 3)].enumerated() { root.insertChild(item, at: index) }
        document.outlineRoot = root
        let file = try save(XCTUnwrap(document.dataRepresentation()), "a.pdf")

        let result = try edit(file, [(3, 0), (2, 0), (0, 0)])  // B is gone.
        let links = result.page(at: 2)!.annotations.compactMap { ($0.action as? PDFActionGoTo)?.destination.page ?? $0.destination?.page }
        XCTAssertEqual(links.map { result.index(for: $0) }, [1])
        XCTAssertEqual(result.page(at: 2)!.annotations.count, 1, "the link to the deleted page is still there")
        let new = try XCTUnwrap(result.outlineRoot)
        XCTAssertEqual((0..<new.numberOfChildren).map { new.child(at: $0)!.label }, ["Start", "Section C", "End"])
        XCTAssertEqual((0..<new.numberOfChildren).map { new.child(at: $0)!.destination?.page.map { result.index(for: $0) } }, [2, 1, 0])
    }

    func testNothingChanged() throws {
        expectFailure(.nothingChanged, try save(makePDF(pages: ["A", "B"]), "a.pdf"), pages: [PageChoice(index: 0), PageChoice(index: 1)])
        XCTAssertEqual(try names, ["a.pdf"])
    }

    func testRefusedBeforeTheWindowOpens() throws {
        let good = try save(makePDF(pages: ["A", "B"]), "a.pdf"), other = try save(makePDF(pages: ["C"]), "b.pdf")
        let locked = try save(makePDF(pages: ["A"], password: "hunter"), "locked.pdf"), broken = try save(Data("%PDF-1.4 nothing".utf8), "broken.pdf")
        XCTAssertEqual(try EditPages().input(for: [good])?.pages?.file, good)
        for (files, error) in [([good, other], ConversionError.oneAtATime), ([locked], .passwordProtected), ([broken], .damaged)] {
            XCTAssertThrowsError(try EditPages().input(for: files)) { XCTAssertEqual($0 as? ConversionError, error) }
        }
    }

    func testStopping() throws {
        let file = try save(makePDF(pages: ["A", "B"]), "a.pdf"), job = Job(pages: [PageChoice(index: 1), PageChoice(index: 0)])
        job.cancel()
        XCTAssertThrowsError(try EditPages().convert(file, job: job)) { XCTAssertEqual($0 as? ConversionError, .cancelled) }
        XCTAssertEqual(try names, ["a.pdf"])
    }
}
