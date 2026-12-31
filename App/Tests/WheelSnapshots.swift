import AppKit
import ConverterRegistry
import ServiceManagement
import SwiftUI
import TestKit
import XCTest
@testable import ConverterCore
@testable import FileConverter

/// Saves pictures of the real composited wheel over different backgrounds. Runs only with SNAPSHOT_DIR set.
/// The windows sit beyond the edge of the screen and only this process's own windows are captured.
final class WheelSnapshots: XCTestCase {
    func testSnapshots() throws {
        guard let folder = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] else { throw XCTSkip("no SNAPSHOT_DIR") }
        _ = NSApplication.shared
        let segments = Catalog(ConverterRegistry.allConverters).options(for: ["a", "b"].map { URL(fileURLWithPath: "/\($0).pdf") })
        for background in Background.allCases {
            for highlight in [WheelGeometry.Hit.outside, .segment(0)] {
                let wheel = WheelView(segments: segments)
                if highlight != .outside { point(wheel, 0, 87) }
                try capture(wheel, over: background, to: "\(folder)/wheel-\(background)-\(highlight == .outside ? "plain" : "hot").png")
            }
        }
        for (name, few) in [("none", []), ("one", [.pdf]), ("two", [.pdf, segments.last!]), ("five", Array(segments.prefix(5)))] {
            try capture(WheelView(segments: few), over: .light, to: "\(folder)/count-\(name).png")
        }
        let opaque = WheelView(segments: segments)
        opaque.faceForTesting.isOpaqueWanted = { true }
        try capture(opaque, over: .stripes, to: "\(folder)/wheel-reduce-transparency.png")
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            for background in Background.allCases {
                let wheel = WheelView(segments: segments)
                wheel.appearance = NSAppearance(named: name)
                try capture(wheel, over: background, to: "\(folder)/\(name == .aqua ? "lightmode" : "darkmode")-\(background).png")
            }
        }
        // The real options for each kind of drop. One ring: one slice highlighted. Groups: each of them opened.
        let catalog = Catalog(ConverterRegistry.allConverters)
        for (label, names) in [("pdf", ["a.pdf"]), ("pdfs", ["a.pdf", "b.pdf"]), ("photo", ["a.jpg"]), ("heic", ["a.heic"]), ("photovideo", ["a.jpg", "b.mov"]), ("mp4", ["a.mp4"]), ("recordings", ["a.m4a", "b.mp3"]), ("photopdf", ["a.jpg", "b.pdf"]), ("excel", ["a.xlsx"]), ("csv", ["a.csv"]), ("zip", ["a.zip"]),
                               ("folder", ["Folder/"]), ("unknown", ["a.xyz123"]), ("folderpdf", ["Folder/", "b.pdf"]),
                               ("photos", ["a.jpg", "b.heic", "c.png"]), ("video", ["a.mov"]), ("audio", ["a.wav"]),
                               ("word", ["a.docx"]), ("mixed", ["a.pdf", "b.docx"]), ("eight", ["a.jpg", "b.heic", "c.png"])] {
            var real = catalog.options(for: names.map { URL(fileURLWithPath: "/\($0)", isDirectory: $0.hasSuffix("/")) })
            if label == "eight", !real.contains(.sizeLimit) { real.insert(.sizeLimit, at: 1) }  // What photos get next.
            let slices = WheelMenu(real).slices.count
            for name in [NSAppearance.Name.aqua, .darkAqua] {
                for group in 0..<(real.count > 8 ? slices : 1) {
                    let wheel = WheelView(segments: real)
                    wheel.reducesMotion = { true }
                    wheel.appearance = NSAppearance(named: name)
                    let direction = Double(group) * 360 / Double(max(slices, 1))
                    point(wheel, direction, 70)
                    if real.count > 8 { point(wheel, direction + 5, 150) }
                    try capture(wheel, over: name == .aqua ? .light : .dark, to: "\(folder)/real-\(label)-\(name == .aqua ? "light" : "dark")-\(group).png")
                }
            }
        }
        for (name, progress) in [("working", nil), ("progress", JobProgress(file: 2, files: 3, fraction: 0.42, text: "Making the video smaller, about 3 minutes left"))] {
            for mode in [NSAppearance.Name.aqua, .darkAqua] {
                let view = WorkingView(title: "Working on 1 file…")
                if let progress { view.show(progress) } else { view.becomePatient() }
                let glass = GlassBackground.wrap(view, cornerRadius: 16)
                glass.appearance = NSAppearance(named: mode)
                try capture(glass, over: mode == .aqua ? .light : .dark, to: "\(folder)/message-\(name)-\(mode == .aqua ? "light" : "dark").png")
            }
        }
        // The fullest wheels that are planned.
        func planned(_ groups: [(WheelGroup, String)]) -> [WheelOption] {
            groups.flatMap { group, titles in titles.split(separator: ",").map { WheelOption(id: "\(group.id)-\($0)", title: String($0), symbol: "doc", order: 0, group: group) } }
        }
        for (label, options) in [("photo", planned([(.convert, "PDF,JPG,PNG,Text,App icon,Small JPG,Small HEIC,Small WebP"), (.privacy, "No location,Clean copy"), (.tools, "Size limit,Cut out,Resize,Enlarge,Join photos,Zip")])),
                                 ("pdf", planned([(.convert, "Word,JPG,PNG,Text,Markdown,Pictures,Audio,Excel"), (.pages, "Edit pages,Split,Merge,2 per page,4 per page,Booklet,Compare,Extract"),
                                                  (.tools, "Compress,Size limit,Searchable,Crop,Watermark,Password,Sign,Black out")]))] {
            for group in WheelMenu(options).slices.indices {
                let wheel = WheelView(segments: options), direction = Double(group) * 360 / Double(WheelMenu(options).slices.count)
                wheel.reducesMotion = { true }
                point(wheel, direction, 70)
                point(wheel, direction + 5, 150)
                try capture(wheel, over: .light, to: "\(folder)/planned-\(label)-\(group).png")
            }
        }
        let starred = catalog.options(for: [URL(fileURLWithPath: "/a.pdf")]), stars = WheelView(segments: WheelRanking(starred: ["compress", "edit-pages", "jpg"]).sorted(starred), favourites: ["compress", "edit-pages", "jpg"])
        stars.reducesMotion = { true }
        point(stars, 0, 70)
        try capture(stars, over: .light, to: "\(folder)/favourites.png")
        // Two levels, with made-up options like those of a PDF.
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            let mode = name == .aqua ? "light" : "dark"
            for (label, path) in [("closed", []), ("convert", [(0, 70)]), ("convert-hot", [(0, 70), (-57, 150)]),
                                  ("cancel", [(0, 70), (0, 5)]), ("pages-hot", [(120, 70), (120, 150)]), ("tools-hot", [(240, 70), (240, 150)])] as [(String, [(Double, Double)])] {
                for background in label == "convert-hot" ? Background.allCases : [name == .aqua ? .light : .dark] {
                    let wheel = WheelView(segments: Self.twelve)
                    wheel.reducesMotion = { true }
                    wheel.appearance = NSAppearance(named: name)
                    path.forEach { point(wheel, $0, $1) }
                    try capture(wheel, over: background, to: "\(folder)/two-\(mode)-\(label)-\(background).png")
                }
            }
        }
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            for (label, places) in [("group", [WheelGeometry.Hit.segment(1)]), ("option", [.segment(1), .outer(2)])] {
                let wheel = WheelView(segments: Self.twelve)
                wheel.reducesMotion = { true }
                wheel.appearance = NSAppearance(named: name)
                wheel.isChoosing = true
                wheel.stepForTesting(to: places)
                try capture(wheel, over: name == .aqua ? .light : .dark, to: "\(folder)/keys-\(label)-\(name == .aqua ? "light" : "dark").png")
            }
        }
        let solid = WheelView(segments: Self.twelve)
        solid.reducesMotion = { true }
        solid.faceForTesting.isOpaqueWanted = { true }
        point(solid, 0, 70)
        try capture(solid, over: .stripes, to: "\(folder)/two-reduce-transparency.png")
        for name in [NSAppearance.Name.aqua, .darkAqua] {
          for kind in ["download", "password", "size", "text", "time", "choice", "picture"] {
            let question = InputWindow(kind == "download" ? .downloads([.tinyTeX]) : kind == "choice" ? .choice(title: "Join photos", hint: "How should they be arranged?", choices: [Choice(id: "tall", title: "One long picture", symbol: "rectangle.split.1x2"), Choice(id: "grid", title: "A grid", symbol: "square.grid.2x2")], suggested: "grid") : kind == "picture" ? .pictureSize(presets: [SizePreset(title: "Instagram portrait", width: 1080, height: 1350)], original: (4032, 3024)) : kind == "time" ? .timeRange(title: "Trim", hint: "The same part is kept of each video.", length: 75.46) : kind == "text" ? .text(title: "Add a watermark", hint: "It goes across every page.", suggested: "Confidential", button: "Add Watermark") : kind == "size" ? .sizeLimit(hint: "Pictures inside get smaller; text stays sharp.") : .password(title: "Add a password", hint: "Anyone opening the PDF will need it.", confirm: true, button: "Add Password")) { _, _ in }
            question.first.stringValue = "tiger-42"
            question.second.stringValue = "tiger-4"
            question.from.stringValue = "0:12"
            question.to.stringValue = name == .aqua ? "0:42,5" : "1:75"
            question.width.stringValue = "1080"
            question.height.stringValue = "1350"
            question.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
            questions.append(question)
            // Titled windows can't be parked off screen, so show the contents on a plain window background.
            let content = question.panel.contentView!
            question.panel.contentView = nil
            let front = FloatingPanel(size: content.frame.size)
            front.appearance = NSAppearance(named: name)
            front.backgroundColor = .windowBackgroundColor
            front.contentView = content
            try capture(front, over: .light, to: "\(folder)/\(kind)-\(name == .aqua ? "light" : "dark").png")
          }
        }
        for name in [NSAppearance.Name.aqua, .darkAqua] { try capturePages(name, to: "\(folder)/pages-\(name == .aqua ? "light" : "dark").png") }
        for name in [NSAppearance.Name.aqua, .darkAqua] { try captureSuggestions(name, to: "\(folder)/suggestions-\(name == .aqua ? "light" : "dark").png") }
        for name in [NSAppearance.Name.aqua, .darkAqua] { for isVideo in [false, true] { try captureCrop(name, isVideo: isVideo, to: "\(folder)/crop-\(isVideo ? "video" : "photo")-\(name == .aqua ? "light" : "dark").png") } }
        for name in [NSAppearance.Name.aqua, .darkAqua] { try captureAreas(name, to: "\(folder)/areas-\(name == .aqua ? "light" : "dark").png") }
        for name in [NSAppearance.Name.aqua, .darkAqua] { for step in ["pad", "place"] { try captureSignature(name, step, to: "\(folder)/signature-\(step)-\(name == .aqua ? "light" : "dark").png") } }
        // The settings, as they are at first and with everything that can need attention.
        final class Asks: LoginService {
            var status = SMAppService.Status.enabled
            func register() throws {}
            func unregister() throws {}
        }
        let programs = Downloads.folder
        defer { Downloads.folder = programs }
        Downloads.folder = FileManager.default.temporaryDirectory.appendingPathComponent("Whirlet programs \(UUID().uuidString)")
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            for kind in ["fresh", "changed"] {
                for program in kind == "changed" ? [Download.pandoc, .libreOffice] : [] {
                    try FileManager.default.createDirectory(at: Downloads.folder.appendingPathComponent("\(program.id)-\(program.version)"), withIntermediateDirectories: true)
                }
                let suite = "FileConverterTests.\(UUID().uuidString)", defaults = UserDefaults(suiteName: suite)!, service = Asks()
                defer { defaults.removePersistentDomain(forName: suite) }
                let settings = AppSettings(defaults)
                if kind == "changed" {
                    service.status = .requiresApproval
                    settings.saveFolder = URL(fileURLWithPath: "/Volumes/Backup/Converted files")
                    catalog.choices.first { $0.kind == .sound }?.options.forEach { settings.hidden.set($0, for: .sound, hidden: true) }
                    settings.hidden.set(.jpg, for: .pdf, hidden: true)
                    settings.starred = ["jpg", "zip"]
                    settings.countUse(of: .pdf)
                    settings.watchedFolder = URL(fileURLWithPath: "/Volumes/Backup/Inbox")
                    settings.watchedOptions = [.photo: "small-jpg", .pdf: "compress"]
                    settings.favouriteFolders = ["Taxes", "Photos"].map { URL(fileURLWithPath: "/Volumes/Backup/\($0)", isDirectory: true) }
                    settings.folderCombination = KeyCombination(code: 13, held: [.option, .command])
                    settings.fileCombination = settings.folderCombination
                }
                let model = SettingsModel(catalog: catalog, settings: settings, login: LoginItem(service: service, defaults: defaults, isAllowed: true, build: "x"))
                model.readShortcut = { "⌃⌘W" }
                model.refresh()
                for (tab, height) in [(SettingsView.Tab.general, 640.0), (.wheel, 1800), (.folders, 900)] {
                    let view = NSHostingView(rootView: SettingsView(model: model, tab: tab))
                    view.setFrameSize(NSSize(width: SettingsWindow.width, height: height))
                    let front = FloatingPanel(size: view.frame.size)
                    front.appearance = NSAppearance(named: name)
                    front.contentView = Backdrop(view)
                    try capture(front, over: name == .aqua ? .light : .dark, to: "\(folder)/settings-\(kind)-\(tab.rawValue)-\(name == .aqua ? "light" : "dark").png")
                }
            }
        }
        let message = MessagePanel.makeView(
            Feedback(title: "Saved 1 of 2 files", details: ["notes.zip: this type of file isn't supported"], isFailure: true),
            symbol: "exclamationmark.triangle.fill")
        message.setFrameSize(message.fittingSize)
        try capture(message, over: .stripes, to: "\(folder)/message.png")
        try finish()
    }

    /// The windows for marking pages. Runs only with SNAPSHOT_DIR and MARKS set.
    func testMarkWindows() throws {
        let given = ProcessInfo.processInfo.environment
        guard let folder = given["SNAPSHOT_DIR"], given["MARKS"] != nil else { throw XCTSkip("no MARKS") }
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            try captureSuggestions(name, to: "\(folder)/suggestions-\(name == .aqua ? "light" : "dark").png")
            try captureAreas(name, to: "\(folder)/areas-\(name == .aqua ? "light" : "dark").png")
            try captureFilling(name, to: "\(folder)/fill-\(name == .aqua ? "light" : "dark").png")
        }
        try finish()
    }

    /// The real wheel for each kind of file, in every theme. Runs only with SNAPSHOT_DIR and FULL set, to one kind such as "mixed" or to "all".
    func testFullWheel() throws {
        let given = ProcessInfo.processInfo.environment
        guard let folder = given["SNAPSHOT_DIR"], given["FULL"] != nil else { throw XCTSkip("no FULL") }
        _ = NSApplication.shared
        defer { Look.theme = .indigo }
        let catalog = Catalog(ConverterRegistry.allConverters, extras: [.share, .rename])
        for (label, names) in [("one", ["a.pdf"]), ("several", ["a.pdf", "b.pdf", "c.pdf"]), ("photo", ["a.jpg"]), ("photos", ["a.jpg", "b.heic"]),
                               ("mixed", ["a.jpg", "a.pdf"]), ("video", ["a.mov"]), ("recording", ["a.m4a"]), ("word", ["a.docx"]), ("folder", [""])] where ["all", label].contains(given["FULL"]) {
            let options = catalog.options(for: names.map { $0.isEmpty ? FileManager.default.temporaryDirectory : URL(fileURLWithPath: "/\($0)") })
            let starred = Set(options.filter { ["compress", "word", "sign"].contains($0.id) }.map(\.id)), menu = WheelMenu(options, favourites: starred)
            for slice in menu.slices {
                if case .group(let title, _, let inside) = slice { print("WHEEL \(label) \(title) \(inside.count): \(inside.map(\.title).joined(separator: ", "))") } else { print("WHEEL \(label) \(slice)".prefix(90)) }
            }
            for theme in Theme.all {
                Look.theme = theme
                for name in [NSAppearance.Name.aqua, .darkAqua] {
                    let mode = name == .aqua ? "light" : "dark"
                    for place in theme.id == Theme.indigo.id ? Array(menu.slices.indices) : [max(0, menu.slices.count - 2)] {
                        let wheel = WheelView(segments: options, favourites: starred)
                        wheel.reducesMotion = { true }
                        wheel.appearance = NSAppearance(named: name)
                        wheel.isChoosing = true
                        wheel.stepForTesting(to: menu.options(inGroup: place).isEmpty ? [.segment(place)] : [.segment(place), .outer(0)])
                        try capture(wheel, over: name == .aqua ? .desk : .night, to: "\(folder)/full-\(label)-\(theme.id)-\(place)-\(mode).png")
                    }
                }
                try finish()  // Drawn now, while this theme is on.
            }
        }
    }

    /// The "…" on the choices and the small box it opens. Runs only with SNAPSHOT_DIR and BOXES set.
    func testSettingBoxes() throws {
        let given = ProcessInfo.processInfo.environment
        guard let folder = given["SNAPSHOT_DIR"], given["BOXES"] != nil else { throw XCTSkip("no BOXES") }
        _ = NSApplication.shared
        defer { Look.theme = .indigo }
        let catalog = Catalog(ConverterRegistry.allConverters, extras: [.share, .rename])
        for theme in [Theme.indigo, Theme.own("FFE600")] {
            Look.theme = theme
            for name in [NSAppearance.Name.aqua, .darkAqua] {
                let label = "\(theme.id)-\(name == .aqua ? "light" : "dark")", suite = "FileConverterTests.\(UUID().uuidString)", defaults = UserDefaults(suiteName: suite)!
                defer { defaults.removePersistentDomain(forName: suite) }
                let settings = AppSettings(defaults)
                (settings.theme, settings.ownColor) = (theme.id, theme.seed)
                settings.starred = ["zip"]
                settings.hidden.set(.compress, for: .video, hidden: true)
                settings.converterSettings = ["video-speed-2/speed": "3x"]
                let model = SettingsModel(catalog: catalog, settings: settings, login: LoginItem(defaults: defaults, isAllowed: false, build: "x"))
                let view = NSHostingView(rootView: SettingsView(model: model, tab: .wheel, openBox: "video/mp3"))
                view.setFrameSize(NSSize(width: SettingsWindow.width, height: 1750))
                let front = FloatingPanel(size: view.frame.size)
                front.appearance = NSAppearance(named: name)
                front.contentView = Backdrop(view)
                try capture(front, over: name == .aqua ? .light : .dark, to: "\(folder)/boxes-\(label).png")
                for (kind, options) in catalog.choices where theme.id == Theme.indigo.id {
                    for option in options {
                        let owned = catalog.settings(of: option, for: kind)
                        guard !owned.isEmpty else { continue }
                        let box = NSHostingView(rootView: SettingBox(model: model, settings: owned))
                        box.setFrameSize(box.fittingSize)
                        let panel = FloatingPanel(size: box.frame.size)
                        panel.appearance = NSAppearance(named: name)
                        panel.backgroundColor = .windowBackgroundColor
                        panel.contentView = box
                        try capture(panel, over: name == .aqua ? .light : .dark, to: "\(folder)/box-\(kind.rawValue)-\(option.id)-\(label).png")
                    }
                }
            }
            RunLoop.main.run(until: Date().addingTimeInterval(1))
            for window in NSApp.windows where String(describing: type(of: window)).contains("Popover") { print("POPOVER \(window.frame) parent \(window.parent?.frame ?? .zero)") }
            try finish()
        }
    }

    /// My steps in Settings, and the wheel with everything on it. Runs only with SNAPSHOT_DIR and BOXES set.
    func testMyStepsAndTheFullestWheel() throws {
        let given = ProcessInfo.processInfo.environment
        guard let folder = given["SNAPSHOT_DIR"], given["BOXES"] != nil else { throw XCTSkip("no BOXES") }
        _ = NSApplication.shared
        let suite = "FileConverterTests.\(UUID().uuidString)", defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults), plain = Catalog(ConverterRegistry.allConverters, extras: [.share, .rename]), examples = StepsModel(plain, settings) {}.examples.map(\.option)
        let speed = try XCTUnwrap(plain.options.first { $0.id == "speed-2" })
        settings.combinedOptions = [examples[0], CombinedOption(name: "Quick clip", kind: .video, steps: [.init(speed)], ending: .init(folder: URL(fileURLWithPath: "/nowhere/Clips")))]
        settings.converterSettings = ["video-speed-2/speed": "3x"]
        settings.favouriteFolders = [FileManager.default.temporaryDirectory]
        let own = (1...8).map { CombinedOption(name: "My choice \($0)", kind: .pdf, steps: examples[0].steps) }
        let folders = FavouriteFolders.options((1...8).map { URL(fileURLWithPath: "/nowhere/Folder \($0)", isDirectory: true) })
        let options = plain.with(own).options(for: [URL(fileURLWithPath: "/a.pdf")]) + folders + [BinPlace.slice.option!]
        for (name, mode) in [(NSAppearance.Name.aqua, "light"), (.darkAqua, "dark")] {
            let model = SettingsModel(catalog: plain.with(settings.combinedOptions), settings: settings, login: LoginItem(defaults: defaults, isAllowed: false, build: "x"))
            let view = NSHostingView(rootView: SettingsView(model: model, tab: .steps))
            view.setFrameSize(NSSize(width: SettingsWindow.width, height: 900))
            let front = FloatingPanel(size: view.frame.size)
            front.appearance = NSAppearance(named: name)
            front.contentView = Backdrop(view)
            try capture(front, over: name == .aqua ? .light : .dark, to: "\(folder)/steps-\(mode).png")
            let page = NSHostingView(rootView: SettingsView(model: model, tab: .folders))
            page.setFrameSize(NSSize(width: SettingsWindow.width, height: 1150))
            let second = FloatingPanel(size: page.frame.size)
            second.appearance = NSAppearance(named: name)
            second.contentView = Backdrop(page)
            try capture(second, over: name == .aqua ? .light : .dark, to: "\(folder)/folders-\(mode).png")
            let slices = WheelMenu(options, favourites: ["compress", "sign"]).slices
            for place in slices.indices {
                let wheel = WheelView(segments: options, favourites: ["compress", "sign"])
                wheel.reducesMotion = { true }
                wheel.appearance = NSAppearance(named: name)
                wheel.isChoosing = true
                if case .group = slices[place] { wheel.stepForTesting(to: [.segment(place), .outer(0)]) } else { wheel.stepForTesting(to: [.segment(place)]) }
                try capture(wheel, over: name == .aqua ? .desk : .night, to: "\(folder)/fullest-\(place)-\(mode).png")
            }
        }
        try finish()
    }

    /// The folder wheel with Screenshot on it. Runs only with SNAPSHOT_DIR set.
    func testScreenshotOnTheWheel() throws {
        guard let folder = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] else { throw XCTSkip("no SNAPSHOT_DIR") }
        _ = NSApplication.shared
        for (count, name, background) in [(3, NSAppearance.Name.aqua, Background.desk), (8, .darkAqua, .night)] {
            let folders = FavouriteFolders.options((1...count).map { URL(fileURLWithPath: "/nowhere/Folder \($0)", isDirectory: true) })
            let wheel = WheelView(segments: folders + [.copied, .screenshot] + (count == 8 ? [BinPlace.slice.option!] : []))
            wheel.appearance = NSAppearance(named: name)
            let slices = CGFloat(wheel.tracker.menu.slices.count)
            point(wheel, Double(CGFloat(count) * 360 / slices), 90)
            try capture(wheel, over: background, to: "\(folder)/screenshot-wheel-\(count).png")
        }
        try finish()
    }

    /// The finished message with Share. Runs only with SNAPSHOT_DIR and FULL set.
    func testShareMessages() throws {
        let given = ProcessInfo.processInfo.environment
        guard let folder = given["SNAPSHOT_DIR"], given["FULL"] != nil else { throw XCTSkip("no FULL") }
        _ = NSApplication.shared
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            for (label, feedback, button) in [("plain", Feedback(title: "Saved Report.pdf"), PanelButton(symbol: "square.and.arrow.up", "Share", target: self, action: #selector(NSObject.description))),
                                              ("long", Feedback(title: "Converted 12 files", details: ["Holiday photo from the beach.heic was left alone: already JPG.", "Saved in “Results”."]), PanelButton(symbol: "square.and.arrow.up", "Share", target: self, action: #selector(NSObject.description))),
                                              ("quiet", Feedback(title: "Saved Report clean.docx", details: ["Removed: names and dates"]), PanelButton("Share…", .main)),
                                              ("suggested", Feedback(title: "Saved Report clean.docx", details: ["Removed: location, names, company, dates and edit history"], warnings: ["Still inside: 3 comments and hidden text"]), PanelButton("Share…", .main)),
                                              ("many", Feedback(title: "Converted 12 files", details: ["Report 1 clean.docx: Removed: names", "…and 11 more"], warnings: (1...12).map { "Report \($0) clean.docx: Still inside: 12 comments, tracked changes, with the old wording, hidden text and 2 embedded files" }), PanelButton("Share…", .main))] {
                let message = MessagePanel.makeView(feedback, symbol: "checkmark.circle.fill", buttons: feedback.warnings.isEmpty ? [button, PanelButton(symbol: "xmark", "Close", target: self, action: #selector(NSObject.description))] : [button, PanelButton("Close")])
                message.setFrameSize(message.fittingSize)
                message.appearance = NSAppearance(named: name)
                try capture(message, over: name == .aqua ? .desk : .night, to: "\(folder)/share-\(label)-\(name == .aqua ? "light" : "dark").png")
            }
        }
        try finish()
    }

    /// One theme in light and dark. Runs only with SNAPSHOT_DIR and THEME set.
    func testTheme() throws {
        let given = ProcessInfo.processInfo.environment
        guard let folder = given["SNAPSHOT_DIR"], let id = given["THEME"] else { throw XCTSkip("no THEME") }
        _ = NSApplication.shared
        let theme = Theme.all.first { $0.id == id } ?? Theme.own(id)  // Or a colour, such as FFE600.
        Look.theme = theme
        defer { Look.theme = .indigo }
        let catalog = Catalog(ConverterRegistry.allConverters)
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            let mode = name == .aqua ? "light" : "dark"
            let wheel = WheelView(segments: catalog.options(for: [URL(fileURLWithPath: "/a.pdf")]))
            wheel.reducesMotion = { true }
            wheel.appearance = NSAppearance(named: name)
            point(wheel, 0, 70)
            point(wheel, 5, 150)
            try capture(wheel, over: name == .aqua ? .desk : .night, to: "\(folder)/\(id)-wheel-\(mode).png")
            let question = InputWindow(.pictureSize(presets: [SizePreset(title: "Instagram portrait", width: 1080, height: 1350)], original: (4032, 3024))) { _, _ in }
            questions.append(question)
            question.width.stringValue = "1080"
            question.height.stringValue = "1350"
            question.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
            let content = question.panel.contentView!
            question.panel.contentView = nil
            let ask = FloatingPanel(size: content.frame.size)
            ask.appearance = NSAppearance(named: name)
            ask.contentView = content
            try capture(ask, over: name == .aqua ? .desk : .night, to: "\(folder)/\(id)-question-\(mode).png")
            let suite = "FileConverterTests.\(UUID().uuidString)", defaults = UserDefaults(suiteName: suite)!
            defer { defaults.removePersistentDomain(forName: suite) }
            let settings = AppSettings(defaults)
            (settings.theme, settings.ownColor) = (theme.id, theme.seed)
            let model = SettingsModel(catalog: catalog, settings: settings, login: LoginItem(defaults: defaults, isAllowed: false, build: "x"))
            let view = NSHostingView(rootView: SettingsView(model: model))
            view.setFrameSize(NSSize(width: SettingsWindow.width, height: 470))
            let front = FloatingPanel(size: view.frame.size)
            front.appearance = NSAppearance(named: name)
            front.contentView = Backdrop(view)
            try capture(front, over: name == .aqua ? .desk : .night, to: "\(folder)/\(id)-settings-\(mode).png")
        }
        try finish()
    }

    /// The page window with pages turned, moved, deleted and selected.
    private func capturePages(_ name: NSAppearance.Name, to path: String) throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: file) }
        try PagesWindowTests.pdf(pages: 24).write(to: file)
        let request = InputRequest.pages(of: file, title: "Edit pages", hint: "Your original stays as it is.")
        let pages = PagesWindow(request, request.pages!) { _, _ in }
        pageWindows.append(pages)
        let limit = Date().addingTimeInterval(10)
        while pages.list.pages.isEmpty, Date() < limit { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        pages.move(places: [7, 9], to: 1)
        pages.selected(places: [4])
        pages.perform(.right)
        pages.selected(places: [6])
        pages.perform(.delete)
        pages.grid.select([1, 2, 5])
        let content = pages.window.contentView!
        pages.window.contentView = nil
        let front = FloatingPanel(size: NSSize(width: 720, height: 600))
        front.appearance = NSAppearance(named: name)
        front.backgroundColor = .windowBackgroundColor
        front.contentView = content
        try capture(front, over: name == .aqua ? .light : .dark, to: path)
    }

    private var pageWindows: [AnyObject] = []
    private var crops: [CropWindow] = []

    private func captureAreas(_ name: NSAppearance.Name, to path: String) throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: file) }
        let helper = ConverterTestCase()
        try helper.makePDF(pages: ["Dear Zoë Miller,", "Regards, Zoe Miller"], picture: helper.grainyPicture(200), size: CGSize(width: 420, height: 300)).write(to: file)
        let request = InputRequest.areas(of: file, title: "Black out", hint: "Your original stays as it is.")
        let areas = AreasWindow(request, request.areas!) { _, _ in }
        pageWindows.append(areas)
        try show(areas, name, path) {
            areas.search.stringValue = "zoe miller"
            areas.searchChosen()
            self.wait { !areas.isSearching }
            areas.canvas.add([PageArea(index: 0, rect: CGRect(x: 0.1, y: 0.45, width: 0.3, height: 0.2))])
        }
    }

    private func captureSuggestions(_ name: NSAppearance.Name, to path: String) throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: file) }
        try PrivateDetailsTests.letter().write(to: file)
        let request = InputRequest.areas(of: file, title: "Black out", hint: "Your original stays as it is.")
        let areas = AreasWindow(request, request.areas!) { _, _ in }
        pageWindows.append(areas)
        try show(areas, name, path) {
            areas.suggestChosen()
            self.wait { !areas.isSearching }
            areas.suggestions.table.selectRowIndexes([0], byExtendingSelection: false)
        }
    }

    private func captureFilling(_ name: NSAppearance.Name, to path: String) throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: file) }
        try FillWindowTests.form().write(to: file)
        let request = InputRequest.filling(of: file, hint: "Your original stays as it is.")
        let fill = FillWindow(request, request.filling!) { _, _ in }
        pageWindows.append(fill)
        try show(fill, name, path) {
            self.wait { !fill.form.fields.isEmpty }
            (fill.form.controls[0] as! NSTextField).stringValue = "Sarah Johnson"
            for index in [2, 4] { (fill.form.controls[index] as! NSButton).performClick(nil) }
            let page = fill.canvas.frames[0]
            (fill.form.controls[6] as! NSTextField).stringValue = "Sarah Johnson"
            fill.canvas.write("Typed anywhere", letters: 14, at: CGPoint(x: page.midX, y: page.minY + page.height * 0.6), on: 0)
            fill.canvas.onWrite(CGPoint(x: page.midX, y: page.minY + page.height * 0.75), 0)
            fill.writing?.field.stringValue = "Being typed"
        }
    }

    private func captureSignature(_ name: NSAppearance.Name, _ step: String, to path: String) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), file = folder.appendingPathComponent("a.pdf")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try ConverterTestCase().makePDF(pages: ["Agreement"], size: CGSize(width: 420, height: 300)).write(to: file)
        let request = InputRequest.signature(on: file, hint: "Your original stays as it is.")
        let window = SignatureWindow(request, request.signature!, store: SignatureStore(folder: folder)) { _, _ in }
        pageWindows.append(window)
        try show(window, name, path) {
            window.pad.paper.strokes = [SignatureWindowTests.scribble]
            guard step == "place" else { return }
            window.pad.use.performClick(nil)
            window.perform(.add)
        }
    }

    private func wait(until done: () -> Bool) {
        let limit = Date().addingTimeInterval(10)
        while !done(), Date() < limit { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }

    /// Moves the contents to a window that can be off the screen. The file must still be there while `prepare` runs.
    private func captureCrop(_ name: NSAppearance.Name, isVideo: Bool, to path: String) throws {
        let picture = Self.lake(), request = InputRequest.crop(of: URL(fileURLWithPath: isVideo ? "/sailing.mov" : "/lake.jpg"), hint: "Drag the corners, or drag the frame to move it. Your original stays as it is.",
                                                               size: CGSize(width: isVideo ? 2400 : 3600, height: isVideo ? 1350 : 2400), length: isVideo ? 18.4 : nil) { _, _ in picture }
        let crop = CropWindow(request, request.crop!) { _, _ in }
        crops.append(crop)
        wait { crop.canvas.picture != nil }
        if isVideo {
            crop.moment.doubleValue = 7
            crop.momentChosen()
            crop.shapes.onPick(.portrait)
        } else {
            crop.ruler.onTurn(-2, false)
            let old = crop.canvas.model.frame
            crop.canvas.model.setFrame(old.insetBy(dx: old.width * 0.08, dy: old.height * 0.08))
            crop.canvas.onChange()
        }
        let content = crop.window.contentView!
        crop.window.contentView = nil
        let front = FloatingPanel(size: NSSize(width: 760, height: 740))
        front.appearance = NSAppearance(named: name)
        front.backgroundColor = .windowBackgroundColor
        front.contentView = content
        try capture(front, over: name == .aqua ? .light : .dark, to: path)
    }

    /// A made-up view: sky, hills, water and a sail.
    private static func lake() -> CGImage {
        let w = 1200.0, h = 800.0, context = CGContext(data: nil, width: Int(w), height: Int(h), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        func fill(_ r: Double, _ g: Double, _ b: Double, _ points: [(Double, Double)]) {
            context.setFillColor(CGColor(srgbRed: r, green: g, blue: b, alpha: 1))
            context.addLines(between: points.map { CGPoint(x: $0.0 * w, y: $0.1 * h) })
            context.fillPath()
        }
        fill(0.66, 0.80, 0.87, [(0, 0), (1, 0), (1, 1), (0, 1)])
        fill(0.54, 0.64, 0.68, [(0, 0.38), (0, 0.5), (0.2, 0.75), (0.4, 0.5), (0.58, 0.7), (0.8, 0.5), (1, 0.62), (1, 0.38)])
        fill(0.30, 0.46, 0.40, [(0, 0.38), (0, 0.48), (0.3, 0.52), (0.6, 0.45), (1, 0.5), (1, 0.38)])
        fill(0.36, 0.58, 0.66, [(0, 0), (1, 0), (1, 0.38), (0, 0.38)])
        fill(0.98, 0.96, 0.93, [(0.47, 0.6), (0.47, 0.33), (0.4, 0.33)])
        fill(0.90, 0.41, 0.29, [(0.48, 0.56), (0.48, 0.33), (0.54, 0.33)])
        fill(0.17, 0.23, 0.27, [(0.39, 0.31), (0.55, 0.31), (0.525, 0.26), (0.415, 0.26)])
        return context.makeImage()!
    }

    private func show(_ window: MarkWindow, _ name: NSAppearance.Name, _ path: String, prepare: () -> Void) throws {
        wait { window.isUsable }
        prepare()
        let content = window.window.contentView!
        window.window.contentView = nil
        let front = FloatingPanel(size: NSSize(width: 760, height: 680))
        front.appearance = NSAppearance(named: name)
        front.backgroundColor = .windowBackgroundColor
        front.contentView = content
        try capture(front, over: name == .aqua ? .light : .dark, to: path)
    }

    /// Degrees clockwise from the top, and distance from the centre.
    private func point(_ wheel: WheelView, _ degrees: Double, _ distance: Double) {
        let a = degrees * .pi / 180
        wheel.pointForTesting(CGPoint(x: sin(a) * distance, y: cos(a) * distance))
    }

    private static let twelve: [WheelOption] = ([
        ("JPG", "photo", .convert), ("PNG", "photo.on.rectangle", .convert), ("Text", "text.alignleft", .convert),
        ("Word", "doc.richtext", .convert), ("Markdown", "number", .convert),
        ("Split", "scissors", .pages), ("2 per page", "rectangle.split.1x2", .pages), ("4 per page", "rectangle.split.2x2", .pages),
        ("Merge", "square.stack.3d.up", .pages),
        ("Smaller", "arrow.down.right.and.arrow.up.left", .tools), ("Searchable", "text.magnifyingglass", .tools), ("Password", "lock", .tools),
    ] as [(String, String, WheelGroup)]).enumerated().map { WheelOption(id: "o\($0)", title: $1.0, symbol: $1.1, order: $0, group: $1.2) }

    private enum Background { case light, dark, stripes, desk, night; static let allCases = [light, dark, stripes] }

    private final class BackgroundView: NSView {
        var kind = Background.light
        override func draw(_ dirtyRect: NSRect) {
            (kind == .dark ? NSColor(white: 0.08, alpha: 1) : .white).setFill()
            bounds.fill()
            if kind == .desk || kind == .night {
                let colors = kind == .desk ? [(0.80, 0.84, 0.88), (0.60, 0.68, 0.76)] : [(0.20, 0.23, 0.28), (0.09, 0.10, 0.13)]
                NSGradient(colors: colors.map { NSColor(srgbRed: $0.0, green: $0.1, blue: $0.2, alpha: 1) })?.draw(in: bounds, angle: -60)
            }
            guard kind == .stripes else { return }
            for (i, color) in [NSColor.systemRed, .black, .systemYellow, .systemTeal, .white, .systemPurple].enumerated() {
                color.setFill()
                for k in 0..<4 { NSRect(x: CGFloat(i + k * 6) * 24, y: 0, width: 24, height: bounds.height).fill() }
            }
        }
    }

    private var pending: [(front: NSWindow, back: NSWindow, path: String)] = []

    private var questions: [InputWindow] = []

    private func capture(_ view: NSView, over background: Background, to path: String) throws {
        let front = FloatingPanel(size: view.frame.size)
        front.contentView = view
        front.hasShadow = !(view is WheelView)  // As in WheelPanel.
        try capture(front, over: background, to: path)
    }

    private func capture(_ front: NSWindow, over background: Background, to path: String) throws {
        let size = NSSize(width: front.frame.width + 40, height: front.frame.height + 40)
        let origin = NSPoint(x: -9000 + CGFloat(pending.count % 6) * 480, y: -9000 + CGFloat(pending.count / 6) * 480)
        let back = NSWindow(contentRect: NSRect(origin: origin, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        let backView = BackgroundView(frame: NSRect(origin: .zero, size: size))
        backView.kind = background
        back.contentView = backView
        back.isReleasedWhenClosed = false
        front.setFrameOrigin(NSPoint(x: origin.x + 20, y: origin.y + 20))
        back.orderFrontRegardless()
        front.orderFrontRegardless()
        pending.append((front, back, path))
    }

    /// All windows settle together, then each pair is captured.
    private func finish() throws {
        defer {
            pending.forEach { $0.front.orderOut(nil); $0.back.orderOut(nil) }
            pending = []
        }
        RunLoop.main.run(until: Date().addingTimeInterval(1.5))
        // Newer SDKs hide this function from Swift, but the system still provides it.
        typealias Capture = @convention(c) (CGRect, CFArray, CGWindowImageOption) -> Unmanaged<CGImage>?
        let symbol = try XCTUnwrap(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImageFromArray"))
        for (front, back, path) in pending {
        var ids: [UnsafeRawPointer?] = [front, back].map { UnsafeRawPointer(bitPattern: UInt($0.windowNumber)) }
        let list = try XCTUnwrap(CFArrayCreate(nil, &ids, ids.count, nil))
        let image = try XCTUnwrap(unsafeBitCast(symbol, to: Capture.self)(.null, list, [.bestResolution])).takeRetainedValue()
        try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
        }
    }
}
