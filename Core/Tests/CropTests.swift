import XCTest
@testable import ConverterCore

final class CropTests: XCTestCase {
    private func same(_ a: CGRect, _ b: CGRect, _ accuracy: Double = 0.001, line: UInt = #line) {
        for (x, y) in [(a.minX, b.minX), (a.minY, b.minY), (a.width, b.width), (a.height, b.height)] { XCTAssertEqual(x, y, accuracy: accuracy, "\(a) and \(b)", line: line) }
    }

    func testAnswers() throws {
        let good = PictureCrop(turn: 90, angle: -2, rect: CGRect(x: 0.2, y: 0.2, width: 0.5, height: 0.5))
        XCTAssertEqual(try Job(answer: .crop(good)).crop(), good)
        for wrong in [nil, PictureCrop(turn: 45), PictureCrop(angle: 46), PictureCrop(angle: .nan), PictureCrop(rect: .zero), PictureCrop(rect: CGRect(x: 0, y: 0, width: Double.infinity, height: 1))] {
            XCTAssertThrowsError(try Job(crop: wrong).crop()) { XCTAssertEqual($0 as? ConversionError, .noCrop) }
        }
    }

    func testSizes() {
        let size = CGSize(width: 400, height: 300)
        XCTAssertTrue(PictureCrop().changesNothing(in: size))
        XCTAssertFalse(PictureCrop(turn: 180).changesNothing(in: size))
        XCTAssertFalse(PictureCrop(rect: CGRect(x: 0, y: 0, width: 0.99, height: 1)).changesNothing(in: size))
        XCTAssertTrue(PictureCrop(turn: 90).pixels(of: size) == (300, 400))
        same(PictureCrop(turn: 270, rect: CGRect(x: 0.1, y: 0.5, width: 0.5, height: 0.25)).frame(in: size), CGRect(x: 30, y: 200, width: 150, height: 100))
        XCTAssertNil(PictureCrop().problem(in: size))
        XCTAssertNotNil(PictureCrop(rect: CGRect(x: 0.5, y: 0, width: 0.6, height: 1)).problem(in: size))
        XCTAssertNotNil(PictureCrop(angle: 5).problem(in: size), "the corners would be empty")
    }

    func testStaysInside() {
        for angle in stride(from: -45.0, through: 45, by: 7.5) {
            let picture = CropGeometry(size: CGSize(width: 400, height: 300), angle: angle)
            for shape in [nil, 1, 0.8, 16.0 / 9, 9.0 / 16] as [Double?] {
                let largest = picture.largest(shape: shape)
                XCTAssertTrue(picture.contains(largest))
                XCTAssertEqual(largest.width / largest.height, shape ?? 4.0 / 3, accuracy: 0.0001)
                XCTAssertFalse(picture.contains(largest.insetBy(dx: -1, dy: -1)), "it could be larger")
                XCTAssertEqual(largest.midX, 200, accuracy: 0.001)
            }
            for corner in [CGPoint(x: -900, y: -900), CGPoint(x: 900, y: 50), CGPoint(x: 200, y: 900)] {
                let moved = picture.placed(CGRect(origin: corner, size: CGSize(width: 60, height: 40)))
                XCTAssertTrue(picture.contains(moved))
                XCTAssertEqual(moved.width, 60, accuracy: 0.001, "there is room, so it keeps its size")
                for shape in [nil, 1.5] as [Double?] {
                    let drag = picture.dragged(from: CGPoint(x: 200, y: 150), to: corner, shape: shape, smallest: 20)
                    XCTAssertTrue(picture.contains(drag), "\(angle) \(corner)")
                    XCTAssertGreaterThanOrEqual(min(drag.width, drag.height), 19.999)
                    if let shape { XCTAssertEqual(drag.width / drag.height, shape, accuracy: 0.001) }
                }
            }
        }
    }

    func testDragging() {
        let picture = CropGeometry(size: CGSize(width: 400, height: 300), angle: 0), corner = CGPoint(x: 100, y: 100)
        same(picture.dragged(from: corner, to: CGPoint(x: 250, y: 160), shape: nil, smallest: 20), CGRect(x: 100, y: 100, width: 150, height: 60))
        same(picture.dragged(from: corner, to: CGPoint(x: 900, y: 160), shape: nil, smallest: 20), CGRect(x: 100, y: 100, width: 300, height: 60))
        same(picture.dragged(from: corner, to: CGPoint(x: 40, y: 99), shape: nil, smallest: 20), CGRect(x: 40, y: 80, width: 60, height: 20))
        same(picture.dragged(from: corner, to: CGPoint(x: 900, y: 900), shape: 1, smallest: 20), CGRect(x: 100, y: 100, width: 200, height: 200), 0.01)
        for shape in [nil, 1, 3] as [Double?] {
            for angle in [0.0, 20] {
                let picture = CropGeometry(size: CGSize(width: 400, height: 300), angle: angle), edge = picture.largest(shape: shape)
                let outwards = picture.dragged(from: CGPoint(x: edge.maxX, y: edge.maxY), to: CGPoint(x: 900, y: 900), shape: shape, smallest: 20)
                XCTAssertGreaterThanOrEqual(min(outwards.width, outwards.height), 19.99, "never empty, also at the edge")
                XCTAssertTrue(picture.contains(outwards))
            }
        }
        same(picture.placed(CGRect(x: 380, y: -20, width: 60, height: 40)), CGRect(x: 340, y: 0, width: 60, height: 40))
    }
}
