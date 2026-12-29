import AppKit
import ConverterCore
import ServiceManagement
import XCTest
@testable import FileConverter

final class UpdatesTests: XCTestCase {
    private final class NoLogin: LoginService {
        var status = SMAppService.Status.notFound
        var calls: [String] = []
        var asksForApproval = false
        func register() throws { calls.append("on"); status = asksForApproval ? .requiresApproval : .enabled }
        func unregister() throws { calls.append("off"); status = .notRegistered }
    }

    /// Weakening any of these would let an update in that isn't ours, or send more than a request for the list.
    func testInfoPlistIsStrict() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../Resources/Info.plist")
        let info = try XCTUnwrap(PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil) as? [String: Any])
        XCTAssertNil(info["SUFeedURL"], "only scripts/build.sh adds it, to public releases")
        XCTAssertEqual(Data(base64Encoded: info["SUPublicEDKey"] as? String ?? "")?.count, 32)
        for key in ["SURequireSignedFeed", "SURequireFeedBundleIdentifier", "SUVerifyUpdateBeforeExtraction", "SUPromptUserOnFirstLaunch"] {
            XCTAssertEqual(info[key] as? Bool, true, key)
        }
        for key in ["SUEnableSystemProfiling", "SUAllowsAutomaticUpdates"] { XCTAssertEqual(info[key] as? Bool, false, key) }
        XCTAssertNil(info["SUEnableAutomaticChecks"], "set, it would skip the question")
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(info["SUScheduledCheckInterval"] as? Int), 86400)
        XCTAssertNil(info["NSAppTransportSecurity"])
    }

    func testOnlyReleasesWithAFeedCanUpdate() throws {
        func bundle(_ info: [String: Any]) throws -> Bundle {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).bundle")
            addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
            try FileManager.default.createDirectory(at: folder.appendingPathComponent("Contents"), withIntermediateDirectories: true)
            try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: folder.appendingPathComponent("Contents/Info.plist"))
            return try XCTUnwrap(Bundle(url: folder))
        }
        let without = try bundle(["CFBundleIdentifier": "test.without"])
        let with = try bundle(["CFBundleIdentifier": "test.with", "SUFeedURL": "https://example.invalid/appcast.xml"])
        XCTAssertNil(Updates(isAllowed: true, bundle: without))
        XCTAssertNil(Updates(isAllowed: false, bundle: with))
        XCTAssertNotNil(Updates(isAllowed: true, bundle: with))
        for updates in [nil, Updates(isAllowed: true, bundle: with)] {
            let model = SettingsModel(catalog: Catalog([]), settings: AppSettings(UserDefaults(suiteName: UUID().uuidString)!), login: LoginItem(service: NoLogin(), defaults: UserDefaults(suiteName: UUID().uuidString)!, isAllowed: false, build: "x"), updates: updates)
            XCTAssertEqual(model.canUpdate, updates != nil)
        }
    }

    func testMenuOffersUpdatesOnlyWhenPossible() throws {
        let menu = StatusMenu()
        menu.rebuild()
        XCTAssertNil(menu.item(withTitle: "Check for Updates…"))
        var isChosen = false
        menu.onUpdate = { isChosen = true }
        menu.rebuild()
        let item = try XCTUnwrap(menu.item(withTitle: "Check for Updates…"))
        _ = item.target?.perform(item.action, with: item)
        XCTAssertTrue(isChosen)
    }
}
