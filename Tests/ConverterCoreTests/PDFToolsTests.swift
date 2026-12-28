import CoreGraphics
import ImageIO
import PDFKit
import XCTest
@testable import ConverterCore

final class PDFToolsTests: SampleTestCase {
    private func save(_ data: Data, _ name: String) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    private func contents(_ output: Output) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: output.url.path).sorted()
    }

    private func grainyPicture(_ side: Int) -> CGImage {
        var pixels = [UInt8](repeating: 255, count: side * side * 4)
        for i in 0..<(side * side) {
            let grain = Int.random(in: -8...8)
            pixels[i * 4] = UInt8(clamping: (i % side) * 255 / side + grain)
            pixels[i * 4 + 1] = UInt8(clamping: (i / side) * 255 / side + grain)
            pixels[i * 4 + 2] = UInt8(clamping: 100 + grain)
        }
        return CGContext(data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                         space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!.makeImage()!
    }

    func testSplitIntoANewFolder() throws {
        let source = try save(makePDF(pages: (1...11).map { "Page number \($0)" }), "report.pdf")
        let result = try output(.split, source)
        XCTAssertEqual(result.url.lastPathComponent, "report pages")
        XCTAssertEqual(result.fileCount, 11)
        XCTAssertEqual(try contents(result).first, "report page 01.pdf")
        XCTAssertEqual(try contents(result).last, "report page 11.pdf")
        let second = result.url.appendingPathComponent("report page 02.pdf")
        XCTAssertEqual(PDFDocument(url: second)?.pageCount, 1)
        XCTAssertEqual(try text(second).trimmingCharacters(in: .whitespacesAndNewlines), "Page number 2")
        // Again: a second folder, the first left alone.
        XCTAssertEqual(try output(.split, source).url.lastPathComponent, "report pages 2")
        XCTAssertEqual(try contents(result).count, 11)
    }

    func testExportPagesAsPictures() throws {
        let source = try save(makePDF(pages: ["one", "two"]), "deck.pdf")
        for (operation, name, type) in [(ConverterCore.Operation.toJPG, "jpg", "public.jpeg"), (.toPNG, "png", "public.png")] {
            let result = try output(operation, source)
            XCTAssertEqual(result.url.lastPathComponent, "deck \(name.uppercased())")
            XCTAssertEqual(try contents(result), ["deck page 1.\(name)", "deck page 2.\(name)"])
            let image = try XCTUnwrap(CGImageSourceCreateWithURL(result.url.appendingPathComponent("deck page 1.\(name)") as CFURL, nil))
            XCTAssertEqual(CGImageSourceGetType(image) as String?, type)
            let picture = try XCTUnwrap(CGImageSourceCreateImageAtIndex(image, 0, nil))
            XCTAssertEqual([picture.width, picture.height], [1111, 833])  // 400×300 points at 200 dpi.
        }
    }

    func testRotatedAndCroppedPageExportsUprightAndFull() throws {
        // Left half red, right half blue; turned a quarter clockwise, red must end up on top.
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 400, height: 200)
        let context = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, nil)!
        context.beginPDFPage(nil)
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 200, height: 200))
        context.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
        context.fill(CGRect(x: 200, y: 0, width: 200, height: 200))
        context.endPDFPage()
        context.closePDF()
        let document = try XCTUnwrap(PDFDocument(data: data as Data))
        document.page(at: 0)!.rotation = 90
        document.page(at: 0)!.setBounds(CGRect(x: 100, y: 0, width: 200, height: 200), for: .cropBox)
        let result = try output(.toPNG, save(XCTUnwrap(document.dataRepresentation()), "turned.pdf"))
        XCTAssertEqual(result.url.lastPathComponent, "turned.png")  // One page: no folder.
        let rep = try XCTUnwrap(NSBitmapImageRep(data: Data(contentsOf: result.url)))
        let top = try XCTUnwrap(rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh / 8))
        let bottom = try XCTUnwrap(rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh * 7 / 8))
        XCTAssertGreaterThan(top.redComponent, 0.9); XCTAssertLessThan(top.blueComponent, 0.2)
        XCTAssertGreaterThan(bottom.blueComponent, 0.9); XCTAssertLessThan(bottom.redComponent, 0.2)
    }

    func testExtractText() throws {
        let source = try save(makePDF(pages: ["Héllo there", "Second page"]), "a.pdf")
        let result = try output(.toText, source)
        XCTAssertEqual(result.url.lastPathComponent, "a.txt")
        XCTAssertEqual(try String(contentsOf: result.url, encoding: .utf8), "Héllo there\n\nSecond page\n")
        expectFailure(.noText, try save(makePDF(pages: [""], picture: grainyPicture(50)), "scan.pdf"), .toText)
    }

    func testCompressShrinksPicturesAndKeepsText() throws {
        let source = try save(makePDF(pages: ["Still real text"], picture: grainyPicture(1800)), "big.pdf")
        let result = try output(.compress, source)
        let before = try Data(contentsOf: source).count, after = try Data(contentsOf: result.url).count
        print("compress: \(before) -> \(after)")
        XCTAssertLessThan(after, before / 2)
        XCTAssertEqual(result.url.lastPathComponent, "big compressed.pdf")
        XCTAssertNotNil(result.note)
        XCTAssertTrue(try text(result.url).contains("Still real text"))
    }

    func testCompressKeepsSeeThroughPictures() throws {
        // A see-through green picture on a red page: around its circle the page must stay red.
        let side = 1200
        let art = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        for i in 0..<400 {
            art.setFillColor(red: 0, green: .random(in: 0.7...1), blue: 0, alpha: 1)
            art.fillEllipse(in: CGRect(x: 300 + i / 2, y: 300 + i / 2, width: 600 - i, height: 600 - i))
        }
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 300, height: 300)
        let context = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, nil)!
        context.beginPDFPage(nil)
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(box)
        context.draw(art.makeImage()!, in: box)
        context.draw(grainyPicture(900), in: CGRect(x: 0, y: 0, width: 60, height: 60))
        context.endPDFPage()
        context.closePDF()
        let result = try output(.toPNG, output(.compress, save(data as Data, "glass.pdf")).url)
        let rep = try XCTUnwrap(NSBitmapImageRep(data: Data(contentsOf: result.url)))
        let edge = try XCTUnwrap(rep.colorAt(x: rep.pixelsWide - 20, y: 20)), middle = try XCTUnwrap(rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh / 2))
        XCTAssertGreaterThan(edge.redComponent, 0.9); XCTAssertLessThan(edge.greenComponent, 0.2)
        XCTAssertGreaterThan(middle.greenComponent, 0.6); XCTAssertLessThan(middle.redComponent, 0.3)
    }

    func testCompressNeverSavesSomethingBigger() throws {
        let source = try save(makePDF(pages: ["Only text"]), "small.pdf")
        // Compress until it says that there is nothing left to gain.
        var file = source, rounds = 0
        while rounds < 4, let next = try? output(.compress, file) {
            XCTAssertLessThan(try Data(contentsOf: next.url).count, try Data(contentsOf: file).count)
            file = next.url
            rounds += 1
        }
        let before = try names
        expectFailure(.alreadySmall, file, .compress)
        XCTAssertEqual(try names, before)
    }

    func testMergeUsesNameOrderAndMixesPicturesWithPDFs() throws {
        let ten = try save(makePDF(pages: ["ten"]), "page 10.pdf")
        let two = try save(makePDF(pages: ["two-a", "two-b"]), "page 2.pdf")
        let bad = try write("junk", "page 3.pdf")
        let image = folder.appendingPathComponent("page 1.png")
        let destination = CGImageDestinationCreateWithURL(image as CFURL, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, grainyPicture(40), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        try Data("mine".utf8).write(to: folder.appendingPathComponent("Merged.pdf"))

        let results = run(.merge, [ten, bad, two, image])
        let merged = try results[0].outcome.get().url
        XCTAssertEqual(merged.lastPathComponent, "Merged 2.pdf")
        XCTAssertEqual(try String(contentsOf: folder.appendingPathComponent("Merged.pdf"), encoding: .utf8), "mine")
        let document = try XCTUnwrap(PDFDocument(url: merged))
        let pages = (0..<document.pageCount).map { document.page(at: $0)?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
        XCTAssertEqual(pages, ["", "two-a", "two-b", "ten"])
        XCTAssertEqual(results.count, 2)
        XCTAssertEqual(Feedback(.merge, files: 4, results: results).title, "Merged 3 of 4 files into Merged 2.pdf")

        let few = run(.merge, [bad, two])
        XCTAssertEqual(few.compactMap { try? $0.outcome.get() }, [])
        XCTAssertEqual(few.count, 2)
    }

    func testLockedAndDamagedPDFsFailForEveryTool() throws {
        let locked = try save(makePDF(pages: ["secret", "two"], password: "hunter"), "locked.pdf")
        let whole = makePDF(pages: (1...20).map { "Page \($0)" }, picture: grainyPicture(60))
        let cut = try save(whole.prefix(whole.count / 2), "cut.pdf")
        let junk = try write("not a pdf", "junk.pdf")
        let empty = try save(Data(), "empty.pdf")
        let before = try names
        for operation in [ConverterCore.Operation.compress, .split, .toJPG, .toPNG, .toText] {
            expectFailure(.passwordProtected, locked, operation)
            expectFailure(.damaged, cut, operation)
            expectFailure(.damaged, junk, operation)
            expectFailure(.empty, empty, operation)
        }
        expectFailure(.onlyOnePage, try save(makePDF(pages: ["one"]), "single.pdf"), .split)
        expectFailure(.alreadyPDF, folder.appendingPathComponent("single.pdf"))
        XCTAssertEqual(try names, (before + ["single.pdf"]).sorted())
    }

    func testFailedFolderIsCleanedUp() throws {
        XCTAssertThrowsError(try OutputFile.makeFolder(in: folder, baseName: "half") { save in
            try save(Data("x".utf8), "one", "txt")
            throw ConversionError.renderFailed
        })
        XCTAssertEqual(try names, [])
    }
}
