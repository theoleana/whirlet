import AppKit
import ConverterCore
import ConverterRegistry
import TestKit
import XCTest
@testable import FileConverter

/// The windows are never put in front, and the clicks and keys go straight to them.
final class CropWindowTests: ConverterTestCase {
    private var answers: [PictureCrop?] = []
    private let looked = Looked()

    /// Which moments the window asked for, from its background queue.
    private final class Looked: @unchecked Sendable {
        private let lock = NSLock()
        private var list: [Double] = []
        var times: [Double] { lock.withLock { list } }
        func add(_ time: Double) { lock.withLock { list.append(time) } }
    }

    private func opened(_ size: CGSize = CGSize(width: 1200, height: 800), length: Double? = nil, slow: Bool = false) throws -> CropWindow {
        _ = NSApplication.shared
        answers = []
        let image = grainyPicture(60), looked = looked
        let request = InputRequest.crop(of: try save(Data([1]), "a.jpg"), hint: "Your original stays as it is.", size: size, length: length) { time, _ in
            looked.add(time)
            if slow { Thread.sleep(forTimeInterval: 0.05) }
            return image
        }
        let window = CropWindow(request, request.crop!) { [weak self] _, answer in
            if case .crop(let crop) = answer { self?.answers.append(crop) } else { self?.answers.append(nil) }
        }
        XCTAssertFalse(window.action.isEnabled)
        wait { window.canvas.picture != nil }
        window.window.layoutIfNeeded()
        return window
    }

    private func wait(line: UInt = #line, until done: () -> Bool) {
        let limit = Date().addingTimeInterval(10)
        while !done(), Date() < limit { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertTrue(done(), line: line)
    }

    private func mouse(_ window: CropWindow, _ points: [CGPoint]) {
        func event(_ type: NSEvent.EventType, _ point: CGPoint) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: window.canvas.convert(point, to: nil), modifierFlags: [], timestamp: 0, windowNumber: window.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        window.canvas.mouseDown(with: event(.leftMouseDown, points[0]))
        for point in points.dropFirst() { window.canvas.mouseDragged(with: event(.leftMouseDragged, point)) }
        window.canvas.mouseUp(with: event(.leftMouseUp, points.last!))
    }

    private func key(_ code: Int, _ flags: NSEvent.ModifierFlags = [], _ view: NSView) {
        let text = String(UnicodeScalar(code)!)
        view.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: 0)!)
    }

    private func same(_ a: CGRect, _ b: CGRect, _ accuracy: Double = 1.5, line: UInt = #line) {
        for (x, y) in [(a.minX, b.minX), (a.minY, b.minY), (a.width, b.width), (a.height, b.height)] { XCTAssertEqual(x, y, accuracy: accuracy, "\(a) and \(b)", line: line) }
    }

    func testDragging() throws {
        let one = try opened(), canvas = one.canvas
        XCTAssertFalse(one.action.isEnabled, "nothing to crop yet")
        XCTAssertEqual(one.status.stringValue, "1200 × 800")
        func at(_ x: Double, _ y: Double) -> CGPoint { canvas.shown(CGPoint(x: x, y: y)) }
        XCTAssertTrue(canvas.bounds.contains(canvas.shown(canvas.model.frame)))
        mouse(one, [at(1200, 800), at(1000, 600)])  // A corner.
        same(canvas.model.frame, CGRect(x: 0, y: 0, width: 1000, height: 600))
        mouse(one, [at(500, 300), at(560, 340), at(600, 400)])  // The frame itself.
        same(canvas.model.frame, CGRect(x: 100, y: 100, width: 1000, height: 600))
        mouse(one, [at(100, 400), at(300, 700)])  // One side: the other direction doesn't count.
        same(canvas.model.frame, CGRect(x: 300, y: 100, width: 800, height: 600))
        mouse(one, [at(700, 700), at(700, 2000)])  // Beyond the picture.
        same(canvas.model.frame, CGRect(x: 300, y: 100, width: 800, height: 700))
        mouse(one, [at(700, 300), at(-3000, 300)])
        same(canvas.model.frame, CGRect(x: 0, y: 100, width: 800, height: 700))
        XCTAssertTrue(one.action.isEnabled)
        for _ in 0..<4 { one.perform(.undo) }
        same(canvas.model.frame, CGRect(x: 0, y: 0, width: 1000, height: 600))
        one.perform(.undo)
        XCTAssertTrue(canvas.model.isUnchanged)
        XCTAssertFalse(one.isAvailable(.undo))
        // The whole picture can't move, so dragging in it draws a new frame. A click does nothing.
        mouse(one, [at(400, 300), at(401, 300)])
        XCTAssertTrue(canvas.model.isUnchanged)
        XCTAssertFalse(one.isAvailable(.undo))
        XCTAssertTrue(one.isAvailable(.redo), "a click must not lose what can be redone")
        mouse(one, [at(700, 500), at(400, 300)])
        same(canvas.model.frame, CGRect(x: 400, y: 300, width: 300, height: 200))
        one.action.performClick(nil)
        XCTAssertEqual(answers.count, 1)
        same(try XCTUnwrap(answers[0]).frame(in: CGSize(width: 1200, height: 800)), CGRect(x: 400, y: 300, width: 300, height: 200))
        one.window.close()
        XCTAssertEqual(answers.count, 1, "answered only once")
    }

    func testTurningAndShapes() throws {
        let one = try opened(), model = { one.canvas.model }
        one.perform(.right)
        XCTAssertEqual(model().crop, PictureCrop(turn: 90))
        XCTAssertEqual(one.status.stringValue, "800 × 1200")
        XCTAssertTrue(one.action.isEnabled, "turning alone is a change")
        for _ in 0..<3 { one.perform(.right) }
        XCTAssertTrue(model().isUnchanged)
        one.perform(.left)
        XCTAssertEqual(model().crop.turn, 270)
        one.perform(.right)

        // The frame goes along with the picture.
        one.canvas.model.setFrame(CGRect(x: 0, y: 0, width: 600, height: 200))
        one.perform(.right)
        same(model().frame, CGRect(x: 600, y: 0, width: 200, height: 600), 0.01)
        one.perform(.left)
        same(model().frame, CGRect(x: 0, y: 0, width: 600, height: 200), 0.01)

        XCTAssertEqual(one.shapes.choices().items.map(\.title), ["Any shape", "Same as original", "Square", "Portrait 4:5", "Wide 16:9", "Tall 9:16"])
        for shape in CropShape.allCases {
            one.shapes.onPick(shape)
            XCTAssertEqual(one.shapes.title, shape.rawValue)
            for angle in [0.0, 12, -45] {
                one.ruler.onTurn(angle, false)
                for command in [CropWindow.Command.right, .left] {
                    one.perform(command)
                    let frame = model().frame
                    if let ratio = shape.ratio(model().size) { XCTAssertEqual(frame.width / frame.height, ratio, accuracy: 0.01, "\(shape)") }
                    XCTAssertTrue(model().geometry.contains(frame))
                    XCTAssertNil(model().crop.problem(in: CGSize(width: 1200, height: 800)))
                }
            }
            one.ruler.onTurn(0, false)
        }
        // Corners keep the shape, and sides can't be pulled.
        one.shapes.onPick(.square)
        let old = one.canvas.shown(model().frame)
        mouse(one, [CGPoint(x: old.maxX, y: old.maxY), CGPoint(x: old.maxX - 80, y: old.maxY - 30)])
        XCTAssertEqual(model().frame.width, model().frame.height, accuracy: 0.01)
        XCTAssertLessThan(model().frame.width, 790)
    }

    func testRuler() throws {
        let one = try opened(), ruler = one.ruler
        func pull(_ xs: [CGFloat], clicks: Int = 1) {
            func event(_ type: NSEvent.EventType, _ x: CGFloat) -> NSEvent {
                NSEvent.mouseEvent(with: type, location: ruler.convert(CGPoint(x: x, y: 20), to: nil), modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
            }
            ruler.mouseDown(with: event(.leftMouseDown, xs[0]))
            xs.dropFirst().forEach { ruler.mouseDragged(with: event(.leftMouseDragged, $0)) }
            ruler.mouseUp(with: event(.leftMouseUp, xs.last!))
        }
        pull([300, 310, 335])
        XCTAssertEqual(one.canvas.model.state.angle, -3.5)
        let small = one.canvas.model.frame
        XCTAssertLessThan(small.width, 1200, "no empty corners")
        XCTAssertTrue(one.action.isEnabled)
        pull([300, 266])
        XCTAssertEqual(one.canvas.model.state.angle, 0, "0 is easy to hit")
        XCTAssertTrue(one.canvas.model.isUnchanged, "all of the picture is back")
        one.perform(.undo)
        XCTAssertEqual(ruler.angle, -3.5, "one pull is one step")
        one.perform(.undo)
        XCTAssertEqual(ruler.angle, 0)
        pull([300, -9000])
        XCTAssertEqual(ruler.angle, 45)
        pull([300], clicks: 2)
        XCTAssertEqual(ruler.angle, 0)
        key(NSRightArrowFunctionKey, [], ruler)
        XCTAssertEqual(one.canvas.model.state.angle, 0.1, accuracy: 0.0001)
        XCTAssertTrue(ruler.accessibilityPerformDecrement())
        XCTAssertEqual(one.canvas.model.state.angle, -0.9, accuracy: 0.0001)
        XCTAssertEqual([0, -2, 1.5, -0.04].map(AngleRuler.words), ["0°", "−2°", "1.5°", "0°"])
    }

    func testKeys() throws {
        let one = try opened(), canvas = one.canvas
        canvas.model.setFrame(CGRect(x: 100, y: 100, width: 400, height: 300))
        key(NSRightArrowFunctionKey, .shift, canvas)
        XCTAssertGreaterThan(canvas.model.frame.minX, 105)
        XCTAssertEqual(canvas.model.frame.width, 400, accuracy: 0.01)
        key(NSDownArrowFunctionKey, .option, canvas)
        XCTAssertGreaterThan(canvas.model.frame.height, 300.5)
        XCTAssertEqual(canvas.model.frame.minY, 100, accuracy: 0.01)
        func command(_ letter: String, _ flags: NSEvent.ModifierFlags = .command) {
            XCTAssertTrue(one.window.performKeyEquivalent(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil, characters: letter, charactersIgnoringModifiers: letter, isARepeat: false, keyCode: 0)!))
        }
        command("r")
        XCTAssertEqual(canvas.model.state.turn, 90)
        command("z")
        XCTAssertEqual(canvas.model.state.turn, 0)
        command("Z", [.command, .shift])
        XCTAssertEqual(canvas.model.state.turn, 90)
        command("w")
        XCTAssertEqual(answers, [nil])
    }

    func testVideo() throws {
        let one = try opened(length: 18.4, slow: true)
        XCTAssertEqual(one.time.stringValue, "0:00 of 0:18")
        XCTAssertNotNil(one.moment.window)
        for time in stride(from: 0.5, through: 9, by: 0.5) {
            one.moment.doubleValue = time
            one.momentChosen()
        }
        XCTAssertEqual(one.time.stringValue, "0:09 of 0:18")
        wait { self.looked.times.last == 9 }
        XCTAssertLessThanOrEqual(looked.times.count, 4, "only the latest place counts")
        XCTAssertNil(try opened().moment.window, "a photo has no moments")
    }

    func testChangedAndUnreadable() throws {
        let one = try opened()
        one.perform(.right)
        try Data([1, 2, 3]).write(to: folder.appendingPathComponent("a.jpg"))
        one.action.performClick(nil)
        XCTAssertEqual(answers.count, 0)
        XCTAssertEqual(one.problem.stringValue, "The photo was changed meanwhile. Cancel, and drop it again.")
        XCTAssertFalse(one.action.isEnabled)

        let request = InputRequest.crop(of: folder.appendingPathComponent("a.jpg"), size: CGSize(width: 10, height: 10)) { _, _ in throw ConversionError.damaged }
        let bad = CropWindow(request, request.crop!) { _, _ in }
        wait { !bad.problem.stringValue.isEmpty }
        XCTAssertEqual(bad.problem.stringValue, "This photo can't be opened any more.")
        XCTAssertFalse(CropWindow.Command.allCases.contains(where: bad.isAvailable))
    }

    /// Very long and very small pictures.
    func testOddPictures() throws {
        for size in [CGSize(width: 1, height: 1), CGSize(width: 20_000, height: 10), CGSize(width: 3, height: 9000)] {
            let one = try opened(size), canvas = one.canvas, frame = canvas.shown(canvas.model.frame)
            mouse(one, [CGPoint(x: frame.maxX, y: frame.maxY), CGPoint(x: frame.midX, y: frame.midY), CGPoint(x: -50, y: -50)])
            one.ruler.onTurn(30, false)
            one.perform(.right)
            XCTAssertNil(canvas.model.crop.problem(in: size), "\(size)")
            let picture = canvas.bitmapImageRepForCachingDisplay(in: canvas.bounds)!
            canvas.cacheDisplay(in: canvas.bounds, to: picture)
        }
    }

    /// From the drop to the saved copy, with the real converter.
    func testWithTheRealConverter() throws {
        let file = try save(try XCTUnwrap(NSBitmapImageRep(cgImage: grainyPicture(300)).representation(using: .png, properties: [:])), "real.png")
        let catalog = Catalog(ConverterRegistry.allConverters), option = try XCTUnwrap(catalog.options(for: [file]).first { $0.id == "crop" })
        let request = try XCTUnwrap(catalog.input(for: option, files: [file]))
        var job: Job?
        let one = CropWindow(request, try XCTUnwrap(request.crop)) { _, answer in job = answer.map(Job.init) }
        wait { one.canvas.picture != nil }
        one.shapes.onPick(.portrait)
        one.perform(.right)
        XCTAssertEqual(one.status.stringValue, "240 × 300")
        one.action.performClick(nil)
        let result = try catalog.run(option, on: [file], job: try XCTUnwrap(job))[0].outcome.get()
        XCTAssertEqual(result.url.lastPathComponent, "real cropped.png")
        let made = try XCTUnwrap(NSBitmapImageRep(data: Data(contentsOf: result.url)))
        XCTAssertEqual([made.pixelsWide, made.pixelsHigh], [240, 300])
    }

    /// The window shows what the result will be: the same corner of the picture is in the frame's corner.
    func testTheWindowShowsTheResult() throws {
        let one = try opened(CGSize(width: 400, height: 200)), side = 200
        let context = CGContext(data: nil, width: side * 2, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        for (i, c) in [(1.0, 0.0, 0.0), (0, 1, 0), (0, 0, 1), (1, 1, 0)].enumerated() {  // Red, green, then blue, yellow below.
            context.setFillColor(CGColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: 1))
            context.fill(CGRect(x: i % 2 * side, y: i < 2 ? side / 2 : 0, width: side, height: side / 2))
        }
        one.canvas.picture = context.makeImage()
        one.perform(.right)
        one.ruler.onTurn(10, false)
        let canvas = one.canvas, image = canvas.bitmapImageRepForCachingDisplay(in: canvas.bounds)!, frame = canvas.shown(canvas.model.frame)
        canvas.cacheDisplay(in: canvas.bounds, to: image)
        let zoom = CGFloat(image.pixelsWide) / canvas.bounds.width
        let letters = [(frame.minX + 12, frame.minY + 12), (frame.maxX - 12, frame.minY + 12), (frame.minX + 12, frame.maxY - 12), (frame.maxX - 12, frame.maxY - 12)].map { x, y -> String in
            let c = image.colorAt(x: Int(x * zoom), y: Int(y * zoom))!.usingColorSpace(.sRGB)!
            return [(c.redComponent, "r"), (c.greenComponent, "g"), (c.blueComponent, "b")].filter { $0.0 > 0.6 }.map(\.1).joined()
        }
        XCTAssertEqual(letters, ["b", "r", "rg", "g"], "as in the converter's own test for a turn to the right")
    }
}
