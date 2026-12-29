import AppKit
import ConverterCore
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
