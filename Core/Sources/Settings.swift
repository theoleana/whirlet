import Foundation
import UniformTypeIdentifiers

/// The kinds of files that people tell apart, for the settings.
public enum FileKind: String, CaseIterable, Sendable {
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

    public var hidden: HiddenOptions {
        get { HiddenOptions(Set((defaults.object(forKey: "HiddenOptions") as? [Any] ?? []).compactMap { $0 as? String })) }
        set { defaults.set(newValue.keys.sorted(), forKey: "HiddenOptions") }
    }
}

extension Catalog {
    /// Everything the wheel can offer, for each kind of file, in wheel order.
    public var choices: [(kind: FileKind, options: [WheelOption])] {
        let broad = Set(converters.map(\.info).filter(\.isBroad).map(\.option.id)), anyFile = Set(converters.map(\.info).filter(\.acceptsAnyFile).map(\.option.id))
        return FileKind.allCases.compactMap { kind in
            let named = Set(converters.map(\.info).filter { $0.accepts.contains { FileKind(type: $0) == kind } }.map(\.option.id))
            let ids = kind == .other ? broad : named.isEmpty ? [] : named.union(anyFile)
            return ids.isEmpty ? nil : (kind, options.filter { ids.contains($0.id) })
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
