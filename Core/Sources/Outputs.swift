import Foundation

/// Something that was saved: a file, or a folder of files.
public struct Output: Equatable {
    public let url: URL
    public var fileCount = 1
    /// Shown under the success message, such as "4 MB → 1 MB".
    public var note: String?
    /// What might still give something away, such as "3 comments". The message shows it first, all of it, and stays until it is closed.
    public var stillInside: [String]

    public init(url: URL, fileCount: Int = 1, note: String? = nil, stillInside: [String] = []) {
        self.url = url
        self.fileCount = fileCount
        self.note = note
        self.stillInside = stillInside
    }
}

/// The only way results are saved. The naming and never-overwrite rules live here and nowhere else.
/// If the owner chose a folder for results, they go there whatever `folder` a converter names; use the returned address.
extension Job {
    /// Saves `data` as "name.ext", or "name 2.ext", "name 3.ext"… if that is taken.
    /// O_EXCL makes the system itself refuse to open an existing file, so nothing can be overwritten.
    public func save(_ data: Data, in folder: URL, name: String, type: String) throws -> URL {
        let item = try place(instead: folder) { try create(in: $0, name: name, type: type) { try $0.write(contentsOf: data) } }
        remember(item)
        return item.url
    }

    /// Saves `data` beside `original` under the same name with a new extension.
    public func save(_ data: Data, beside original: URL, type: String) throws -> URL {
        try save(data, in: original.deletingLastPathComponent(), name: original.baseName, type: type)
    }

    /// Like `save`, for a finished file in the temporary folder. Use it for results too big for memory.
    public func save(fileAt finished: URL, in folder: URL, name: String, type: String) throws -> URL {
        let source: FileHandle
        do { source = try FileHandle(forReadingFrom: finished) } catch { throw ConversionError.cannotWrite(error.localizedDescription) }
        defer { try? source.close() }
        let item = try place(instead: folder) { folder in
            try create(in: folder, name: name, type: type) { target in
                try source.seek(toOffset: 0)
                guard fcopyfile(source.fileDescriptor, target.fileDescriptor, nil, copyfile_flags_t(COPYFILE_DATA)) == 0
                else { throw SaveProblem(why: String(cString: strerror(errno))) }
            }
        }
        remember(item)
        return item.url
    }

    /// Makes a new folder, never reusing an existing one, and lets `fill` save files in it.
    /// If that fails, the files it saved and the new folder are taken away again.
    /// `fill` runs a second time if the owner's chosen folder can't be used, so it shouldn't change anything outside itself.
    public func saveFolder(in parent: URL, name: String, fill: ((Data, String, String) throws -> Void) throws -> Void) throws -> Output {
        let item = try place(instead: parent) { parent in
            let folder = try firstFree(in: parent, baseName: name, suffix: "") { mkdir($0.path, 0o755) == 0 }
            var saved: [SavedItem] = []
            do {
                try fill { data, name, type in
                    saved.append(try create(in: folder, name: name, type: type) { try $0.write(contentsOf: data) })
                }
                guard let item = SavedItem(folder, contents: saved) else { throw SaveProblem(why: "the new folder disappeared") }
                return item
            } catch {
                saved.forEach { unlink($0.url.path) }
                rmdir(folder.path)  // Refuses to remove a folder that still holds anything.
                throw error
            }
        }
        remember(item)
        return Output(url: item.url, fileCount: item.contents.count)
    }

    /// Saves a finished folder from the temporary folder with everything in it, as a new folder that never reuses an existing one.
    /// Keeps subfolders, empty folders, dates and whether a file can be run. `fileCount` counts the files at any depth.
    ///
    /// Links and anything else that isn't a file or folder are left out, and the result's note says so, because a link
    /// could point anywhere. If the converted file was downloaded, everything that comes out is marked as downloaded
    /// too, so macOS still checks programs before they run.
    public func saveFolder(copying finished: URL, in parent: URL, name: String) throws -> Output {
        let mark = source.flatMap(Quarantine.init)
        var skipped = 0
        let item = try place(instead: parent) { parent in
            skipped = 0
            let folder = try firstFree(in: parent, baseName: name, suffix: "") { mkdir($0.path, 0o755) == 0 }
            var made = [folder]
            do {
                let contents = try copyContents(of: finished, to: folder, mark: mark, made: &made, skipped: &skipped)
                try mark?.apply(to: folder)
                guard let item = SavedItem(folder, contents: contents) else { throw SaveProblem(why: "the new folder disappeared") }
                return item
            } catch {
                // Only what was made just above, innermost first. A folder that holds anything else stays.
                for url in made.reversed() where unlink(url.path) != 0 { rmdir(url.path) }
                throw error
            }
        }
        remember(item)
        let note = skipped == 0 ? nil : skipped == 1 ? "1 link was left out" : "\(skipped) links were left out"
        return Output(url: item.url, fileCount: item.fileCount, note: note)
    }

    private func copyContents(of folder: URL, to target: URL, mark: Quarantine?, made: inout [URL], skipped: inout Int) throws -> [SavedItem] {
        let names: [String]
        do { names = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() } catch { throw ConversionError.unreadable(error.localizedDescription) }
        return try names.compactMap { name in
            if isCancelled { throw ConversionError.cancelled }
            let from = folder.appendingPathComponent(name, isDirectory: false), to = target.appendingPathComponent(name, isDirectory: false)
            var info = stat()
            guard lstat(from.path, &info) == 0 else { throw ConversionError.unreadable(String(cString: strerror(errno))) }
            var contents: [SavedItem] = []
            switch info.st_mode & S_IFMT {
            case S_IFDIR:
                guard mkdir(to.path, 0o755) == 0 else { throw SaveProblem(why: String(cString: strerror(errno))) }
                made.append(to)
                contents = try copyContents(of: from, to: to, mark: mark, made: &made, skipped: &skipped)
                try mark?.apply(to: to)
            case S_IFREG:
                try copyFile(from, to: to, info, mark: mark, made: &made)
            default:
                skipped += 1
                return nil
            }
            guard let item = SavedItem(to, contents: contents) else { throw SaveProblem(why: "\(name) disappeared") }
            return item
        }
    }

    /// In pieces, so that big files need no memory and Cancel works at once.
    private func copyFile(_ from: URL, to: URL, _ info: stat, mark: Quarantine?, made: inout [URL]) throws {
        let source = open(from.path, O_RDONLY | O_NOFOLLOW)
        guard source >= 0 else { throw ConversionError.unreadable(String(cString: strerror(errno))) }
        defer { close(source) }
        let target = open(to.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, info.st_mode & 0o111 == 0 ? 0o644 : 0o755)
        guard target >= 0 else { throw SaveProblem(why: String(cString: strerror(errno))) }
        defer { close(target) }
        made.append(to)
        try mark?.apply(to: to)  // Before there is anything in it to run.
        let size = 1 << 20, buffer = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 16)
        defer { buffer.deallocate() }
        while true {
            if isCancelled { throw ConversionError.cancelled }
            let count = read(source, buffer, size)
            if count == 0 { break }
            guard count > 0 else { throw ConversionError.unreadable(String(cString: strerror(errno))) }
            var written = 0
            while written < count {
                let more = write(target, buffer + written, count - written)
                guard more > 0 else { throw SaveProblem(why: String(cString: strerror(errno))) }
                written += more
            }
        }
        let times = [info.st_atimespec, info.st_mtimespec]
        futimens(target, times)  // Nice to have, so a disk that can't is fine.
    }

    /// The mark that macOS puts on downloads, which makes it check programs before the first start.
    private struct Quarantine {
        static let name = "com.apple.quarantine"
        let value: Data

        /// Nil if the file isn't marked.
        init?(_ file: URL) {
            let size = getxattr(file.path, Self.name, nil, 0, 0, 0)
            guard size > 0 else { return nil }
            var value = Data(count: size)
            let read = value.withUnsafeMutableBytes { getxattr(file.path, Self.name, $0.baseAddress, size, 0, 0) }
            guard read == size else { return nil }
            self.value = value
        }

        func apply(to item: URL) throws {
            let result = value.withUnsafeBytes { setxattr(item.path, Self.name, $0.baseAddress, value.count, 0, XATTR_NOFOLLOW) }
            guard result == 0 else { throw SaveProblem(why: String(cString: strerror(errno))) }
        }
    }

    /// Writing failed, as opposed to converting. Another folder may still work.
    private struct SaveProblem: Error { let why: String }

    /// Saves in the owner's chosen folder. If that can't be used, saves beside the original, so that no result is lost.
    private func place(instead folder: URL, _ save: (URL) throws -> SavedItem) throws -> SavedItem {
        do {
            if let destination, destination.standardizedFileURL.path != folder.standardizedFileURL.path {
                do {
                    let item = try save(destination)
                    remember(usedDestination: true)
                    return item
                } catch is SaveProblem {
                    let item = try save(folder)
                    remember(usedDestination: false)
                    return item
                }
            }
            return try save(folder)
        } catch let problem as SaveProblem { throw ConversionError.cannotWrite(problem.why) }
    }

    private func create(in folder: URL, name: String, type: String, fill: (FileHandle) throws -> Void) throws -> SavedItem {
        if isCancelled { throw ConversionError.cancelled }
        var item: SavedItem?
        let url = try firstFree(in: folder, baseName: name, suffix: ".\(type)") { url in
            let descriptor = open(url.path, O_WRONLY | O_CREAT | O_EXCL, 0o644)
            if descriptor < 0 { return false }
            let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: false)
            do {
                try fill(handle)
                try handle.close()
                if isCancelled { throw ConversionError.cancelled }
                item = SavedItem(url)
                return true
            } catch {
                try? handle.close()
                unlink(url.path)  // Only ever the incomplete file created just above.
                if error is ConversionError || error is SaveProblem { throw error }
                throw SaveProblem(why: error.localizedDescription)
            }
        }
        guard let item else { throw SaveProblem(why: "\(url.lastPathComponent) disappeared") }
        return item
    }

    /// A name may hold what the user typed. So it can't point to another folder or hold invisible line breaks,
    /// and it is cut to the 255 bytes that macOS allows, keeping the ending.
    static func fileName(_ base: String, ending: String) -> String {
        var name = String(String.UnicodeScalarView(base.unicodeScalars.map { $0 == "/" ? "-" : $0.properties.generalCategory == .control ? " " : $0 }))
        while name.utf8.count + ending.utf8.count > 255, !name.isEmpty { name.removeLast() }
        return name + ending
    }

    /// Tries names in turn. `create` returns false with errno set when it could not create the item.
    private func firstFree(in folder: URL, baseName: String, suffix: String, create: (URL) throws -> Bool) throws -> URL {
        for number in 1...9999 {
            let name = Self.fileName(baseName, ending: (number == 1 ? "" : " \(number)") + suffix)
            let url = folder.appendingPathComponent(name, isDirectory: false)
            if try create(url) { return url }
            if errno != EEXIST { throw SaveProblem(why: String(cString: strerror(errno))) }
        }
        throw SaveProblem(why: "too many files with the same name")
    }

    /// Runs `body` with a private temporary folder that is removed afterwards.
    public func withTemporaryFolder<T>(_ body: (URL) throws -> T) throws -> T {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("file-converter-\(UUID().uuidString)")
        do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) } catch {
            throw ConversionError.cannotWrite(error.localizedDescription)
        }
        defer { try? FileManager.default.removeItem(at: folder) }
        return try body(folder)
    }
}
