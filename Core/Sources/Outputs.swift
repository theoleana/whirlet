import Foundation

/// Something that was saved: a file, or a folder of files.
public struct Output: Equatable {
    public let url: URL
    public var fileCount = 1
    /// Shown under the success message, such as "4 MB → 1 MB".
    public var note: String?

    public init(url: URL, fileCount: Int = 1, note: String? = nil) {
        self.url = url
        self.fileCount = fileCount
        self.note = note
    }
}

/// The only way results are saved. The naming and never-overwrite rules live here and nowhere else.
extension Job {
    /// Saves `data` as "name.ext", or "name 2.ext", "name 3.ext"… if that is taken.
    /// O_EXCL makes the system itself refuse to open an existing file, so nothing can be overwritten.
    public func save(_ data: Data, in folder: URL, name: String, type: String) throws -> URL {
        try create(in: folder, name: name, type: type) { try $0.write(contentsOf: data) }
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
        return try create(in: folder, name: name, type: type) { target in
            guard fcopyfile(source.fileDescriptor, target.fileDescriptor, nil, copyfile_flags_t(COPYFILE_DATA)) == 0
            else { throw ConversionError.cannotWrite(String(cString: strerror(errno))) }
        }
    }

    private func create(in folder: URL, name: String, type: String, fill: (FileHandle) throws -> Void) throws -> URL {
        if isCancelled { throw ConversionError.cancelled }
        return try firstFree(in: folder, baseName: name, suffix: ".\(type)") { url in
            let descriptor = open(url.path, O_WRONLY | O_CREAT | O_EXCL, 0o644)
            if descriptor < 0 { return false }
            let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: false)
            do {
                try fill(handle)
                try handle.close()
                if isCancelled { throw ConversionError.cancelled }
                return true
            } catch {
                try? handle.close()
                unlink(url.path)  // Only ever the incomplete file created just above.
                throw error as? ConversionError ?? .cannotWrite(error.localizedDescription)
            }
        }
    }

    /// Makes a new folder, never reusing an existing one, and lets `fill` save files in it.
    /// If that fails, the files it saved and the new folder are taken away again.
    public func saveFolder(in parent: URL, name: String, fill: ((Data, String, String) throws -> Void) throws -> Void) throws -> Output {
        let folder = try firstFree(in: parent, baseName: name, suffix: "") { mkdir($0.path, 0o755) == 0 }
        var saved: [URL] = []
        do {
            try fill { data, name, type in
                saved.append(try save(data, in: folder, name: name, type: type))
            }
        } catch {
            saved.forEach { unlink($0.path) }
            rmdir(folder.path)  // Refuses to remove a folder that still holds anything.
            throw error
        }
        return Output(url: folder, fileCount: saved.count)
    }

    /// Tries names in turn. `create` returns false with errno set when it could not create the item.
    private func firstFree(in folder: URL, baseName: String, suffix: String, create: (URL) throws -> Bool) throws -> URL {
        for number in 1...9999 {
            let name = number == 1 ? baseName : "\(baseName) \(number)"
            let url = folder.appendingPathComponent(name + suffix, isDirectory: false)
            if try create(url) { return url }
            if errno != EEXIST { throw ConversionError.cannotWrite(String(cString: strerror(errno))) }
        }
        throw ConversionError.cannotWrite("too many files with the same name")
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
