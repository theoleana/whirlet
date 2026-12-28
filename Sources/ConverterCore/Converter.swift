import Foundation

public struct ConversionResult {
    public let source: URL
    public let outcome: Result<Output, ConversionError>
}

public enum Converter {
    /// Does `operation` on every file; one failure never stops the others.
    /// Call it off the main thread: some documents are drawn on the main thread meanwhile.
    public static func run(_ operation: Operation, on files: [URL]) -> [ConversionResult] {
        if operation == .merge { return merge(files) }
        return files.map { file in
            ConversionResult(source: file, outcome: attempt { try convert(file, operation) })
        }
    }

    /// Merge order: by name, the way Finder sorts names ("page 2" before "page 10").
    public static func mergeOrder(_ files: [URL]) -> [URL] {
        files.sorted {
            let order = $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent)
            return order == .orderedSame ? $0.path < $1.path : order == .orderedAscending
        }
    }

    private static func attempt<T>(_ body: () throws -> T) -> Result<T, ConversionError> {
        autoreleasepool {
            do { return .success(try body()) } catch let error as ConversionError { return .failure(error) } catch {
                return .failure(.unreadable(error.localizedDescription))
            }
        }
    }

    private static func convert(_ file: URL, _ operation: Operation) throws -> Output {
        try checkReadable(file)
        switch operation {
        case .toPDF:
            let pdf = try pdfData(for: file)
            return Output(url: try OutputFile.write(pdf, in: file.deletingLastPathComponent(), baseName: file.baseName, fileExtension: "pdf"))
        case .compress: return try PDFTools.compress(file)
        case .split: return try PDFTools.split(file)
        case .toJPG: return try PDFTools.exportPages(file, as: .jpeg)
        case .toPNG: return try PDFTools.exportPages(file, as: .png)
        case .toText: return try PDFTools.extractText(file)
        case .merge: throw ConversionError.nothingToMerge
        }
    }

    static func pdfData(for file: URL) throws -> Data {
        switch FileKind(file) {
        case .pdf: throw ConversionError.alreadyPDF
        case .office: return try OfficeConverter.pdfData(for: file)
        case .text: return try WebRenderer.pdf(TextDocuments.plainText(file), folder: nil)
        case .markdown: return try WebRenderer.pdf(TextDocuments.markdown(file), folder: file.deletingLastPathComponent())
        case .html: return try WebRenderer.pdf(TextDocuments.html(file), folder: file.deletingLastPathComponent())
        case .csv:
            let table = try TextDocuments.csv(file)
            return try WebRenderer.pdf(table.html, folder: nil, landscape: table.isWide)
        case .image, nil: return try ImageToPDF.pdfData(for: file)  // Unknown names: go by the contents.
        }
    }

    private static func merge(_ files: [URL]) -> [ConversionResult] {
        let files = mergeOrder(files)
        var good: [(URL, Data)] = []
        var failures: [ConversionResult] = []
        for file in files {
            let part: Result<Data, ConversionError> = attempt {
                try checkReadable(file)
                return FileKind(file) == .pdf ? try PDFTools.checkedData(file) : try ImageToPDF.pdfData(for: file)
            }
            switch part {
            case .success(let data): good.append((file, data))
            case .failure(let error): failures.append(ConversionResult(source: file, outcome: .failure(error)))
            }
        }
        guard good.count > 1 else {
            return failures + good.map { ConversionResult(source: $0.0, outcome: .failure(.nothingToMerge)) }
        }
        let merged = attempt { try PDFTools.merge(good.map(\.1), in: good[0].0.deletingLastPathComponent()) }
        return [ConversionResult(source: good[0].0, outcome: merged)] + failures
    }

    private static func checkReadable(_ file: URL) throws {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: file.path, isDirectory: &isDirectory) else { throw ConversionError.missing }
        if isDirectory.boolValue { throw ConversionError.isFolder }
        guard FileManager.default.isReadableFile(atPath: file.path) else { throw ConversionError.unreadable("permission denied") }
    }
}

extension URL {
    var baseName: String { deletingPathExtension().lastPathComponent }
}
