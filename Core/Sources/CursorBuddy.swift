import Foundation

/// Where the folder wheel shows the apps that are open, as the owner chose in Settings.
public enum OpenAppsPlace: String, CaseIterable, Sendable {
    case below, beside, off

    public var title: String {
        switch self {
        case .below: "Below the wheel"
        case .beside: "Beside the wheel"
        case .off: "Off"
        }
    }
}

/// What becomes of something that was copied and then converted.
public enum CopiedResult: String, CaseIterable, Sendable {
    case file, paste, off

    public var title: String {
        switch self {
        case .file: "Save as a file"
        case .paste: "Ready to paste"
        case .off: "Off"
        }
    }
}

extension AppSettings {
    /// On from the start for owners who use the folder wheel. For others it would take keys that they never asked for.
    public var openAppsPlace: OpenAppsPlace {
        get { strings("OpenApps").first.flatMap(OpenAppsPlace.init) ?? (favouriteFolders.isEmpty ? .off : .below) }
        set { store([newValue.rawValue], "OpenApps") }
    }

    public var copiedResult: CopiedResult {
        get { strings("CopiedResult").first.flatMap(CopiedResult.init) ?? .file }
        set { store([newValue.rawValue], "CopiedResult") }
    }

    /// The folder wheel has something to show, so its shortcut is in use.
    public var hasFolderWheel: Bool { !favouriteFolders.isEmpty || openAppsPlace != .off }
}

extension WheelOption {
    /// What was copied in any app, on the folder wheel.
    public static let copied = WheelOption(id: "copied", title: "Copied", symbol: "doc.on.clipboard", order: 8800, group: .folders)
    /// Instead of an empty folder wheel.
    public static let addFolders = WheelOption(id: "add-folders", title: "Add folders", symbol: "folder.badge.plus", order: 8000, group: .folders)
}
