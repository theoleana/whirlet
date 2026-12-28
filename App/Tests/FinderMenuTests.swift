import AppKit
import ConverterCore
import XCTest
@testable import FileConverter

final class FinderMenuTests: XCTestCase {
    private func options(_ count: Int, _ groups: [WheelGroup] = [.convert, .tools]) -> [WheelOption] {
        (0..<count).map { WheelOption(id: "o\($0)", title: "O\($0)", symbol: "doc", order: $0, group: groups[$0 % groups.count]) }
    }

    func testService() throws {
        let service = FinderService(), pasteboard = NSPasteboard(name: .init("FileConverterTests.\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        var received: [URL] = [], problem: NSString = ""
        service.onFiles = { received = $0 }
        pasteboard.clearContents()
        service.convertFiles(pasteboard, userData: "", error: &problem)
        XCTAssertNotEqual(problem, "")
        problem = ""
        let files = ["/tmp/a b.pdf", "/tmp/é.jpg"].map { URL(fileURLWithPath: $0) }
        pasteboard.writeObjects(files as [NSURL])
        service.convertFiles(pasteboard, userData: "", error: &problem)
        XCTAssertEqual(problem, "")
        XCTAssertTrue(received.isEmpty, "Finder mustn't wait for the menu")
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(received.map(\.path), files.map(\.path))
    }

    func testInfoPlistNamesTheService() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../Resources/Info.plist")
        let info = try XCTUnwrap(PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil) as? [String: Any])
        let service = try XCTUnwrap((info["NSServices"] as? [[String: Any]])?.first)
        XCTAssertEqual(service["NSPortName"] as? String, info["CFBundleName"] as? String)
        XCTAssertTrue(FinderService().responds(to: Selector("\(service["NSMessage"] as! String):userData:error:")))
    }

    func testMenu() throws {
        XCTAssertEqual(ChoiceMenu(options(3), favourites: []).items.map(\.title), ["O0", "O1", "O2"])
        let menu = ChoiceMenu(options(24), favourites: ["o1", "o2"])
        XCTAssertEqual(menu.items.map(\.title), ["Favourites", "Convert", "Tools"])
        XCTAssertEqual(menu.items.map { $0.submenu?.items.count }, [2, 12, 12], "a menu has room for all, without More")
        let item = try XCTUnwrap(menu.items[1].submenu?.items[2])
        XCTAssertTrue(item.isEnabled)
        _ = item.target?.perform(item.action, with: item)
        XCTAssertEqual(menu.chosen?.id, "o4")
    }
}
