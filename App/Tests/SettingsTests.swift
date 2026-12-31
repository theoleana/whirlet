import AppKit
import ConverterRegistry
import ServiceManagement
import SwiftUI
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

    /// Nothing may hold on to the window and what is in it.
    func testWindowIsLetGoWhenClosed() {
        weak var gone: SettingsWindow?
        weak var modelGone: SettingsModel?
        autoreleasepool {
            let model = model()
            var window: SettingsWindow? = SettingsWindow(model: model)
            window?.onClose = { window = nil }
            window?.setFrameOrigin(NSPoint(x: 100, y: 100))
            (gone, modelGone) = (window, model)
            window?.contentView?.layoutSubtreeIfNeeded()
            window?.close()
        }
        for _ in 0..<20 where gone != nil || modelGone != nil { autoreleasepool { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1)) } }
        XCTAssertNil(gone)
        XCTAssertNil(modelGone)
    }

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

    func testThemes() {
        defer { Look.theme = .indigo }
        let model = model(), wheel = WheelView(segments: [.pdf, .jpg])
        XCTAssertEqual(model.theme, .indigo)
        for theme in Theme.all {
            model.use(theme.id)
            XCTAssertEqual(Look.theme, theme)
            XCTAssertEqual(Theme.chosen(in: AppSettings(defaults)), theme)
        }
        model.pick(NSColor(srgbRed: 1, green: 0, blue: 0.2, alpha: 1))
        XCTAssertEqual(AppSettings(defaults).ownColor, "FF0033")
        let first = model.theme
        XCTAssertEqual(first.id, Theme.ownID)
        model.pick(.yellow)
        XCTAssertNotEqual(model.theme, first, "another colour is another theme")
        XCTAssertEqual(Look.theme, model.theme)
        model.use("moss")
        XCTAssertEqual(AppSettings(defaults).ownColor, "FFFF00", "kept for later")
        for damaged in ["nonsense", ""] {
            defaults.set(damaged, forKey: "Theme")
            XCTAssertEqual(Theme.chosen(in: AppSettings(defaults)), .indigo)
        }
        defaults.set(["own"], forKey: "Theme")
        XCTAssertEqual(Theme.chosen(in: AppSettings(defaults)), .indigo)
        defaults.set("own", forKey: "Theme")
        for damaged in ["+12345", "12345", "red", ""] {
            defaults.set(damaged, forKey: "OwnColor")
            _ = Theme.chosen(in: AppSettings(defaults))
        }
        withExtendedLifetime(wheel) {}
    }

    /// Any colour at all: the letters must show on it, and it must show on the wheel.
    func testOwnColoursStayReadable() {
        func look(_ color: NSColor, _ mode: NSAppearance.Name) -> (CGFloat, CGFloat, CGFloat) {
            var c = NSColor.black
            NSAppearance(named: mode)!.performAsCurrentDrawingAppearance { c = color.usingColorSpace(.sRGB)! }
            return (c.redComponent, c.greenComponent, c.blueComponent)
        }
        var themes = Theme.all.filter { $0 != .indigo }
        for r in stride(from: 0, through: 255, by: 51) { for g in stride(from: 0, through: 255, by: 51) { for b in stride(from: 0, through: 255, by: 51) { themes.append(.own(String(format: "%02X%02X%02X", r, g, b))) } } }
        for theme in themes {
            for mode in [NSAppearance.Name.aqua, .darkAqua] {
                for color in [theme.accent, theme.top, theme.bottom] { XCTAssertGreaterThanOrEqual(Theme.contrast(look(color, mode), look(theme.letters, mode)), 4.5, "\(theme.name) \(theme.seed ?? "")") }
                let paper = look(theme.windowSolid, mode)
                XCTAssertGreaterThan(Theme.contrast(paper, mode == .aqua ? (0, 0, 0) : (1, 1, 1)), 12)
                XCTAssertGreaterThan(Theme.contrast(paper, look(theme.accent, mode)), 1.6, "\(theme.name) \(theme.seed ?? "")")
            }
        }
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
        XCTAssertEqual(FileKind(type: "exs"), .document)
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
        XCTAssertEqual(item("Share")?.isEnabled, false)
        var shared = 0
        menu.onShare = { shared += 1 }
        menu.contents = { .init(undo: "photo.pdf", share: "photo.pdf") }
        menu.menuNeedsUpdate(menu)
        _ = item("Share").flatMap { $0.target?.perform($0.action!, with: $0) }
        XCTAssertEqual(shared, 1)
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

    func testConverterSettings() throws {
        let model = model(), mp3 = try XCTUnwrap(catalog.options.first { $0.id == "mp3" })
        let owned = try XCTUnwrap(model.settings(of: mp3, for: .sound).first)
        XCTAssertEqual(model.settings(of: mp3, for: .video), [owned], "one converter, one setting")
        XCTAssertEqual(owned.note, "Used for videos and sound.")
        XCTAssertEqual(owned.choice(in: model.changes), "standard")
        model.choose("best", for: owned)
        XCTAssertEqual(owned.choice(in: model.changes), "best")
        XCTAssertEqual(AppSettings(defaults).converterSettings, ["audio-to-mp3/quality": "best"])
        model.choose("standard", for: owned)
        XCTAssertEqual(AppSettings(defaults).converterSettings, [:], "only what differs is stored")
        defaults.set(["audio-to-mp3/quality": 7, "other": "x"] as [String: Any], forKey: "ConverterSettings")
        model.refresh()
        XCTAssertEqual(owned.choice(in: model.changes), "standard", "damaged")
        XCTAssertEqual(model.settings(of: .compress, for: .pdf).map(\.id), ["compress-pdf/quality"])
        XCTAssertEqual(model.settings(of: .compress, for: .video).map(\.id), ["compress-video/quality"])
        XCTAssertEqual(model.settings(of: .share, for: .pdf), [])
    }

    func testTheWheelShowsTheChosenSpeed() throws {
        let model = SettingsModel(catalog: Catalog(ConverterRegistry.allConverters), settings: AppSettings(defaults), login: login())
        let option = try XCTUnwrap(model.choices.flatMap(\.options).first { $0.id == "speed-2" }), owned = try XCTUnwrap(model.settings(of: option, for: .video).first)
        XCTAssertEqual(model.title(option), "2x speed")
        model.choose("4x", for: owned)
        XCTAssertEqual(model.title(option), "4x speed")
        model.choose("2x", for: owned)
        XCTAssertEqual(model.title(option), "2x speed")
    }

    /// The box opens beside its choice. Unseen: the windows are see-through.
    func testSettingBoxOpensBelowItsButton() throws {
        _ = NSApplication.shared
        guard let screen = NSScreen.main?.visibleFrame, screen.height > 700 else { throw XCTSkip("no screen") }
        let before = Set(NSApp.windows.map(ObjectIdentifier.init))
        let view = NSHostingView(rootView: SettingsView(model: model(), tab: .wheel, openBox: "photo/jpg"))
        let window = NSWindow(contentRect: NSRect(x: screen.midX - 260, y: screen.maxY - 660, width: 520, height: 660), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.contentView = view
        window.orderFrontRegardless()
        defer { window.close() }
        var box: NSWindow?
        let limit = Date().addingTimeInterval(5)
        while Date() < limit, box == nil || !box!.isVisible {
            RunLoop.main.run(until: Date().addingTimeInterval(0.005))
            box = NSApp.windows.first { !before.contains(ObjectIdentifier($0)) && $0 !== window && $0.parent === window }
            box?.alphaValue = 0
        }
        let frame = try XCTUnwrap(box, "it didn't open").frame
        print("BOX \(frame) in \(window.frame)")
        XCTAssertTrue(window.frame.insetBy(dx: -60, dy: -60).intersects(frame))
        XCTAssertGreaterThan(frame.height, 120)
        box?.close()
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
