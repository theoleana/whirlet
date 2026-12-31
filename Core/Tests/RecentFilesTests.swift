import XCTest
@testable import ConverterCore

final class RecentFilesTests: XCTestCase {
    func testNewestFirst() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Recent-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Plain folder"), withIntermediateDirectories: true)
        for name in ["1.txt", "2.pdf", "3.txt", ".hidden", "half.crdownload", "4.jpg", "5.png", "6"] {
            try Data(name.utf8).write(to: root.appendingPathComponent(name))
            Thread.sleep(forTimeInterval: 0.01)
        }
        // An old file that is moved here is new here. Changing one isn't.
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 0)], ofItemAtPath: root.appendingPathComponent("6").path)
        let files = try RecentFile.newest(in: root)
        XCTAssertEqual(files.map(\.url.lastPathComponent), ["6", "5.png", "4.jpg", "3.txt", "2.pdf"])
        XCTAssertFalse(files.contains(where: \.isElsewhere))
        XCTAssertThrowsError(try RecentFile.newest(in: root.appendingPathComponent("gone")))
    }

    func testWhen() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.locale = Locale(identifier: "en_GB")
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 10, minute: 30))!  // A Thursday.
        func when(_ hours: Double) -> String { RecentFile(url: URL(fileURLWithPath: "/a"), date: now.addingTimeInterval(-hours * 3600)).when(now: now, calendar: calendar) }
        XCTAssertEqual([0, 1.0 / 60, 0.5, 1, 9, 11, 40, 168, 9600].map(when), ["Just now", "1 minute ago", "30 minutes ago", "1 hour ago", "9 hours ago", "Yesterday", "Tuesday", "24 December", "26 November 2025"])
    }

    func testTheRingIsForFolders() {
        let folders = FavouriteFolders.options((0..<6).map { URL(fileURLWithPath: "/f\($0)", isDirectory: true) })
        var wheel = WheelTracker(WheelMenu(folders), files: .ring)
        XCTAssertEqual([wheel.visibleRadius, wheel.fullRadius], [130, 236])
        wheel.move(to: CGPoint(x: 0, y: 80), at: 0)
        XCTAssertEqual(wheel.option?.title, "f0")
        wheel.show(files: 3, of: 0)
        XCTAssertEqual(wheel.visibleRadius, 236)
        XCTAssertEqual(wheel.option?.title, "f0", "a click still opens the folder")
        wheel.move(to: CGPoint(x: 0, y: 180), at: 0)
        XCTAssertEqual(wheel.file, 1)
        XCTAssertNil(wheel.option)
        wheel.move(to: CGPoint(x: 0, y: -180), at: 0)
        XCTAssertNil(wheel.file)
        XCTAssertEqual(wheel.files?.count, 3, "stays while the pointer is elsewhere")
        wheel.show(files: 0, of: 0)
        XCTAssertEqual(wheel.visibleRadius, 130)

        wheel.show(files: 2, of: 5)
        wheel.point(at: .segment(5))
        wheel.step(.outward)
        XCTAssertEqual(wheel.file, 0)
        wheel.step(.previous)
        XCTAssertEqual(wheel.file, 1)
        wheel.step(.inward)
        XCTAssertEqual(wheel.hit, .segment(5))

        var list = WheelTracker(WheelMenu(folders), files: .list)
        list.show(files: 2, of: 1)
        XCTAssertEqual([list.visibleRadius, list.fullRadius], [130, 130])
        XCTAssertNil(list.fan)
        var off = WheelTracker(WheelMenu(folders))
        off.show(files: 2, of: 1)
        XCTAssertNil(off.files)
    }

    func testSetting() {
        let name = "FileConverterTests.\(UUID().uuidString)", defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = AppSettings(defaults)
        XCTAssertEqual(settings.recentFilesStyle, .ring)
        settings.recentFilesStyle = .list
        XCTAssertFalse(settings.recentFilesCopy)
        settings.recentFilesCopy = true
        XCTAssertTrue(AppSettings(defaults).recentFilesCopy)
        XCTAssertEqual(AppSettings(defaults).recentFilesStyle, .list)
        defaults.set(["cube"], forKey: "RecentFilesStyle")
        XCTAssertEqual(settings.recentFilesStyle, .ring)
    }
}
