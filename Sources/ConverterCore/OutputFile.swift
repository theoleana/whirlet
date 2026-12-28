import Foundation

/// Something that was saved: a file, or a folder of files.
public struct Output: Equatable {
    public let url: URL
    public var fileCount = 1
    public var note: String?
}

enum OutputFile {
    /// Saves `data` as "name.ext", or "name 2.ext", "name 3.ext"… if that is taken.
    /// O_EXCL makes the system itself refuse to open an existing file, so nothing can be overwritten.
    static func write(_ data: Data, in folder: URL, baseName: String, fileExtension: String) throws -> URL {
        try firstFree(in: folder, baseName: baseName, suffix: ".\(fileExtension)") { url in
            let descriptor = open(url.path, O_WRONLY | O_CREAT | O_EXCL, 0o644)
            if descriptor < 0 { return false }
            let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: false)
            do {
                try handle.write(contentsOf: data)
                try handle.close()
                return true
            } catch {
                try? handle.close()
                unlink(url.path)  // Only ever the incomplete file created just above.
                throw ConversionError.cannotWrite(error.localizedDescription)
            }
        }
    }

    /// Makes a new folder, never reusing an existing one, and lets `fill` save files in it.
    /// If that fails, the files it saved and the new folder are taken away again.
    static func makeFolder(in parent: URL, baseName: String, fill: ((Data, String, String) throws -> Void) throws -> Void) throws -> Output {
        let folder = try firstFree(in: parent, baseName: baseName, suffix: "") { mkdir($0.path, 0o755) == 0 }
        var saved: [URL] = []
        do {
            try fill { data, name, fileExtension in
                saved.append(try write(data, in: folder, baseName: name, fileExtension: fileExtension))
            }
        } catch {
            saved.forEach { unlink($0.path) }
            rmdir(folder.path)  // Refuses to remove a folder that still holds anything.
            throw error
        }
        return Output(url: folder, fileCount: saved.count)
    }

    /// Tries names in turn. `create` returns false with errno set when it could not create the item.
    private static func firstFree(in folder: URL, baseName: String, suffix: String, create: (URL) throws -> Bool) throws -> URL {
        for number in 1...9999 {
            let name = number == 1 ? baseName : "\(baseName) \(number)"
            let url = folder.appendingPathComponent(name + suffix, isDirectory: false)
            if try create(url) { return url }
            if errno != EEXIST { throw ConversionError.cannotWrite(String(cString: strerror(errno))) }
        }
        throw ConversionError.cannotWrite("too many files with the same name")
    }

    /// Runs `body` with a private temporary folder that is removed afterwards.
    static func withTemporaryFolder<T>(_ body: (URL) throws -> T) throws -> T {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("file-converter-\(UUID().uuidString)")
        do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) } catch {
            throw ConversionError.cannotWrite(error.localizedDescription)
        }
        defer { try? FileManager.default.removeItem(at: folder) }
        return try body(folder)
    }
}
