import Foundation

/// The owner's favourite folders, as they appear on the wheel. Nothing here looks at the disk: a folder on a
/// sleeping network disk must not hold up the wheel.
public enum FavouriteFolders {
    /// As many as one ring can show.
    public static let limit = WheelMenu.ringLimit
    private static let mark = "folder:", copyMark = "folder-copy:"

    /// A drop on a folder in `copying` leaves the original where it is.
    public static func options(_ folders: [URL], copying: Set<String> = []) -> [WheelOption] {
        let names = folders.map(\.lastPathComponent)
        return folders.enumerated().map { place, folder in
            // Two called "Photos": say where each of them is.
            let isShared = names.filter { $0 == names[place] }.count > 1, parent = folder.deletingLastPathComponent().lastPathComponent
            return WheelOption(id: (copying.contains(folder.path) ? copyMark : mark) + folder.path, title: short(isShared && parent != "/" ? "\(parent)/\(names[place])" : names[place]), symbol: symbol(folder), order: 8000 + place, group: .folders)
        }
    }

    /// The folder that this option stands for, or nil if it is something else.
    public static func folder(_ option: WheelOption) -> URL? {
        [mark, copyMark].first { option.id.hasPrefix($0) }.map { URL(fileURLWithPath: String(option.id.dropFirst($0.count)), isDirectory: true) }
    }

    /// True if this is a folder that gets copies.
    public static func copies(_ option: WheelOption) -> Bool { option.id.hasPrefix(copyMark) }

    /// Longer names wouldn't fit in a slice.
    static func short(_ name: String) -> String { name.count <= 15 ? name : "\(name.prefix(8))…\(name.suffix(6))" }

    public static func symbol(_ folder: URL) -> String {
        let known: [(FileManager.SearchPathDirectory, String)] = [(.desktopDirectory, "menubar.dock.rectangle"), (.downloadsDirectory, "arrow.down.circle"), (.documentDirectory, "doc"),
                                                                  (.picturesDirectory, "photo.on.rectangle"), (.musicDirectory, "music.note"), (.moviesDirectory, "film")]
        return known.first { FileManager.default.urls(for: $0.0, in: .userDomainMask).first?.path == folder.path }?.1 ?? "folder"
    }
}

extension AppSettings {
    public var favouriteFolders: [URL] {
        get {
            var seen: Set<String> = []
            let paths = (strings("FavouriteFolders")).filter { $0.hasPrefix("/") && seen.insert($0).inserted }
            return paths.prefix(FavouriteFolders.limit).map { URL(fileURLWithPath: $0, isDirectory: true) }
        }
        set {
            store(newValue.map(\.path), "FavouriteFolders")
            foldersThatCopy.formIntersection(newValue.map(\.path))
        }
    }

    /// The paths of the favourite folders that get a copy. Files are moved into the others.
    public var foldersThatCopy: Set<String> {
        get { Set(strings("FavouriteFoldersThatCopy")) }
        set { store(newValue.sorted(), "FavouriteFoldersThatCopy") }
    }
}

extension InputRequest {
    /// Shown once, before the first move.
    public static func moving(_ files: [URL], to folder: URL) -> InputRequest {
        let place = folder.lastPathComponent, one = files.count == 1, from = Set(files.map { $0.deletingLastPathComponent().path })
        let what = one ? files[0].lastPathComponent : "These \(files.count) items", home = from.count == 1 ? files[0].deletingLastPathComponent().lastPathComponent : "where they are now"
        return InputRequest(title: "Move to \(place)?",
                            hint: "\(what) \(one ? "leaves" : "leave") \(home) and \(one ? "goes" : "go") into \(place). No copy stays behind.\n\nYou can put \(one ? "it" : "them") back with Undo in the menu bar. You'll only see this message once.",
                            confirm: false, button: "Move", check: { _ in nil }, isAgreement: true)
    }
}
