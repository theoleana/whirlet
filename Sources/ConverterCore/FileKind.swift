import Foundation

/// What a file is, judged by its name. The converters check the real contents later.
public enum FileKind: Equatable {
    case image, office, text, markdown, html, csv, pdf

    static let extensions: [(FileKind, [String])] = [
        (.image, ["jpg", "jpeg", "jpe", "png", "heic", "heif", "tif", "tiff", "webp", "gif", "bmp", "avif"]),
        (.office, ["docx", "doc", "pptx", "ppt", "xlsx", "xls", "odt", "ods", "odp", "rtf"]),
        (.text, ["txt", "text"]),
        (.markdown, ["md", "markdown"]),
        (.html, ["html", "htm"]),
        (.csv, ["csv"]),
        (.pdf, ["pdf"]),
    ]

    public init?(_ url: URL) {
        guard !url.hasDirectoryPath else { return nil }
        let name = url.pathExtension.lowercased()
        guard let match = Self.extensions.first(where: { $0.1.contains(name) }) else { return nil }
        self = match.0
    }
}

/// Everything the app can do with a drop.
public enum Operation: CaseIterable {
    case toPDF, compress, split, toJPG, toPNG, toText, merge

    /// The choices that work for all the dragged files the app understands.
    public static func available(for files: [URL]) -> [Operation] {
        let kinds = files.compactMap(FileKind.init)
        guard !kinds.isEmpty else { return [] }
        let several = kinds.count > 1
        if kinds.allSatisfy({ $0 == .pdf }) {
            return [.compress, .split, .toJPG, .toPNG, .toText] + (several ? [.merge] : [])
        }
        if kinds.allSatisfy({ $0 == .image }) { return several ? [.toPDF, .merge] : [.toPDF] }
        if kinds.allSatisfy({ $0 == .image || $0 == .pdf }) { return [.merge] }
        return [.toPDF]
    }
}
