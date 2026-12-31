import Foundation

/// The words shown after a drop.
public struct Feedback: Equatable {
    public let title: String
    public let details: [String]
    public let isFailure: Bool
    /// To be read before the result is passed on. Never shortened.
    public let warnings: [String]

    public init(title: String, details: [String] = [], isFailure: Bool = false, warnings: [String] = []) {
        self.title = title
        self.details = details
        self.isFailure = isFailure
        self.warnings = warnings
    }

    /// A whole drop was refused before any work started.
    public init(_ option: WheelOption, files: Int, refused error: ConversionError) {
        let words = error.message.prefix(1).uppercased() + error.message.dropFirst()
        self.init(title: Self.failureTitle(option, files), details: [words + (words.hasSuffix(".") ? "" : ".")], isFailure: true)
    }

    private static func failureTitle(_ option: WheelOption, _ files: Int) -> String {
        option.failureTitle.replacingOccurrences(of: "{files}", with: files == 1 ? "this file" : "these \(files) files")
    }

    public init(_ option: WheelOption, combines: Bool = false, files: Int, results: [ConversionResult], place: String? = nil, maxDetails: Int = 5) {
        var saved: [Output] = []
        var problems: [String] = []
        var alreadyRight: [String] = []
        for result in results {
            switch result.outcome {
            case .success(let output): saved.append(output)
            case .failure(.already(option.title)): alreadyRight.append(result.source.lastPathComponent)
            case .failure(let error): problems.append("\(result.source.lastPathComponent): \(error.message)")
            }
        }

        if results.contains(where: { if case .failure(let error) = $0.outcome { return error.isStop } else { return false } }) {
            let names = saved.map(\.url.lastPathComponent)
            let kept = names.isEmpty ? "Nothing was saved." : names.count == 1 ? "\(names[0]) was already finished." : "\(names.count) files were already finished."
            // Combined steps say which one it was.
            let during = results.compactMap { result in
                if case .failure(let error) = result.outcome, error.isStop, error != .cancelled { return "\(result.source.lastPathComponent): \(error.message)" } else { return nil }
            }
            self.init(title: "Stopped", details: Array(during.prefix(3)) + [kept] + (names.isEmpty ? [] : [place].compactMap { $0 }), warnings: Self.warnings(saved))
            return
        }

        if saved.isEmpty {  // Then it is the reason why nothing happened.
            problems = results.compactMap { result in
                if case .failure(let error) = result.outcome { return "\(result.source.lastPathComponent): \(error.message)" } else { return nil }
            }
            alreadyRight = []
        }
        let files = files - alreadyRight.count

        let title: String
        if combines, files == 1, problems.isEmpty, let merged = saved.first {
            title = "Saved \(merged.url.lastPathComponent)"
        } else if combines, let merged = saved.first {
            let count = files - problems.count, things = option.combinedVerb == "Merged" ? "files" : "items"
            title = problems.isEmpty ? "\(option.combinedVerb) \(count) \(things) into \(merged.url.lastPathComponent)" : "\(option.combinedVerb) \(count) of \(files) \(things) into \(merged.url.lastPathComponent)"
        } else if saved.isEmpty {
            title = Self.failureTitle(option, files)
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
        if !alreadyRight.isEmpty {
            let names = alreadyRight.count == 1 ? alreadyRight[0] : "\(alreadyRight.count) files"
            details.append("\(names) \(alreadyRight.count == 1 ? "was" : "were") left alone: already \(option.title).")
        }
        if details.count > maxDetails {
            details = Array(details.prefix(maxDetails - 1)) + ["…and \(details.count - (maxDetails - 1)) more"]
        }
        if !saved.isEmpty, let place { details.append(place) }
        self.init(title: title, details: details, isFailure: !problems.isEmpty, warnings: Self.warnings(saved))
    }

    private static func warnings(_ saved: [Output]) -> [String] {
        saved.filter { !$0.stillInside.isEmpty }.map { output in
            let things = output.stillInside, words = things.count == 1 ? things[0] : things.dropLast().joined(separator: ", ") + " and " + things.last!
            return (saved.count == 1 ? "" : "\(output.url.lastPathComponent): ") + "Still inside: \(words)"
        }
    }
}
