import AppKit
import ConverterCore
import ConverterRegistry
import XCTest
@testable import FileConverter

/// Nothing here opens macOS's own list or sends anything: a stand-in answers.
final class SharingTests: XCTestCase {
    private final class FakeSheet: ShareSheet {
        var asked: [[URL]] = [], done: ((Bool) -> Void)?
        func show(_ files: [URL], from view: NSView, then done: @escaping (Bool) -> Void) {
            asked.append(files)
            self.done = done
        }
    }

    private let sheet = FakeSheet()
    private var folder: URL!
    private var panel: MessagePanel!

    override func setUpWithError() throws {
        _ = NSApplication.shared
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("SharingTests \(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        panel = MessagePanel()
    }

    override func tearDown() {
        panel.orderOut(nil)
        try? FileManager.default.removeItem(at: folder)
    }

    private func file(_ name: String) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try Data("x".utf8).write(to: url)
        return url
    }

    private func show(_ files: [URL], suggested: Bool = false, for seconds: TimeInterval? = 0.1) {
        panel.show(Feedback(title: "Saved a.pdf"), symbol: "checkmark.circle.fill", near: NSPoint(x: -9000, y: -9000), for: seconds, share: ShareOffer(files: files, isSuggested: suggested, sheet: sheet))
    }

    func testSharing() throws {
        let files = try [file("a.pdf"), file("b.pdf")]
        for isChosen in [true, false] {
            show(files)
            XCTAssertEqual(panel.shareButton?.accessibilityLabel(), "Share 2 items")
            panel.shareButton?.performClick(nil)
            panel.shareButton?.performClick(nil)
            XCTAssertTrue(panel.isStaying, "while the list is open")
            XCTAssertTrue(panel.isVisible)
            sheet.done?(isChosen)
            XCTAssertFalse(panel.isVisible)
        }
        XCTAssertEqual(sheet.asked, [files, files], "once each time")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted(), ["a.pdf", "b.pdf"], "no copies")
    }

    func testOnlyWhatIsStillThere() throws {
        let a = try file("a.pdf"), b = try file("b.pdf")
        try FileManager.default.removeItem(at: a)
        show([a, b])
        panel.sharePressed()
        XCTAssertEqual(sheet.asked, [[b]])
        sheet.done?(false)
        try FileManager.default.removeItem(at: b)
        show([a, b])
        panel.sharePressed()
        XCTAssertEqual(sheet.asked.count, 1)
        XCTAssertNil(panel.shareButton, "it says so instead")
        XCTAssertTrue(panel.isVisible)
    }

    func testALateAnswerDoesNotCloseTheNextMessage() throws {
        show([try file("a.pdf")])
        panel.sharePressed()
        let late = sheet.done
        show([try file("b.pdf")])
        late?(false)
        XCTAssertTrue(panel.isVisible)
        XCTAssertFalse(panel.isStaying, "it goes by itself")
    }

    private static let longest = ["12 comments", "tracked changes, with the old wording", "hidden text", "3 slides with speaker notes", "2 hidden slides", "4 hidden sheets", "hidden rows or columns", "a pivot table's full data", "connections to other data",
                                  "6 cropped pictures, with the parts cut off", "2 embedded files", "5 links to files on a computer", "3 pictures I couldn't check", "a removed name in the text", "a removed name in the file's own name"]

    private func find<T: NSView>(_ type: T.Type, in view: NSView?) -> [T] { (view?.subviews ?? []).flatMap { [$0 as? T].compactMap { $0 } + find(type, in: $0) } }

    func testWhatIsStillInsideStaysAndIsWhole() throws {
        for count in [1, 30] {
            let files = try (0..<count).map { try file("A rather long name for a report \($0) clean.docx") }
            let results = files.map { ConversionResult(source: $0, outcome: .success(Output(url: $0, note: "Removed: names", stillInside: Self.longest))) }
            let feedback = Feedback(.text, files: count, results: results)
            XCTAssertEqual(feedback.warnings.count, count, "none is left out")
            XCTAssertTrue(feedback.warnings.allSatisfy { warning in Self.longest.allSatisfy(warning.contains) })
            panel.show(feedback, symbol: "checkmark.circle.fill", near: NSPoint(x: -9000, y: -9000), for: nil, share: ShareOffer(files: files, isSuggested: true, sheet: sheet))
            let box = try XCTUnwrap(find(WarningBox.self, in: panel.contentView).first)
            XCTAssertGreaterThanOrEqual(box.label.frame.height, box.height(box.label.frame.width))
            XCTAssertTrue(box.scroll.contentSize.height >= box.label.frame.height || box.scroll.hasVerticalScroller)
            XCTAssertLessThan(panel.frame.height, 500)
            XCTAssertTrue(try XCTUnwrap(box.label.accessibilityLabel()).hasPrefix("Warning. "))
            panel.shareButton?.performClick(nil)
            sheet.done?(true)
            XCTAssertTrue(panel.isVisible, "it still has to be read")
            XCTAssertTrue(panel.isStaying)
            find(NSButton.self, in: panel.contentView).first { $0.title == "Close" }?.performClick(nil)
            XCTAssertFalse(panel.isVisible)
        }
    }

    func testNoLocationKeepsItsSettings() {
        let catalog = Catalog(ConverterRegistry.allConverters), photo = URL(fileURLWithPath: "/a.jpg")
        XCTAssertEqual(catalog.options(for: [photo]).first { $0.id == "no-location" }?.group, .privacy)
        let suite = "SharingTests.\(UUID().uuidString)", defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        // As it was in 1.4. Everything is remembered by id, so the group doesn't matter.
        let before = WheelOption(id: "no-location", title: "No location", symbol: "location.slash", order: 240, group: .tools)
        let settings = AppSettings(defaults)
        settings.hidden.set(before, for: .photo, hidden: true)
        XCTAssertFalse(catalog.options(for: [photo], hiding: AppSettings(defaults).hidden).contains { $0.id == "no-location" })
    }

    func testItCanBeClosedAndGoesByItself() throws {
        panel.pointer = { NSPoint(x: 9000, y: 9000) }
        panel.show(Feedback(title: "Undone"), symbol: "checkmark", near: NSPoint(x: -9000, y: -9000), for: 60)
        let close = try XCTUnwrap(find(NSButton.self, in: panel.contentView).first { $0.title == "Close" })
        XCTAssertTrue(close.acceptsFirstMouse(for: nil), "one click must do, as the app isn't active")
        close.performClick(nil)
        XCTAssertFalse(panel.isVisible)
        panel.show(Feedback(title: "Undone"), symbol: "checkmark", near: NSPoint(x: -9000, y: -9000), for: 0.05)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertFalse(panel.isVisible)
    }

    func testThePointerKeepsItOpenOnlyOnPurpose() throws {
        let files = [try file("a.pdf")]
        panel.pointer = { [unowned self] in NSPoint(x: panel.frame.midX, y: panel.frame.midY) }  // Where the files were dropped.
        show(files)
        panel.pointerEntered()
        XCTAssertFalse(panel.isStaying, "it only appeared there")
        panel.pointerLeft()
        panel.pointerEntered()
        XCTAssertTrue(panel.isStaying, "someone came back to it")
        panel.pointerLeft()
        XCTAssertFalse(panel.isStaying)
        // About to click Close: wait.
        panel.show(Feedback(title: "Undone"), symbol: "checkmark", near: NSPoint(x: -9000, y: -9000), for: 0.05)
        panel.pointer = { [unowned self] in
            let close = find(NSButton.self, in: panel.contentView).first { $0.title == "Close" }!
            return panel.convertPoint(toScreen: close.convert(NSPoint(x: close.bounds.midX, y: close.bounds.midY), to: nil))
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertTrue(panel.isVisible)
    }

    func testWithoutAnOffer() {
        panel.show(Feedback(title: "Stopped"), symbol: "xmark", near: .zero, for: 3)
        XCTAssertNil(panel.shareButton)
        panel.sharePressed()
        XCTAssertTrue(sheet.asked.isEmpty)
    }

    func testShareOnTheWheel() throws {
        struct ToPDF: FileConverter {
            let info = ConverterInfo(id: "x", option: .pdf, accepts: ["jpg"], produces: ["pdf"])
            func convert(_ file: URL, job: Job) throws -> Output { throw ConversionError.unsupported }
        }
        let catalog = Catalog([ToPDF()], extras: [.share]), photo = URL(fileURLWithPath: "/a.jpg"), other = URL(fileURLWithPath: "/a.xyz")
        XCTAssertEqual(catalog.options(for: [photo]).map(\.id), ["pdf", "share"])
        XCTAssertEqual(catalog.options(for: [photo, other]).map(\.id), ["pdf", "share"])
        XCTAssertEqual(catalog.options(for: [other]).map(\.id), ["share"])
        XCTAssertTrue(catalog.options(for: []).isEmpty)
        var hidden = HiddenOptions()
        hidden.set(.share, for: .photo, hidden: true)
        XCTAssertEqual(catalog.options(for: [photo], hiding: hidden).map(\.id), ["pdf"])
        XCTAssertEqual(catalog.choices.map { $0.options.map(\.id) }, [["pdf", "share"]])
        XCTAssertFalse(catalog.unattended.flatMap(\.options).contains(.share), "the watched folder never shares")
        XCTAssertNil(try catalog.input(for: .share, files: [photo]))
        let many = (0..<9).map { WheelOption(id: "o\($0)", title: "O", symbol: "doc", order: $0, group: $0 < 5 ? .convert : .tools) }
        XCTAssertEqual(WheelMenu(many + [.share]).slices.last, .option(.share), "beside the groups, not in one")
    }
}
