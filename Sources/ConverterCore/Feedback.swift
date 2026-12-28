import Foundation

/// The words shown after a drop.
public struct Feedback: Equatable {
    public let title: String
    public let details: [String]
    public let isFailure: Bool

    public init(title: String, details: [String] = [], isFailure: Bool = false) {
        self.title = title
        self.details = details
        self.isFailure = isFailure
    }

    public init(_ operation: Operation, files: Int, results: [ConversionResult], maxDetails: Int = 5) {
        var saved: [Output] = []
        var problems: [String] = []
        for result in results {
            switch result.outcome {
            case .success(let output): saved.append(output)
            case .failure(let error): problems.append("\(result.source.lastPathComponent): \(error.message)")
            }
        }

        let title: String
        if operation == .merge, let merged = saved.first {
            let count = files - problems.count
            title = problems.isEmpty ? "Merged \(count) files into \(merged.url.lastPathComponent)" : "Merged \(count) of \(files) files into \(merged.url.lastPathComponent)"
        } else if saved.isEmpty {
            let these = files == 1 ? "this file" : "these \(files) files"
            title = operation == .compress ? "Couldn't make \(these) smaller" : "Couldn't convert \(these)"
        } else if !problems.isEmpty {
            title = "Converted \(saved.count) of \(files) files"
        } else if saved.count > 1 {
            title = "Converted \(saved.count) files"
        } else if saved[0].fileCount > 1 {
            title = "Saved \(saved[0].fileCount) files in the folder “\(saved[0].url.lastPathComponent)”"
        } else {
            title = "Saved \(saved[0].url.lastPathComponent)"
        }

        var details = problems
        if problems.isEmpty { details = saved.compactMap { output in output.note.map { saved.count == 1 ? $0 : "\(output.url.lastPathComponent): \($0)" } } }
        if details.count > maxDetails {
            details = Array(details.prefix(maxDetails - 1)) + ["…and \(details.count - (maxDetails - 1)) more"]
        }
        self.init(title: title, details: details, isFailure: !problems.isEmpty)
    }
}
