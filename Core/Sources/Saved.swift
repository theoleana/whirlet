import Foundation

/// Something a drop created, remembered well enough to recognise it later.
public struct SavedItem: Equatable {
    /// Which file on which disk, and what state it was in when it was saved.
    struct Stamp: Equatable {
        let disk: Int32, number: UInt64, isFolder: Bool
        let size: Int64, seconds: Int, nanoseconds: Int

        /// Nil if there is nothing at this path. Doesn't follow links.
        init?(_ url: URL) {
            var info = stat()
            guard lstat(url.path, &info) == 0 else { return nil }
            disk = info.st_dev
            number = info.st_ino
            isFolder = info.st_mode & S_IFMT == S_IFDIR
            // A folder changes whenever something is added to it, so there only the identity counts.
            size = isFolder ? 0 : info.st_size
            seconds = isFolder ? 0 : info.st_mtimespec.tv_sec
            nanoseconds = isFolder ? 0 : info.st_mtimespec.tv_nsec
        }
    }

    public let url: URL
    let stamp: Stamp
    /// What the app put into a folder it made.
    var contents: [SavedItem] = []

    init?(_ url: URL, contents: [SavedItem] = []) {
        guard let stamp = Stamp(url) else { return nil }
        self.url = url
        self.stamp = stamp
        self.contents = contents
    }

    /// With everything that is in it now, for a folder that the app copied.
    init?(withContents url: URL) {
        self.init(url)
        guard stamp.isFolder else { return }
        contents = ((try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []).compactMap { SavedItem(withContents: url.appendingPathComponent($0, isDirectory: false)) }
    }

    var fileCount: Int { stamp.isFolder ? contents.reduce(0) { $0 + $1.fileCount } : 1 }

    /// True if this is as the app left it. For a folder, also everything in it, with nothing added; missing files are fine.
    var isUntouched: Bool {
        guard state == .same else { return false }
        guard stamp.isFolder else { return true }
        guard let inside = try? FileManager.default.contentsOfDirectory(atPath: url.path) else { return false }
        let own = Dictionary(contents.map { ($0.url.lastPathComponent, $0) }, uniquingKeysWith: { first, _ in first })
        // Finder writes .DS_Store by itself when a folder is opened.
        return inside.allSatisfy { $0 == ".DS_Store" && own[$0] == nil || own[$0]?.isUntouched == true }
    }

    /// True if this very file, as it was saved, is at `file`.
    public func isFile(at file: URL) -> Bool {
        url.lastPathComponent == file.lastPathComponent && url.resolvingSymlinksInPath().path == file.resolvingSymlinksInPath().path && state == .same
    }

    enum State { case same, changed, gone }
    var state: State {
        guard let now = Stamp(url) else { return .gone }
        return now == stamp ? .same : .changed
    }
}

/// Takes back what one drop created, by moving it to the Trash. Anything that isn't exactly as the app left it stays.
public struct UndoRecord {
    let items: [SavedItem]

    /// Nil if the drop created nothing.
    public init?(_ items: [SavedItem]) {
        guard !items.isEmpty else { return nil }
        self.items = items
    }

    /// Such as "photo.pdf" or "photo.pdf and 2 more".
    public var name: String {
        let first = items[0].url.lastPathComponent
        return items.count == 1 ? first : "\(first) and \(items.count - 1) more"
    }

    /// `rest` is what the Trash refused, so that it can be tried again.
    public func undo(trash: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }) -> (feedback: Feedback, rest: UndoRecord?) {
        var moved: [String] = [], problems: [String] = [], rest: [SavedItem] = []

        func take(_ item: SavedItem, _ name: String) {
            do {
                try trash(item.url)
                moved.append(name)
            } catch {
                problems.append("\(name) couldn't be moved to the Trash: \(error.localizedDescription)")
                rest.append(item)
            }
        }
        func explain(_ state: SavedItem.State, _ name: String) {
            problems.append(state == .gone ? "\(name) was already moved, renamed or deleted." : "\(name) was changed since, so it stays.")
        }

        for item in items {
            let name = item.url.lastPathComponent
            guard item.state == .same else { explain(item.state, name); continue }
            guard item.stamp.isFolder else { take(item, name); continue }

            guard (try? FileManager.default.contentsOfDirectory(atPath: item.url.path)) != nil else {
                problems.append("The folder “\(name)” couldn't be read, so it stays.")
                continue
            }
            if item.isUntouched { take(item, name); continue }
            func takeContents(_ folder: SavedItem, _ path: String) {
                for inner in folder.contents where inner.state == .same {
                    let path = "\(path)/\(inner.url.lastPathComponent)"
                    if inner.isUntouched { take(inner, path) } else if inner.stamp.isFolder { takeContents(inner, path) }
                }
            }
            takeContents(item, name)
            problems.append("The folder “\(name)” stays, because something in it was added or changed.")
        }

        let title = moved.isEmpty ? "Nothing was undone" : moved.count == 1 ? "Moved \(moved[0]) to the Trash" : "Moved \(moved.count) items to the Trash"
        if problems.count > 5 { problems = problems.prefix(4) + ["…and \(problems.count - 4) more"] }
        return (Feedback(title: title, details: problems, isFailure: !problems.isEmpty), UndoRecord(rest))
    }
}
