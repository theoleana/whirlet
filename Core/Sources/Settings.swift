import CoreGraphics
import Foundation
import UniformTypeIdentifiers

/// The kinds of files that people tell apart, for the settings.
public enum FileKind: String, CaseIterable, Codable, Sendable {
    case photo, video, sound, pdf, document
    /// Folders, and types that no converter names.
    case other

    public var title: String {
        switch self {
        case .photo: return "Photos"
        case .video: return "Videos"
        case .sound: return "Sound"
        case .pdf: return "PDFs"
        case .document: return "Documents and text"
        case .other: return "Folders and other files"
        }
    }

    /// For the middle of a sentence.
    var words: String { self == .pdf ? title : title.lowercased() }

    /// Types that macOS itself doesn't know.
    private static let others: [String: FileKind] = [
        "mkv": .video, "webm": .video, "flv": .video, "wmv": .video, "avi": .video, "mts": .video, "m2ts": .video,
        "ogg": .sound, "oga": .sound, "opus": .sound, "flac": .sound, "wma": .sound, "amr": .sound, "caf": .sound, "m4b": .sound,
        "ts": .document,  // TypeScript here; macOS says video.
        "exs": .document,  // Elixir here; a Mac with Logic says sound.
    ]

    public init(type: String) {
        let type = type.lowercased()
        if type == "pdf" { self = .pdf; return }
        if let known = Self.others[type] { self = known; return }
        guard let found = UTType(filenameExtension: type) else { self = .document; return }
        self = found.conforms(to: .image) ? .photo : found.conforms(to: .audio) ? .sound : found.conforms(to: .audiovisualContent) ? .video : .document
    }
}

/// Options switched off in the settings, for each kind of file. Only what is off is stored, so new options start out on.
public struct HiddenOptions: Equatable {
    /// Such as "video/gif".
    public private(set) var keys: Set<String>
    public init(_ keys: Set<String> = []) { self.keys = keys }

    public func contains(_ option: WheelOption, for kind: FileKind) -> Bool { keys.contains("\(kind.rawValue)/\(option.id)") }
    public mutating func set(_ option: WheelOption, for kind: FileKind, hidden: Bool) {
        if hidden { keys.insert("\(kind.rawValue)/\(option.id)") } else { keys.remove("\(kind.rawValue)/\(option.id)") }
    }
    /// Forgets an option that no longer exists.
    public mutating func forget(_ option: String) { keys = keys.filter { !$0.hasSuffix("/\(option)") } }
}

/// Which options come first on the wheel: starred ones, then the most used, then the usual order.
public struct WheelRanking: Equatable {
    public var starred: Set<String>
    /// How often each option was used. Empty if the owner doesn't want them counted.
    public var uses: [String: Int]

    public init(starred: Set<String> = [], uses: [String: Int] = [:]) {
        self.starred = starred
        self.uses = uses
    }

    /// `options` in the usual order, which also settles ties.
    public func sorted(_ options: [WheelOption]) -> [WheelOption] {
        func rank(_ place: Int, _ option: WheelOption) -> (Int, Int, Int) { (starred.contains(option.id) ? 0 : 1, -(uses[option.id] ?? 0), place) }
        return options.enumerated().sorted { rank($0.offset, $0.element) < rank($1.offset, $1.element) }.map(\.element)
    }
}

/// What the owner chose. Anything missing or damaged counts as not chosen.
public final class AppSettings {
    private let defaults: UserDefaults
    /// Tests must pass their own defaults, never the standard ones.
    public init(_ defaults: UserDefaults) { self.defaults = defaults }

    /// Where results go; nil means beside each original.
    public var saveFolder: URL? {
        get {
            guard let path = defaults.object(forKey: "SaveFolder") as? String, path.hasPrefix("/") else { return nil }
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        set { defaults.set(newValue?.path, forKey: "SaveFolder") }
    }

    /// New files in here are converted by themselves; nil means that is off.
    public var watchedFolder: URL? {
        get {
            guard let path = defaults.object(forKey: "WatchedFolder") as? String, path.hasPrefix("/") else { return nil }
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        set { defaults.set(newValue?.path, forKey: "WatchedFolder") }
    }

    /// The ID of the option for each kind of file in the watched folder.
    public var watchedOptions: [FileKind: String] {
        get {
            let stored = (defaults.dictionary(forKey: "WatchedOptions") ?? [:]).compactMap { key, value in FileKind(rawValue: key).flatMap { kind in (value as? String).map { (kind, $0) } } }
            return Dictionary(stored, uniquingKeysWith: { first, _ in first })
        }
        set { defaults.set(Dictionary(uniqueKeysWithValues: newValue.map { ($0.key.rawValue, $0.value) }), forKey: "WatchedOptions") }
    }

    /// The ID of the colour theme; nil means the usual one.
    public var theme: String? {
        get { defaults.object(forKey: "Theme") as? String }
        set { defaults.set(newValue, forKey: "Theme") }
    }

    /// The owner's own colour, such as "2E7D5B". Kept while another theme is in use.
    public var ownColor: String? {
        get { defaults.object(forKey: "OwnColor") as? String }
        set { defaults.set(newValue, forKey: "OwnColor") }
    }

    public var hidden: HiddenOptions {
        get { HiddenOptions(Set((defaults.object(forKey: "HiddenOptions") as? [Any] ?? []).compactMap { $0 as? String })) }
        set { defaults.set(newValue.keys.sorted(), forKey: "HiddenOptions") }
    }

    /// The IDs of the starred options.
    public var starred: Set<String> {
        get { Set((defaults.object(forKey: "StarredOptions") as? [Any] ?? []).compactMap { $0 as? String }) }
        set { defaults.set(newValue.sorted(), forKey: "StarredOptions") }
    }

    /// Whether to count how often each option is used. The numbers never leave this Mac.
    public var countsUses: Bool {
        get { defaults.object(forKey: "CountsUses") as? Bool ?? true }
        set {
            defaults.set(newValue, forKey: "CountsUses")
            if !newValue { uses = [:] }
        }
    }

    public var uses: [String: Int] {
        get { countsUses ? (defaults.dictionary(forKey: "Uses") ?? [:]).compactMapValues { $0 as? Int } : [:] }
        set { if newValue.isEmpty { defaults.removeObject(forKey: "Uses") } else { defaults.set(newValue, forKey: "Uses") } }
    }

    /// True once the owner has agreed that a drop on a favourite folder moves files.
    public var knowsAboutMoving: Bool {
        get { defaults.object(forKey: "KnowsAboutMoving") as? Bool ?? false }
        set { defaults.set(newValue, forKey: "KnowsAboutMoving") }
    }

    /// True once text was read in a picture or scan. Then it is worth having macOS's text reader ready.
    public var readsText: Bool {
        // Older versions didn't store it, but they counted.
        get { defaults.object(forKey: "ReadsText") as? Bool ?? ["text", "searchable"].contains { uses[$0, default: 0] > 0 } }
        set { defaults.set(newValue, forKey: "ReadsText") }
    }

    /// The version of macOS and of this app that macOS last prepared its text reader for.
    public var textReaderReadyFor: String? {
        get { defaults.object(forKey: "TextReaderReadyFor") as? String }
        set { defaults.set(newValue, forKey: "TextReaderReadyFor") }
    }

    /// Opens the favourite folders from anywhere: a key code and the keys held with it, as the system counts them.
    /// Nil means never changed; an empty list means switched off.
    public var folderKeys: [Int]? {
        get { defaults.object(forKey: "FolderKeys") as? [Int] }
        set { defaults.set(newValue, forKey: "FolderKeys") }
    }

    /// What the owner changed about converters, such as "audio-to-mp3/quality": "best". Only what differs from the usual.
    public var converterSettings: [String: String] {
        get { (defaults.dictionary(forKey: "ConverterSettings") ?? [:]).compactMapValues { $0 as? String } }
        set { if newValue.isEmpty { defaults.removeObject(forKey: "ConverterSettings") } else { defaults.set(newValue, forKey: "ConverterSettings") } }
    }

    /// The owner's own shortcut for the files selected in Finder, stored like `folderKeys`. Nil means the one that macOS has.
    public var fileKeys: [Int]? {
        get { defaults.object(forKey: "FileKeys") as? [Int] }
        set { defaults.set(newValue, forKey: "FileKeys") }
    }

    /// Hold the shortcut, point at a favourite folder and let go to open it.
    public var letGoOpens: Bool {
        get { defaults.object(forKey: "LetGoOpens") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "LetGoOpens") }
    }

    func strings(_ key: String) -> [String] { (defaults.object(forKey: key) as? [Any] ?? []).compactMap { $0 as? String } }
    func store(_ strings: [String], _ key: String) { defaults.set(strings, forKey: key) }

    public func countUse(of option: WheelOption) { if countsUses { uses[option.id, default: 0] += 1 } }
}

/// A setting together with the converter that it belongs to.
public struct OwnedSetting: Equatable, Identifiable {
    /// What it is stored under, such as "audio-to-mp3/quality".
    public let id: String
    public let setting: ConverterSetting
    /// The kinds of files that it is used for. The same converter may appear under several.
    public let kinds: [FileKind]

    public func choice(in stored: [String: String]) -> String { setting.valid(stored[id]) }

    /// The words below the choices, or nil.
    public var note: String? {
        let shared = kinds.count > 1 ? "Used for \(ListFormatter.localizedString(byJoining: kinds.map(\.words)))." : nil
        let words = [setting.note, shared].compactMap { $0 }
        return words.isEmpty ? nil : words.joined(separator: " ")
    }
}

extension Catalog {
    /// What can be changed about an option for one kind of file. "Compress" is another converter for PDFs than for videos.
    public func settings(of option: WheelOption, for kind: FileKind) -> [OwnedSetting] {
        func kinds(_ info: ConverterInfo) -> [FileKind] {
            FileKind.allCases.filter { kind in info.accepts.contains { FileKind(type: $0) == kind } || (info.acceptsAnyFile && kind != .other) || (info.isBroad && kind == .other) }
        }
        return converters.map(\.info).filter { $0.option.id == option.id && kinds($0).contains(kind) }.flatMap { info in
            info.settings.map { OwnedSetting(id: "\(info.id)/\($0.id)", setting: $0, kinds: kinds(info)) }
        }
    }

    /// The option under the name that fits what the owner chose, such as "3x speed" instead of "2x speed".
    public func named(_ option: WheelOption, _ stored: [String: String]) -> WheelOption { Self.named(option, converters, stored) }

    static func named(_ option: WheelOption, _ converters: [any Converter], _ stored: [String: String]) -> WheelOption {
        for info in converters.map(\.info) where info.option.id == option.id {
            for setting in info.settings {
                let chosen = setting.valid(stored["\(info.id)/\(setting.id)"])
                if let title = setting.choices.first(where: { $0.id == chosen })?.wheelTitle { return option.named(title) }
            }
        }
        return option
    }

    /// Everything the wheel can offer, for each kind of file, in wheel order.
    public var choices: [(kind: FileKind, options: [WheelOption])] {
        let broad = Set(converters.map(\.info).filter(\.isBroad).map(\.option.id)), anyFile = Set(converters.map(\.info).filter(\.acceptsAnyFile).map(\.option.id))
        return FileKind.allCases.compactMap { kind in
            let named = Set(converters.map(\.info).filter { $0.accepts.contains { FileKind(type: $0) == kind } }.map(\.option.id))
            let ids = kind == .other ? broad : named.isEmpty ? [] : named.union(anyFile)
            return ids.isEmpty ? nil : (kind, options.filter { ids.contains($0.id) || extras.contains($0) })
        }
    }

    /// What can run by itself, for the watched folder: options for one file that ask nothing. `choices` without the others.
    public var unattended: [(kind: FileKind, options: [WheelOption])] {
        // Whether a PDF tool asks can depend on the PDF, so it gets a real one.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Whirlet sample \(UUID().uuidString)"), pdf = folder.appendingPathComponent("sample.pdf")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        if let context = CGContext(pdf as CFURL, mediaBox: nil, nil) {
            context.beginPDFPage(nil)
            context.endPDFPage()
            context.closePDF()
        }
        return choices.filter { $0.kind != .other }.compactMap { kind, options in
            let quiet = options.filter { !extras.contains($0) }.filter { option in
                converters.filter { $0.info.option.id == option.id }.allSatisfy { converter in
                    if let combining = converter as? any CombiningConverter, !combining.fits(1) { return false }
                    // Otherwise asked about files that aren't there: what wants an answer, or must look into the file first, is left out.
                    let types = converter.info.accepts.filter { FileKind(type: $0) == kind }
                    let samples = (types.isEmpty ? ["sample"] : types.sorted()).map { $0 == "pdf" ? pdf : URL(fileURLWithPath: "/nowhere/sample.\($0)") }
                    return samples.allSatisfy { sample in
                        do { return try converter.input(for: [sample]) == nil } catch { return false }
                    }
                }
            }
            return quiet.isEmpty ? nil : (kind, quiet)
        }
    }

    /// Why the wheel would be empty although there are converters for these files, or nil.
    public func allHidden(for files: [URL], hiding hidden: HiddenOptions) -> Feedback? {
        guard options(for: files, hiding: hidden).isEmpty, !options(for: files).isEmpty else { return nil }
        let all = Set(files.map(kind(of:))), kinds = all.count > 1 && !choices.contains { $0.kind == .other } ? all.subtracting([.other]) : all
        let what = kinds.count == 1 ? kinds.first!.words : "these files"
        return Feedback(title: "Nothing to choose for \(what)", details: ["All choices are turned off. Turn some on under Settings in the menu bar icon."])
    }
}
