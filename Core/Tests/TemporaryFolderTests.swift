import XCTest
@testable import ConverterCore
import TestKit

final class TemporaryFolderTests: ConverterTestCase {
    func testOnlyAbandonedFoldersAreRemoved() throws {
        let ended = Process()
        ended.executableURL = URL(fileURLWithPath: "/usr/bin/true")
        try ended.run()
        ended.waitUntilExit()
        let id = UUID().uuidString, own = TemporaryFolder.new().lastPathComponent
        let kept = [own, "whirlet-work-1-\(id)", "whirlet-work-\(ended.processIdentifier)", "whirlet-work-\(ended.processIdentifier)-notes", "Whirlet page \(getpid()) \(id)", "Whirlet page \(ended.processIdentifier) notes", "Whirlet page"]
        for name in kept + ["whirlet-work-\(ended.processIdentifier)-\(id)", "Whirlet page \(ended.processIdentifier) \(id)"] {
            let place = folder.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
            try Data("x".utf8).write(to: place.appendingPathComponent("page.pdf"))
        }
        TemporaryFolder.removeAbandoned(in: folder)
        XCTAssertEqual(try names, kept.sorted())
    }
}
