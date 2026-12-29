import AppKit
import ConverterRegistry
import ServiceManagement
import XCTest
@testable import ConverterCore
@testable import FileConverter

final class SettingsTests: XCTestCase {
    /// Stands in for macOS's list of login items.
    private final class FakeService: LoginService {
        var status = SMAppService.Status.notFound
        var calls: [String] = []
        var asksForApproval = false
        func register() throws { calls.append("on"); status = asksForApproval ? .requiresApproval : .enabled }
        func unregister() throws { calls.append("off"); status = .notRegistered }
    }

    private var defaults: UserDefaults!
    private var suite = ""
    private let service = FakeService()
    private let catalog = Catalog(ConverterRegistry.allConverters)

    override func setUp() {
        suite = "FileConverterTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() { defaults.removePersistentDomain(forName: suite) }

    private func login(_ build: String = "one", allowed: Bool = true) -> LoginItem { LoginItem(service: service, defaults: defaults, isAllowed: allowed, build: build) }
    private func model() -> SettingsModel { SettingsModel(catalog: catalog, settings: AppSettings(defaults), login: login()) }

    func testLoginItemIsSetUpOnceAndThenLeftToTheOwner() throws {
        login().appStarted()
        XCTAssertEqual(service.calls, ["on"])
        login().appStarted()
        XCTAssertEqual(service.calls, ["on"])
        service.status = .notFound  // An update made macOS forget it.
        login("two").appStarted()
        XCTAssertEqual(service.calls, ["on", "on"])
        service.status = .notRegistered  // Removed in System Settings, no update.
        login("two").appStarted()
        XCTAssertEqual(service.calls, ["on", "on"])
        try login("two").set(false)
        login("three").appStarted()
        XCTAssertEqual(service.calls, ["on", "on", "off"])
        XCTAssertEqual(login("three").state, .off)
    }

    func testSwitchedOffInSystemSettingsStaysOff() {
        login().appStarted()
        service.status = .requiresApproval
        login("two").appStarted()
        XCTAssertEqual(service.calls, ["on"])
        XCTAssertEqual(login("two").state, .needsApproval)
    }

    func testDevelopmentBuildsNeverOpenAtLogin() throws {
        let item = login(allowed: false)
        item.appStarted()
        try item.set(true)
        XCTAssertEqual(service.calls, [])
        XCTAssertEqual(item.state, .unavailable)
        XCTAssertFalse(Build.isInstalled)
        XCTAssertEqual(LoginItem(defaults: defaults).state, .unavailable, "tests must not reach the real list")
    }

    func testModel() {
        let model = model(), folder = FileManager.default.temporaryDirectory
        XCTAssertNil(model.saveFolder)
        model.pickFolder = { nil }
        model.chooseFolder()
        XCTAssertNil(model.saveFolder, "cancelled")
        model.pickFolder = { folder }
        model.chooseFolder()
        XCTAssertEqual(model.saveFolder?.path, folder.path)
        XCTAssertTrue(model.isFolderUsable)
        AppSettings(defaults).saveFolder = folder.appendingPathComponent("missing \(UUID())")
        model.refresh()
        XCTAssertFalse(model.isFolderUsable)
        model.saveBesideOriginals()
        XCTAssertNil(AppSettings(defaults).saveFolder)

        model.show(.jpg, for: .pdf, false)
        XCTAssertFalse(model.isShown(.jpg, for: .pdf))
        XCTAssertTrue(model.isShown(.jpg, for: .photo))
        XCTAssertFalse(catalog.options(for: [URL(fileURLWithPath: "/a.pdf")], hiding: AppSettings(defaults).hidden).contains(.jpg))
        model.showEverything()
        XCTAssertEqual(AppSettings(defaults).hidden, HiddenOptions())
        model.openAtLogin(true)
        XCTAssertEqual(model.loginState, .on)
        service.asksForApproval = true
        model.openAtLogin(true)
        XCTAssertEqual(model.loginState, .needsApproval)
    }

    func testFavouritesAndCounts() {
        let model = model(), settings = AppSettings(defaults)
        model.star(.png, true)
        XCTAssertEqual(AppSettings(defaults).starred, ["png"])
        XCTAssertFalse(model.hasUses)
        settings.countUse(of: .text)
        settings.countUse(of: .text)
        settings.countUse(of: .jpg)
        model.refresh()
        XCTAssertTrue(model.hasUses)
        XCTAssertEqual(settings.uses, ["text": 2, "jpg": 1])
        model.countUses(false)
        settings.countUse(of: .jpg)
        XCTAssertEqual(settings.uses, [:])
        model.countUses(true)
        XCTAssertEqual(settings.uses, [:], "switching it off forgot them")
        settings.countUse(of: .jpg)
        model.forgetUses()
        XCTAssertNil(defaults.object(forKey: "Uses"))
        XCTAssertEqual(AppSettings(defaults).starred, ["png"], "stars are kept")
        model.star(.png, false)
        XCTAssertEqual(AppSettings(defaults).starred, [])
        defaults.set(["png": "many"], forKey: "Uses")
        defaults.set("png", forKey: "StarredOptions")
        XCTAssertTrue(settings.uses.isEmpty && settings.starred.isEmpty, "damaged counts as none")
    }

    func testEveryRegisteredTypeHasASensibleKind() {
        XCTAssertEqual(catalog.choices.map(\.kind).filter { $0 != .other }, FileKind.allCases.filter { $0 != .other })
        let kinds: [FileKind: [String]] = [.photo: ["jpg", "heic", "webp", "avif"], .video: ["mov", "mp4", "mkv", "webm", "avi", "3gp", "m2ts"],
                                           .sound: ["mp3", "wav", "opus", "flac", "wma", "aifc"], .document: ["docx", "md", "csv", "html", "rtf", "odp", "xls"]]
        XCTAssertEqual(FileKind(type: "ts"), .document)
        for (kind, types) in kinds { for type in types { XCTAssertEqual(FileKind(type: type), kind, type) } }
        // Each option that the wheel offers for one file can be found in the settings under that file's kind.
        for type in Set(ConverterRegistry.allConverters.flatMap(\.info.accepts)) {
            let shown = catalog.choices.first { $0.kind == FileKind(type: type) }?.options ?? []
            for option in catalog.options(for: [URL(fileURLWithPath: "/a.\(type)")]) { XCTAssertTrue(shown.contains(option), "\(option.title) for .\(type)") }
        }
    }

    func testMenu() {
        let menu = StatusMenu()
        func item(_ start: String) -> NSMenuItem? { menu.items.first { $0.title.hasPrefix(start) } }
        var undone = 0
        menu.onUndo = { undone += 1 }
        menu.contents = { .init() }
        menu.menuNeedsUpdate(menu)
        XCTAssertEqual(item("Undo")?.title, "Undo")
        XCTAssertEqual(item("Undo")?.isEnabled, false)
        XCTAssertNotNil(item("Drag a file and hold"))
        XCTAssertEqual(item("Settings")?.isEnabled, true)
        menu.contents = { .init(undo: "photo.pdf") }
        menu.menuNeedsUpdate(menu)
        XCTAssertEqual(item("Undo")?.title, "Undo: photo.pdf")
        _ = item("Undo").flatMap { $0.target?.perform($0.action!, with: $0) }
        XCTAssertEqual(undone, 1)
        menu.contents = { .init(undo: "photo.pdf", isWorking: true) }
        menu.menuNeedsUpdate(menu)
        XCTAssertEqual(item("Undo")?.isEnabled, false)
        XCTAssertEqual(item("Show Running")?.isEnabled, true)
        menu.contents = { .init(undo: String(repeating: "long name ", count: 20) + ".pdf") }
        menu.menuNeedsUpdate(menu)
        XCTAssertLessThanOrEqual(menu.items.map(\.title.count).max() ?? 0, 36, "the menu got wide again")
        XCTAssertLessThan(item("Undo")!.title.count, 60)
    }

    func testDownloadedProgramsCanBeRemoved() throws {
        let before = Downloads.folder, folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {
            Downloads.folder = before
            try? FileManager.default.removeItem(at: folder)
        }
        Downloads.folder = folder
        let model = SettingsModel(catalog: Catalog(ConverterRegistry.allConverters), settings: AppSettings(defaults), login: login())
        XCTAssertTrue(model.downloaded.isEmpty)
        for name in ["pandoc-1.0", "tinytex-\(Download.tinyTeX.version)", "something else"] { try FileManager.default.createDirectory(at: folder.appendingPathComponent(name), withIntermediateDirectories: true) }
        model.refresh()
        XCTAssertEqual(model.downloaded.map(\.program.id), ["pandoc", "tinytex"])
        XCTAssertEqual(model.downloaded.first?.version, "1.0")
        model.isWorking = { true }
        model.remove(model.downloaded[0])
        XCTAssertNotNil(model.downloadProblem)
        XCTAssertEqual(model.downloaded.count, 2, "not while something may be using it")
        model.isWorking = { false }
        model.remove(model.downloaded[0])
        XCTAssertNil(model.downloadProblem)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted(), ["something else", "tinytex-\(Download.tinyTeX.version)"])
    }
}
