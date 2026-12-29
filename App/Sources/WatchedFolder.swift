import ConverterCore
import CoreServices
import Foundation

/// Tells which files in a folder are new and complete. Only looks when it is asked to.
struct NewFiles {
    struct Look {
        var ready: [URL] = []
        /// When to look again, in seconds, for files that are still being copied. Nil if there are none.
        var again: TimeInterval?
    }
    private struct State: Equatable { let size: Int64, seconds: Int, nanoseconds: Int }
    private struct Waiting { var state: State, since: Date, wait: TimeInterval }

    /// A file must stay the same for this long.
    static let settle: TimeInterval = 2
    private static let unfinished: Set<String> = ["download", "crdownload", "part", "partial", "opdownload", "tmp", "temp", "aria2", "filepart", "!ut"]

    let folder: URL
    /// Files that were there from the start or were handed over, by name, with their number on the disk. So a file that is
    /// renamed, or saved again by the app it is open in, isn't new.
    private var known: [String: UInt64] = [:]
    private var waiting: [String: Waiting] = [:]
    /// What was handed over, as it was then, and what couldn't be converted: a copy that had stalled gets another try when it goes on.
    private var handedOver: [String: State] = [:], failed: [String: State] = [:]

    /// What is in the folder now doesn't count as new.
    init(_ folder: URL) throws {
        self.folder = folder
        for (name, info) in try Self.files(in: folder) where !Self.isUnfinished(name) { known[name] = info.st_ino }
    }

    /// The file couldn't be converted. It counts as new again once it changes.
    mutating func couldNotUse(_ name: String) {
        guard let state = handedOver.removeValue(forKey: name) else { return }
        failed[name] = state
        known[name] = nil
    }

    mutating func look(now: Date = Date()) throws -> Look {
        let files = try Self.files(in: folder)
        let numbers = Set(known.values)  // Before forgetting old names: a renamed file keeps its number.
        known = known.filter { files[$0.key] != nil }
        waiting = waiting.filter { files[$0.key] != nil }
        handedOver = handedOver.filter { files[$0.key] != nil }
        failed = failed.filter { files[$0.key] != nil }
        var result = Look()
        for (name, info) in files.sorted(by: { $0.key < $1.key }) where known[name] == nil && !Self.isUnfinished(name) {
            if numbers.contains(info.st_ino) { known[name] = info.st_ino; continue }
            // Empty, or still in iCloud: another event comes when that changes.
            guard info.st_size > 0, info.st_flags & 0x4000_0000 == 0 else { continue }
            let state = State(size: info.st_size, seconds: info.st_mtimespec.tv_sec, nanoseconds: info.st_mtimespec.tv_nsec)
            if failed[name] == state { continue }
            var entry = waiting[name] ?? Waiting(state: state, since: now, wait: Self.settle)
            let isBusy = Self.isBeingCopied(folder.appendingPathComponent(name))
            if entry.state != state || isBusy {
                // Something large: look less and less often.
                entry = Waiting(state: state, since: now, wait: min(entry.wait * 1.5, 30))
            } else if now.timeIntervalSince(entry.since) >= Self.settle {
                waiting[name] = nil
                known[name] = info.st_ino
                handedOver[name] = state
                failed[name] = nil
                result.ready.append(folder.appendingPathComponent(name))
                continue
            }
            waiting[name] = entry
            result.again = min(result.again ?? .infinity, entry.wait)
        }
        return result
    }

    /// Visible files right in the folder. Not links, folders, or anything in them.
    private static func files(in folder: URL) throws -> [String: stat] {
        var files: [String: stat] = [:]
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) where !name.hasPrefix(".") && !name.hasPrefix("~$") {
            var info = stat()
            if lstat(folder.appendingPathComponent(name).path, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_flags & UInt32(UF_HIDDEN) == 0 { files[name] = info }
        }
        return files
    }

    private static func isUnfinished(_ name: String) -> Bool { unfinished.contains((name as NSString).pathExtension.lowercased()) }

    /// Finder marks a file this way until it has copied all of it.
    private static func isBeingCopied(_ file: URL) -> Bool {
        var mark = [UInt8](repeating: 0, count: 32)
        return getxattr(file.path, "com.apple.FinderInfo", &mark, 32, 0, XATTR_NOFOLLOW) >= 8 && mark.starts(with: Array("brokMACS".utf8))
    }
}

/// Waits for new files with macOS's file events: nothing runs until something in the folder changes.
final class FolderWatcher {
    let folder: URL
    /// Both are called on the main thread. `onMissing` once each time the folder goes away or can't be read.
    private let onFiles: ([URL]) -> Void, onMissing: () -> Void
    private let queue = DispatchQueue(label: "watched folder", qos: .utility)
    private var files: NewFiles?
    private var stream: FSEventStreamRef?
    private var isMissing = false
    private var nextLook: DispatchWorkItem?

    init(_ folder: URL, onFiles: @escaping ([URL]) -> Void, onMissing: @escaping () -> Void) {
        self.folder = folder
        self.onFiles = onFiles
        self.onMissing = onMissing
        queue.sync { start() }
    }

    /// Must be called before it is let go.
    func stop() {
        queue.sync {
            nextLook?.cancel()
            nextLook = nil
            files = nil
            guard let stream else { return }
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            self.stream = nil
        }
    }

    func couldNotUse(_ file: URL) {
        queue.async { [self] in
            files?.couldNotUse(file.lastPathComponent)
            look()
        }
    }

    private func start() {
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let flags = kFSEventStreamCreateFlagWatchRoot | kFSEventStreamCreateFlagFileEvents
        stream = FSEventStreamCreate(nil, { _, info, _, _, _, _ in
            Unmanaged<FolderWatcher>.fromOpaque(info!).takeUnretainedValue().look()
        }, &context, [folder.path] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 1, FSEventStreamCreateFlags(flags))
        if let stream {
            FSEventStreamSetDispatchQueue(stream, queue)
            FSEventStreamStart(stream)
        }
        look()
    }

    private func look() {
        nextLook?.cancel()
        nextLook = nil
        do {
            guard var files else {
                self.files = try NewFiles(folder)
                isMissing = false
                return
            }
            let found = try files.look()
            self.files = files
            if !found.ready.isEmpty { DispatchQueue.main.async { [onFiles] in onFiles(found.ready) } }
            guard let again = found.again else { return }
            let next = DispatchWorkItem { [weak self] in self?.look() }
            nextLook = next
            queue.asyncAfter(deadline: .now() + again, execute: next)
        } catch {
            files = nil  // If it comes back, what is in it then isn't new.
            if !isMissing { DispatchQueue.main.async(execute: onMissing) }
            isMissing = true
        }
    }
}

/// Files from the watched folder, waiting for their turn: one conversion at a time, and never Whirlet's own results.
struct WatchedQueue {
    private var files: [URL] = []
    private var own: [SavedItem] = []

    mutating func add(_ new: [URL]) { files += new }
    mutating func made(_ items: [SavedItem]) { own += items }

    /// The next file and what to do with it. Files without a choice, or that already are what it makes, are left alone.
    /// Ask only when nothing is being converted, or a result could be mistaken for a new file.
    mutating func next(_ chosen: [FileKind: String], _ catalog: Catalog) -> (file: URL, option: WheelOption)? {
        while !files.isEmpty {
            let file = files.removeFirst()
            guard !own.contains(where: { $0.isFile(at: file) }), let id = chosen[catalog.kind(of: file)],
                  let option = catalog.options(for: [file]).first(where: { $0.id == id }) else { continue }
            return (file, option)
        }
        return nil
    }
}
