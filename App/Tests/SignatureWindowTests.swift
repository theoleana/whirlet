import AppKit
import ConverterCore
import ConverterRegistry
import PDFKit
import TestKit
import XCTest
@testable import FileConverter

/// Uses made-up signatures and a store in a temporary folder.
final class SignatureWindowTests: ConverterTestCase {
    static let scribble = SignatureInk.Stroke(points: (0..<40).map { CGPoint(x: 60 + Double($0) * 6, y: 80 + 40 * sin(Double($0) / 2)) })
    private var answers: [Signature?] = []
    private var store: SignatureStore { SignatureStore(folder: folder.appendingPathComponent("Support/App")) }

    private func opened(pages: Int = 2) throws -> SignatureWindow {
        _ = NSApplication.shared
        answers = []
        let request = InputRequest.signature(on: try save(makePDF(pages: (1...pages).map(String.init)), "a.pdf"))
        let window = SignatureWindow(request, request.signature!, store: store) { [weak self] _, answer in
            if case .signature(let signature) = answer { self?.answers.append(signature) } else { self?.answers.append(nil) }
        }
        wait { window.isUsable }
        window.window.layoutIfNeeded()
        return window
    }

    private func wait(line: UInt = #line, until done: () -> Bool) {
        let limit = Date().addingTimeInterval(10)
        while !done(), Date() < limit { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertTrue(done(), line: line)
    }

    private func mouse(_ window: SignatureWindow, _ points: [CGPoint]) {
        func event(_ type: NSEvent.EventType, _ point: CGPoint) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: window.canvas.convert(point, to: nil), modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        window.canvas.mouseDown(with: event(.leftMouseDown, points[0]))
        for point in points.dropFirst() { window.canvas.mouseDragged(with: event(.leftMouseDragged, point)) }
        window.canvas.mouseUp(with: event(.leftMouseUp, points.last!))
    }

    private func checkShape(_ window: SignatureWindow, line: UInt = #line) throws {
        let picture = try XCTUnwrap(window.picture.flatMap { NSBitmapImageRep(data: $0) })
        for area in window.canvas.list.areas {
            let shown = window.canvas.frame(of: area)
            XCTAssertEqual(shown.width / shown.height, CGFloat(picture.pixelsWide) / CGFloat(picture.pixelsHigh), accuracy: 0.02, line: line)
        }
        XCTAssertNil(PageArea.problem(window.canvas.list.areas), line: line)
    }

    func testDrawingAndPlacing() throws {
        let one = try opened(), canvas = one.canvas, page = canvas.frames[0]
        XCTAssertFalse(one.pad.isHidden)
        XCTAssertFalse(one.pad.use.isEnabled)
        XCTAssertFalse(one.buttons[.add]!.isEnabled)
        one.pad.paper.strokes = [Self.scribble]
        one.pad.use.performClick(nil)
        XCTAssertTrue(one.pad.isHidden)
        XCTAssertFalse(one.action.isEnabled, "not placed yet")
        let picture = try XCTUnwrap(one.picture.flatMap { NSBitmapImageRep(data: $0) })
        XCTAssertGreaterThanOrEqual(picture.pixelsWide, 1000)
        XCTAssertEqual(picture.colorAt(x: 0, y: picture.pixelsHigh / 2)?.alphaComponent ?? 1, 0, accuracy: 0.01)

        let corner = CGPoint(x: page.maxX - 3, y: page.maxY - 3)
        mouse(one, [corner])
        XCTAssertEqual(canvas.list.marks.count, 1)
        try checkShape(one)
        XCTAssertEqual(canvas.frame(of: canvas.list.areas[0]).maxX, page.maxX, accuracy: 0.5, "kept on the page")
        let placed = canvas.frame(of: canvas.list.areas[0])
        mouse(one, [CGPoint(x: placed.midX, y: placed.midY), CGPoint(x: page.midX, y: page.midY)])
        let moved = canvas.frame(of: canvas.list.areas[0])
        XCTAssertEqual(moved.midX, page.midX, accuracy: 0.5)
        mouse(one, [CGPoint(x: moved.maxX, y: moved.maxY), CGPoint(x: moved.maxX + 60, y: moved.maxY)])
        XCTAssertEqual(canvas.frame(of: canvas.list.areas[0]).width, moved.width + 60, accuracy: 1)
        try checkShape(one)
        one.perform(.undo)
        XCTAssertEqual(canvas.frame(of: canvas.list.areas[0]).width, moved.width, accuracy: 0.5)

        // Another signature keeps the place, but not the old shape.
        one.replace.performClick(nil)
        XCTAssertFalse(one.action.isEnabled)
        one.pad.paper.strokes = [.init(points: [CGPoint(x: 10, y: 10), CGPoint(x: 60, y: 90)])]
        one.pad.use.performClick(nil)
        try checkShape(one)
        one.action.performClick(nil)
        XCTAssertEqual(answers.count, 1)
        XCTAssertNil(answers[0]?.problem(pageCount: 2))
        XCTAssertFalse(store.isThere, "remembered only if asked")
    }

    func testRemembering() throws {
        let one = try opened()
        XCTAssertEqual(one.remember.state, .off)
        XCTAssertTrue(one.forget.isHidden)
        one.pad.paper.strokes = [Self.scribble]
        one.pad.use.performClick(nil)
        one.perform(.add)
        one.remember.performClick(nil)
        one.window.close()
        XCTAssertFalse(store.isThere, "Cancel remembers nothing")

        let two = try opened()
        two.pad.paper.strokes = [Self.scribble]
        two.pad.use.performClick(nil)
        two.perform(.add)
        two.remember.performClick(nil)
        two.action.performClick(nil)
        let kept = try XCTUnwrap(store.picture)
        XCTAssertEqual(answers.first??.picture, kept)
        func permissions(_ path: String) throws -> Int { try XCTUnwrap(FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int) }
        XCTAssertEqual(try permissions(store.folder.path), 0o700)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: store.folder.path), ["signature.png"])
        XCTAssertEqual(try permissions(store.folder.appendingPathComponent("signature.png").path), 0o600)

        let three = try opened()
        XCTAssertTrue(three.pad.isHidden, "it is there already")
        XCTAssertEqual(three.picture, kept)
        XCTAssertTrue(three.remember.isHidden)
        three.forget.performClick(nil)
        XCTAssertFalse(store.isThere)
        XCTAssertFalse(three.remember.isHidden)
        XCTAssertEqual(three.remember.state, .off)
        three.window.close()
    }

    func testSettings() throws {
        let suite = "FileConverterTests.\(UUID().uuidString)", defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = SettingsModel(catalog: Catalog([]), settings: AppSettings(defaults), login: LoginItem(defaults: defaults, isAllowed: false), signatures: store)
        XCTAssertFalse(model.hasSignature)
        model.saveSignature(Data([1]))
        XCTAssertTrue(model.hasSignature)
        XCTAssertNil(store.picture, "damaged counts as none")
        model.deleteSignature()
        XCTAssertFalse(model.hasSignature)
    }

    func testPhoto() throws {
        // Ink on paper with a shadow across it.
        let context = CGContext(data: nil, width: 1600, height: 900, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        let shades = [CGColor(gray: 0.95, alpha: 1), CGColor(gray: 0.55, alpha: 1)] as CFArray
        context.drawLinearGradient(CGGradient(colorsSpace: nil, colors: shades, locations: nil)!, start: .zero, end: CGPoint(x: 1600, y: 900), options: [])
        func file(_ name: String) throws -> URL { try save(NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .jpeg, properties: [.compressionFactor: 0.8])!, name) }
        XCTAssertThrowsError(try SignatureInk.picture(fromPhoto: file("empty.jpg"))) { XCTAssertEqual($0 as? ConversionError, .noSignatureInPhoto) }
        context.setStrokeColor(CGColor(srgbRed: 0.1, green: 0.1, blue: 0.35, alpha: 1))
        context.setLineWidth(12)
        context.setLineJoin(.round)
        context.addLines(between: (0...20).map { CGPoint(x: 300 + $0 * 50, y: $0 % 2 == 0 ? 300 : 600) })
        context.strokePath()
        let picture = try XCTUnwrap(NSBitmapImageRep(data: SignatureInk.picture(fromPhoto: file("photo.jpg"))))
        XCTAssertEqual(CGFloat(picture.pixelsWide), 1020, accuracy: 40)
        XCTAssertEqual(CGFloat(picture.pixelsHigh), 320, accuracy: 40)
        var clear = 0, solid = 0
        for y in stride(from: 0, to: picture.pixelsHigh, by: 5) { for x in stride(from: 0, to: picture.pixelsWide, by: 5) {
            let alpha = picture.colorAt(x: x, y: y)!.alphaComponent
            if alpha < 0.05 { clear += 1 } else if alpha > 0.9 { solid += 1 }
        } }
        XCTAssertGreaterThan(Double(clear) / Double(clear + solid), 0.7, "the paper is gone, also in the shadow")
        XCTAssertGreaterThan(solid, 500)
        XCTAssertThrowsError(try SignatureInk.picture(fromPhoto: write("no", "junk.jpg")))

        let one = try opened()
        one.pad.pickPhoto = { self.folder.appendingPathComponent("photo.jpg") }
        one.pad.photo.performClick(nil)
        wait { one.picture != nil }
        one.window.close()
        XCTAssertEqual(answers, [nil])
    }

    func testItNeverShowsUpInText() throws {
        let signature = try makeSignature(on: save(makePDF(pages: ["a"]), "b.pdf"))
        XCTAssertNil(signature.problem(pageCount: 1))
        XCTAssertEqual(try Job(answer: .signature(signature)).signature(), signature)
        XCTAssertThrowsError(try Job(signature: Signature(picture: signature.picture, places: [])).signature())
        XCTAssertThrowsError(try Job(signature: Signature(picture: Data(), places: signature.places)).signature())
        var dumped = ""
        dump(signature, to: &dumped)
        XCTAssertEqual(["\(signature)", String(reflecting: signature)], ["Signature", "Signature"])
        XCTAssertFalse(dumped.contains("bytes"), dumped)
    }
}
