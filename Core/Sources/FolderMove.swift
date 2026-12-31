import Foundation

/// Something that Undo in the menu can take back.
public protocol Undoable {
    /// Such as "photo.pdf" or "photo.pdf and 2 more".
    var name: String { get }
    /// What Undo would do, in a sentence.
    var explanation: String { get }
    /// `rest` is what didn't work, so that it can be tried again.
    func takeBack() -> (feedback: Feedback, rest: Undoable?)
}

/// Moves files into a favourite folder, or copies them if the owner chose that for the folder. Together with `FileBin`,
/// the only place where the app moves a file that it didn't make itself.
///
/// Nothing is ever overwritten: the system itself refuses to use a name that is taken. On the same disk a move is a single step,
/// so a file is always in one place or the other. To another disk it is copied and checked first, and then the original goes to the Trash.
/// A copy never touches the original.
public struct FolderMove {
    public struct Moved {
        public let from: URL, to: URL
        let stamp: SavedItem.Stamp
        /// It came from another disk, so there is still an original in the Trash.
        let wasCopied: Bool
        /// It was copied, but the original couldn't be put in the Trash.
        let isOriginalLeft: Bool
        /// It is in the Mac's Bin.
        var isBinned = false
    }

    public let folder: URL
    /// Copies instead of moving.
    public let keepsOriginal: Bool
    /// Replaced in tests.
    var trash: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }
    /// Pretends that every folder is on another disk.
    var alwaysCopies = false
    /// Pretends that the disk can't rename without the danger of overwriting.
    var lacksExclusiveRename = false
    /// Called when the copy is finished, before it is checked.
    var afterCopying: () -> Void = {}

    public init(to folder: URL, keepsOriginal: Bool = false) { (self.folder, self.keepsOriginal) = (folder, keepsOriginal) }

    private struct Problem: Error { let code: Int32 }

    /// Call it off the main thread. One failure never stops the others.
    public func run(_ files: [URL], job: Job = Job()) -> (feedback: Feedback, record: Undoable?) {
        var moved: [Moved] = [], problems: [String] = [], isStopped = false
        for file in files {
            switch ConversionError.catching({ try move(file, job: job) }) {
            case .success(let item): moved.append(item)
            case .failure(.cancelled): isStopped = true
            case .failure(let error): problems.append("\(file.lastPathComponent): \(error.message)")
            }
            if isStopped { break }
        }
        let place = folder.lastPathComponent, title: String, done = keepsOriginal ? "Copied" : "Moved"
        if isStopped { title = "Stopped" } else if moved.isEmpty { title = "Couldn't \(keepsOriginal ? "copy" : "move") \(files.count == 1 ? "this" : "these \(files.count) items")" } else if moved.count < files.count {
            title = "\(done) \(moved.count) of \(files.count) items to \(place)"
        } else { title = moved.count == 1 ? "\(done) \(files[0].lastPathComponent) to \(place)" : "\(done) \(moved.count) items to \(place)" }
        var details = problems
        if isStopped { details.append(moved.isEmpty ? "Nothing was \(done.lowercased())." : "\(moved.count) of \(files.count) items were already \(done.lowercased()).") }
        for item in moved where item.from.lastPathComponent != item.to.lastPathComponent {
            details.append("\(place) already has a \(item.from.lastPathComponent), so this one is now \(item.to.lastPathComponent).")
        }
        let left = moved.filter(\.isOriginalLeft)
        left.forEach { details.append("\($0.from.lastPathComponent) was copied, but the original couldn't be put in the Trash, so it's still there.") }
        if moved.contains(where: { $0.wasCopied && !$0.isOriginalLeft }) { details.append("It's on another disk, so the original is in the Trash.") }
        if details.count > 5 { details = details.prefix(4) + ["…and \(details.count - 4) more"] }
        // Undo puts a copy in the Trash, unless it was changed since.
        let record: Undoable? = keepsOriginal ? UndoRecord(moved.compactMap { SavedItem(withContents: $0.to) }) : MoveRecord(moved)
        return (Feedback(title: title, details: details, isFailure: !problems.isEmpty || !left.isEmpty), record)
    }

    /// Moves or copies one file or folder. Links stay links.
    func move(_ file: URL, as wanted: String? = nil, job: Job, isReturning: Bool = false) throws -> Moved {
        if job.isCancelled { throw ConversionError.cancelled }
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isFolder), isFolder.boolValue else { throw ConversionError.folderMissing(folder.lastPathComponent) }
        guard let before = SavedItem.Stamp(file) else { throw ConversionError.missing }
        let source = file.deletingLastPathComponent().resolvingSymlinksInPath().appendingPathComponent(file.lastPathComponent), target = folder.resolvingSymlinksInPath()
        let home = SavedItem.Stamp(source.deletingLastPathComponent()), there = SavedItem.Stamp(target)
        guard home == nil || home != there else { throw ConversionError.alreadyThere(folder.lastPathComponent) }
        guard !before.isFolder || !(target.path + "/").hasPrefix(source.path + "/") else { throw ConversionError.intoItself }
        guard (try? source.resourceValues(forKeys: [.isVolumeKey]))?.isVolume != true else { throw ConversionError.wholeDisk(verb) }
        guard keepsOriginal || isReturning || !Self.belongsToAnApp(source) else { throw ConversionError.belongsToAnApp }

        let name = wanted ?? file.lastPathComponent
        // "Notes 1.2" is a folder without an ending, but "Pages.app" has one.
        let hasEnding = !before.isFolder || (try? source.resourceValues(forKeys: [.isPackageKey]))?.isPackage == true
        func done(_ to: URL, copied: Bool, left: Bool = false) throws -> Moved {
            guard let stamp = SavedItem.Stamp(to) else { throw ConversionError.cannot(verb, "it disappeared") }
            return Moved(from: file, to: to, stamp: stamp, wasCopied: copied, isOriginalLeft: left)
        }
        do {
            if !alwaysCopies, !keepsOriginal {
                do { return try done(place(source, isFolder: before.isFolder, name: name, hasEnding: hasEnding), copied: false) } catch let problem as Problem where problem.code == EXDEV {}
            }
            if !keepsOriginal, Self.isLocked(source) { throw ConversionError.cannot(verb, "it's locked") }
            let copied = try copy(source, name: name, hasEnding: hasEnding, isFolder: before.isFolder, job: job)
            if keepsOriginal { return try done(copied, copied: false) }
            do { try trash(source) } catch { return try done(copied, copied: true, left: true) }
            return try done(copied, copied: true)
        } catch let problem as Problem {
            throw ConversionError.cannot(verb, !keepsOriginal && Self.isLocked(source) ? "it's locked" : String(cString: strerror(problem.code)))
        }
    }

    private var verb: String { keepsOriginal ? "copied" : "moved" }
    static func isLocked(_ file: URL) -> Bool { (try? file.resourceValues(forKeys: [.isUserImmutableKey]))?.isUserImmutable == true }

    /// Files inside a photo library or another app's own storage. Taking one out could damage what that app keeps.
    static func belongsToAnApp(_ file: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> Bool {
        let library = home.resolvingSymlinksInPath().path + "/Library/"
        if file.path.hasPrefix(library) {
            // iCloud Drive and other cloud folders are ordinary folders to everybody.
            return !["Mobile Documents/", "CloudStorage/"].contains { file.path.hasPrefix(library + $0) }
        }
        var parent = file.deletingLastPathComponent()
        while parent.pathComponents.count > 1 {
            if (try? parent.resourceValues(forKeys: [.isPackageKey]))?.isPackage == true { return true }
            parent = parent.deletingLastPathComponent()
        }
        return false
    }

    // MARK: One step on the same disk

    /// Gives `item` the first free name in the folder.
    private func place(_ item: URL, isFolder: Bool, name: String, hasEnding: Bool) throws -> URL {
        let named = URL(fileURLWithPath: "/" + name, isDirectory: false)
        let ending = hasEnding && !named.pathExtension.isEmpty ? "." + named.pathExtension : "", base = String(name.dropLast(ending.count))
        for number in 1...9999 {
            let target = folder.appendingPathComponent(number == 1 ? name : Job.fileName(base, ending: " \(number)\(ending)"), isDirectory: false)
            do {
                try rename(item, to: target, isFolder: isFolder)
                return target
            } catch let problem as Problem where problem.code == EEXIST {}
        }
        throw Problem(code: EEXIST)
    }

    /// Throws EEXIST if the name is taken.
    private func rename(_ item: URL, to target: URL, isFolder: Bool) throws {
        if !lacksExclusiveRename {
            if renamex_np(item.path, target.path, UInt32(RENAME_EXCL)) == 0 { return }
            guard errno == ENOTSUP || errno == EINVAL else { throw Problem(code: errno) }
        }
        // Some disks, such as USB sticks, can't do that in one step. So take the name with something empty, which only succeeds if it's free, and replace that.
        if isFolder {
            guard mkdir(target.path, 0o755) == 0 else { throw Problem(code: errno) }
        } else {
            let descriptor = open(target.path, O_WRONLY | O_CREAT | O_EXCL, 0o644)
            guard descriptor >= 0 else { throw Problem(code: errno) }
            close(descriptor)
        }
        let mine = SavedItem.Stamp(target)
        // A folder is only ever replaced if it is empty; the system sees to that.
        guard mine != nil, isFolder || SavedItem.Stamp(target) == mine, Darwin.rename(item.path, target.path) == 0 else {
            let code = errno
            if isFolder { rmdir(target.path) } else if SavedItem.Stamp(target) == mine { unlink(target.path) }
            throw Problem(code: code == EEXIST || code == 0 ? EIO : code)
        }
    }

    // MARK: Copying

    /// Under a hidden name until it is complete. The original isn't touched.
    private func copy(_ source: URL, name: String, hasEnding: Bool, isFolder: Bool, job: Job) throws -> URL {
        let hidden = folder.appendingPathComponent(".whirlet-\(UUID().uuidString)", isDirectory: false), before = Self.inventory(source)
        var isPlaced = false
        // Only ever the unfinished copy made here.
        defer { if !isPlaced { Self.discard(hidden) } }
        let state = copyfile_state_alloc()
        defer { copyfile_state_free(state) }
        let stop: copyfile_callback_t = { _, _, _, _, _, context in
            guard let context else { return COPYFILE_CONTINUE }
            return Unmanaged<Job>.fromOpaque(context).takeUnretainedValue().isCancelled ? COPYFILE_QUIT : COPYFILE_CONTINUE
        }
        copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CB), unsafeBitCast(stop, to: UnsafeRawPointer.self))
        copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CTX), Unmanaged.passUnretained(job).toOpaque())
        // On the same disk, a clone: done at once, and it takes no space until one of the two is changed.
        let result = copyfile(source.path, hidden.path, state, copyfile_flags_t(COPYFILE_ALL | COPYFILE_RECURSIVE | COPYFILE_NOFOLLOW | COPYFILE_EXCL | COPYFILE_CLONE)), code = errno
        if job.isCancelled { throw ConversionError.cancelled }
        guard result == 0 else { throw Problem(code: code) }
        afterCopying()
        // The original may go to the Trash next, so be sure that the copy has everything and that nothing was changed meanwhile.
        let copied = Self.inventory(hidden)
        guard Self.inventory(source) == before, before.allSatisfy({ copied[$0.key]?.size == $0.value.size && copied[$0.key]?.isFolder == $0.value.isFolder }) else {
            throw ConversionError.cannot(verb, "it was changed while it was being copied")
        }
        Self.unlock(hidden)
        let target = try place(hidden, isFolder: isFolder, name: name, hasEnding: hasEnding)
        isPlaced = true
        return target
    }

    /// A lock, or a rule against deleting such as the one on Documents, is copied too and would keep the copy from getting its name.
    private static func unlock(_ copy: URL) {
        var info = stat()
        if lstat(copy.path, &info) == 0, info.st_flags & UInt32(UF_IMMUTABLE) != 0 { lchflags(copy.path, info.st_flags & ~UInt32(UF_IMMUTABLE)) }
        if let none = acl_init(1) {
            acl_set_link_np(copy.path, ACL_TYPE_EXTENDED, none)
            acl_free(UnsafeMutableRawPointer(none))
        }
    }

    /// Only for the unfinished copy.
    private static func discard(_ copy: URL) {
        if (try? FileManager.default.removeItem(at: copy)) != nil { return }
        for path in inventory(copy).keys { unlock(path.isEmpty ? copy : copy.appendingPathComponent(path, isDirectory: false)) }
        try? FileManager.default.removeItem(at: copy)
    }

    /// Everything in a folder at any depth, and the item itself under "".
    private static func inventory(_ item: URL) -> [String: SavedItem.Stamp] {
        var all: [String: SavedItem.Stamp] = [:]
        func look(_ path: String) {
            let here = path.isEmpty ? item : item.appendingPathComponent(path, isDirectory: false)
            guard let stamp = SavedItem.Stamp(here) else { return }
            all[path] = stamp
            guard stamp.isFolder else { return }
            for name in (try? FileManager.default.contentsOfDirectory(atPath: here.path)) ?? [] { look(path.isEmpty ? name : path + "/" + name) }
        }
        look("")
        return all
    }
}

/// What one drop on a favourite folder or the bin moved. Undo puts it back.
public struct MoveRecord: Undoable {
    let items: [FolderMove.Moved]

    /// Nil if nothing was moved.
    init?(_ items: [FolderMove.Moved]) {
        guard !items.isEmpty else { return nil }
        self.items = items
    }

    public var name: String {
        let first = Self.name(items[0])
        return items.count == 1 ? first : "\(first) and \(items.count - 1) more"
    }

    public var explanation: String { "Puts what the last drop \(items[0].isBinned ? "put in the Bin" : "moved") back where it was." }

    /// The Bin gives a file another name if it has one like it already.
    private static func name(_ item: FolderMove.Moved) -> String { (item.isBinned ? item.from : item.to).lastPathComponent }

    /// Whatever was edited since is put back as it is now. Something else under the same name stays.
    public func takeBack() -> (feedback: Feedback, rest: Undoable?) {
        var back: [String] = [], problems: [String] = [], notes: [String] = [], rest: [FolderMove.Moved] = []
        for item in items.reversed() {
            let name = Self.name(item), wanted = item.from.lastPathComponent, home = item.from.deletingLastPathComponent()
            guard let now = SavedItem.Stamp(item.to) else { problems.append(item.isBinned ? "\(name) isn't in the Bin any more." : "\(name) was already moved, renamed or deleted."); continue }
            guard now.disk == item.stamp.disk, now.number == item.stamp.number else { problems.append("\(name) was replaced since, so it stays."); continue }
            // The original never left, so there is nothing to put back.
            guard !item.isOriginalLeft else { problems.append("\(name) stays, because the original is still where it was."); continue }
            switch ConversionError.catching({ try FolderMove(to: home).move(item.to, as: wanted, job: Job(), isReturning: true) }) {
            case .success(let returned):
                back.append(returned.to.lastPathComponent)
                if returned.to.lastPathComponent != wanted { notes.append("There is another \(wanted) now, so this one is \(returned.to.lastPathComponent).") }
            case .failure(let error):
                problems.append("\(name): \(error.message)")
                rest.insert(item, at: 0)
            }
        }
        var details = problems + notes
        if details.count > 5 { details = details.prefix(4) + ["…and \(details.count - 4) more"] }
        let title = back.isEmpty ? "Nothing was undone" : back.count == 1 ? "Put \(back[0]) back" : "Put \(back.count) items back"
        return (Feedback(title: title, details: details, isFailure: !problems.isEmpty), MoveRecord(rest))
    }
}

extension UndoRecord: Undoable {
    public var explanation: String { "Moves what the last drop made to the Trash. Your originals stay." }
    public func takeBack() -> (feedback: Feedback, rest: Undoable?) {
        let (feedback, rest) = undo()
        return (feedback, rest)
    }
}

extension ConversionError {
    static func folderMissing(_ name: String) -> ConversionError { .init("the folder “\(name)” isn't there any more") }
    static func alreadyThere(_ name: String) -> ConversionError { .init("it's already in \(name)") }
    /// `verb` such as "moved".
    static func cannot(_ verb: String, _ why: String) -> ConversionError { .init("couldn't be \(verb) (\(why))") }
    static let intoItself = ConversionError("a folder can't go into itself")
    static func wholeDisk(_ verb: String) -> ConversionError { .init("a whole disk can't be \(verb)") }
    static let belongsToAnApp = ConversionError("it's kept inside another app, so it stays there")
}
