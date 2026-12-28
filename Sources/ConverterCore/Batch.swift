import Foundation

public struct ConversionResult {
    public let source: URL
    public let outcome: Result<URL, ConversionError>
}

public enum Batch {
    /// Converts every file; one failure never stops the others.
    public static func run(_ files: [URL], using convert: (URL) throws -> URL) -> [ConversionResult] {
        files.map { file in
            autoreleasepool {
                do {
                    return ConversionResult(source: file, outcome: .success(try convert(file)))
                } catch let error as ConversionError {
                    return ConversionResult(source: file, outcome: .failure(error))
                } catch {
                    return ConversionResult(source: file, outcome: .failure(.unreadable(error.localizedDescription)))
                }
            }
        }
    }
}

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

    public init(results: [ConversionResult], format: String, maxDetails: Int = 5) {
        var saved: [URL] = []
        var problems: [String] = []
        for result in results {
            switch result.outcome {
            case .success(let url): saved.append(url)
            case .failure(let error): problems.append("\(result.source.lastPathComponent): \(error.message)")
            }
        }
        if problems.isEmpty {
            let title = saved.count == 1 ? "Saved \(saved[0].lastPathComponent)" : "Saved \(saved.count) \(format)s"
            self.init(title: title)
            return
        }
        let title: String
        if saved.isEmpty {
            title = results.count == 1 ? "Couldn't convert this file" : "Couldn't convert these \(results.count) files"
        } else {
            title = "Saved \(saved.count) of \(results.count) files"
        }
        if problems.count > maxDetails {
            let hidden = problems.count - (maxDetails - 1)
            problems = Array(problems.prefix(maxDetails - 1)) + ["…and \(hidden) more"]
        }
        self.init(title: title, details: problems, isFailure: true)
    }
}
