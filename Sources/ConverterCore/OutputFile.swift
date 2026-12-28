import Foundation

enum OutputFile {
    /// Saves `data` as "name.ext", or "name 2.ext", "name 3.ext"… if that is taken.
    /// O_EXCL makes the system itself refuse to open an existing file, so nothing can be overwritten.
    static func write(_ data: Data, in folder: URL, baseName: String, fileExtension: String) throws -> URL {
        for number in 1...9999 {
            let name = number == 1 ? baseName : "\(baseName) \(number)"
            let url = folder.appendingPathComponent("\(name).\(fileExtension)", isDirectory: false)
            let descriptor = open(url.path, O_WRONLY | O_CREAT | O_EXCL, 0o644)
            if descriptor < 0 {
                if errno == EEXIST { continue }
                throw ConversionError.cannotWrite(String(cString: strerror(errno)))
            }
            let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: false)
            do {
                try handle.write(contentsOf: data)
                try handle.close()
                return url
            } catch {
                try? handle.close()
                unlink(url.path)  // Only ever the incomplete file created just above.
                throw ConversionError.cannotWrite(error.localizedDescription)
            }
        }
        throw ConversionError.cannotWrite("too many files with the same name")
    }
}
