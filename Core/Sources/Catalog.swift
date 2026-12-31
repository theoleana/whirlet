import Foundation

public struct ConversionResult {
    public let source: URL
    public let outcome: Result<Output, ConversionError>

    public init(source: URL, outcome: Result<Output, ConversionError>) {
        self.source = source
        self.outcome = outcome
    }
}

/// All converters together: decides what the wheel offers and hands files to the right converter.
public struct Catalog {
    public let converters: [any Converter]

    /// Offered for any file, and carried out by the app instead of a converter, such as Share.
    public let extras: [WheelOption]

    public init(_ converters: [any Converter], extras: [WheelOption] = []) {
        self.converters = converters
        self.extras = extras
    }

    /// Every option, in wheel order.
    public var options: [WheelOption] {
        var seen: Set<String> = []
        return (converters.map(\.info.option) + extras).filter { seen.insert($0.id).inserted }
            .sorted { ($0.order, $0.id) < ($1.order, $1.id) }
    }

    /// One line per wheel group, such as "Pages: Split, Merge", for the help in the menu. Leaves out what is hidden everywhere.
    public func summary(hiding hidden: HiddenOptions = HiddenOptions()) -> [String] {
        let shown = Set(choices.flatMap { kind, options in options.filter { !hidden.contains($0, for: kind) }.map(\.id) })
        let options = options.filter { shown.contains($0.id) }
        var groups: [WheelGroup] = []
        for option in options where !groups.contains(where: { $0.id == option.group.id }) { groups.append(option.group) }
        return groups.sorted { ($0.order, $0.id) < ($1.order, $1.id) }.map { group in
            "\(group.title): " + options.filter { $0.group.id == group.id }.map(\.title).joined(separator: ", ")
        }
    }

    /// True if the option turns several files into one.
    public func combines(_ option: WheelOption) -> Bool { converters(for: option).contains { $0 is any CombiningConverter } }

    /// True if the finished message should lead straight to sharing.
    public func suggestsSharing(_ option: WheelOption) -> Bool { converters(for: option).contains { $0.info.suggestsSharing } }

    /// What to ask before running an option on these files, or nil. Ask once, whatever the number of files.
    /// Throws if a converter refuses the drop. Converters may read the files: call it off the main thread.
    public func input(for option: WheelOption, files: [URL]) throws -> InputRequest? {
        let files = files.map(Inputs.marked)
        var requests: [InputRequest] = []
        for converter in converters(for: option) {
            let own = files.filter { file in
                converter.info.takes(file) || (!converters.contains { $0.info.accepts(file) } && converter.recognizes(file))
            }
            if !own.isEmpty, let request = try converter.input(for: own) { requests.append(request) }
        }
        // Photos, videos and PDFs dropped together: ask for one limit, and let every converter check it for its own files.
        let sizes = requests.compactMap(\.size)
        if requests.count > 1, sizes.count == requests.count, sizes.allSatisfy({ $0.perFile == sizes[0].perFile }) {
            return .sizeLimit(title: requests[0].title, presets: sizes[0].presets, suggested: sizes[0].suggested,
                              perFile: sizes[0].perFile, button: requests[0].button) { limit in
                sizes.lazy.compactMap { $0.check(limit) }.first
            }
        }
        // One answer can't serve two different questions.
        if requests.count > 1 { throw ConversionError.differentQuestions }
        return requests.first
    }

    /// Every program that some converter can have downloaded.
    public var downloads: [Download] { Self.downloads(converters) }

    /// The programs that this option needs for these files and that must be downloaded first. Looks at the disk.
    public func missing(for option: WheelOption, files: [URL]) -> [Download] {
        let files = files.map(Inputs.marked)
        let all = converters(for: option).filter { converter in files.contains(where: converter.info.takes) }
        return Self.downloads(all.flatMap { ($0 as? any StepsConverter)?.steps.workers(for: files) ?? [$0] }).filter { $0.find() == nil }
    }

    private static func downloads(_ converters: [any Converter]) -> [Download] {
        var seen: Set<String> = []
        return converters.flatMap(\.info.tools).compactMap { if case .download(let download, _) = $0 { download } else { nil } }.filter { seen.insert($0.id).inserted }
    }

    /// The options that work for all the dragged files that any converter understands. A file that already is what
    /// the option makes doesn't stand in the way: with a PDF and a Word file, "PDF" converts the Word file.
    /// Then the options for any file or folder, such as Zip, if they work for everything dragged.
    /// Options hidden for any of the dragged kinds of files are left out.
    public func options(for files: [URL], hiding hidden: HiddenOptions = HiddenOptions()) -> [WheelOption] {
        func shown(_ files: [URL]) -> [WheelOption] {
            let kinds = Set(files.map(kind(of:)))
            return options.filter { option in !kinds.contains { hidden.contains(option, for: $0) } }
        }
        let known = files.filter { file in converters.contains { $0.info.accepts(file) } }
        let chosen = Set((specificOptions(for: known, from: shown(known)) + shown(files).filter { isBroad($0, for: files) || (!files.isEmpty && extras.contains($0)) }).map(\.id))
        return options.filter { chosen.contains($0.id) }
    }

    /// What the settings call this file. A type that no converter names is just some other file.
    public func kind(of file: URL) -> FileKind {
        converters.contains { $0.info.accepts(file) } ? FileKind(type: file.pathExtension) : .other
    }

    private func isBroad(_ option: WheelOption, for files: [URL]) -> Bool {
        let candidates = converters(for: option)
        guard !files.isEmpty, candidates.contains(where: \.info.isBroad) else { return false }
        if let combining = candidates.first(where: { $0 is any CombiningConverter }) as? any CombiningConverter {
            return combining.fits(files.count) && files.allSatisfy(combining.info.takes)
        }
        return files.allSatisfy { file in candidates.contains { $0.info.takes(file) } }
    }

    private func specificOptions(for known: [URL], from options: [WheelOption]) -> [WheelOption] {
        guard !known.isEmpty else { return [] }
        let fitting = options.filter { option in
            let candidates = converters(for: option)
            if let combining = candidates.first(where: { $0 is any CombiningConverter }) as? any CombiningConverter {
                return combining.fits(known.count) && known.allSatisfy(combining.info.accepts)
            }
            func converts(_ file: URL) -> Bool { candidates.contains { $0.info.accepts(file) && (known.count == 1 || !$0.info.oneFileOnly) } }
            return known.contains(where: converts) && known.allSatisfy { converts($0) || option.isAlready($0) }
        }
        if !fitting.isEmpty { return fitting }
        // A mixture that nothing handles completely: offer the first option that helps some of it.
        return options.first { option in
            converters(for: option).contains { converter in
                !(converter is any CombiningConverter) && !converter.info.oneFileOnly && known.contains(where: converter.info.accepts)
            }
        }.map { [$0] } ?? []
    }

    /// Runs an option on every file; one failure never stops the others.
    /// Call it off the main thread: some converters draw on the main thread meanwhile.
    public func run(_ option: WheelOption, on files: [URL], job: Job = Job()) -> [ConversionResult] {
        let candidates = converters(for: option), files = files.map(Inputs.marked)
        if let combining = candidates.first(where: { $0 is any CombiningConverter }) as? any CombiningConverter {
            job.converter = combining.info
            return combining.combine(files, job: job)
        }
        let singles = candidates.compactMap { $0 as? any FileConverter }
        return files.enumerated().map { index, file in
            job.begin(file: index + 1, of: files.count, source: file)
            return ConversionResult(source: file, outcome: ConversionError.catching {
                if job.isCancelled { throw ConversionError.cancelled }
                try Inputs.check(file, allowingFolders: singles.contains { $0.info.acceptsFolders })
                if let converter = singles.first(where: { $0.info.accepts(file) }) ?? singles.first(where: { $0.info.takes(file) }) {
                    job.converter = converter.info
                    return try converter.convert(file, job: job)
                }
                if option.isAlready(file) { throw ConversionError.already(option.title) }
                let isUnknown = !converters.contains { $0.info.accepts(file) }
                if isUnknown, let converter = singles.first(where: { $0.recognizes(file) }) {
                    job.converter = converter.info
                    return try converter.convert(file, job: job)
                }
                throw ConversionError.unsupported
            })
        }
    }

    /// The IDs of the converters that may work on these files. Never too few: all of the option's if a file is in doubt.
    public func workers(for option: WheelOption, files: [URL]) -> Set<String> {
        let all = converters(for: option)
        guard files.allSatisfy({ file in all.contains { $0.info.takes(file) } }) else { return Set(all.map(\.info.id)) }
        return Set(all.filter { converter in files.contains(where: converter.info.takes) }.flatMap { converter in
            [converter.info.id] + ((converter as? any StepsConverter)?.steps.workers(for: files).map(\.info.id) ?? [])
        })
    }

    private func converters(for option: WheelOption) -> [any Converter] { converters.filter { $0.info.option.id == option.id } }

    /// Mistakes that would confuse the wheel. Every build checks this and stops if there are any.
    public func problems() -> [String] {
        var problems: [String] = []
        for (id, group) in Dictionary(grouping: converters, by: \.info.id) where group.count > 1 {
            problems.append("Duplicate converter ID \"\(id)\", used by \(group.map { String(describing: type(of: $0)) }.sorted().joined(separator: " and ")).")
        }
        for (id, group) in Dictionary(grouping: converters, by: \.info.option.id) {
            let ids = group.map(\.info.id).sorted().joined(separator: ", ")
            if group.contains(where: { $0.info.option != group[0].info.option }) {
                problems.append("Option \"\(id)\" is described differently by \(ids). Converters that share an option must declare it identically.")
            }
            if group.count > 1, group.contains(where: { $0 is any CombiningConverter }) {
                problems.append("Option \"\(id)\" combines files, so only one converter can use it, not \(ids).")
            }
            for (what, broad) in [("any file", group.filter(\.info.acceptsAnyFile)), ("folders", group.filter(\.info.acceptsFolders))] where broad.count > 1 {
                problems.append("Two converters turn \(what) into \"\(id)\": \(broad.map(\.info.id).sorted().joined(separator: ", ")).")
            }
            for (type, both) in Dictionary(grouping: group.flatMap { c in c.info.accepts.map { ($0, c.info.id) } }, by: \.0) where both.count > 1 {
                problems.append("Two converters turn .\(type) into \"\(id)\": \(both.map(\.1).sorted().joined(separator: ", ")).")
            }
        }
        for (id, options) in Dictionary(grouping: converters.map(\.info.option), by: \.group.id) where options.contains(where: { $0.group != options[0].group }) {
            problems.append("Wheel group \"\(id)\" is described differently by options \(Set(options.map(\.id)).sorted().joined(separator: ", ")).")
        }
        for info in converters.map(\.info) {
            if info.id.range(of: "^[a-z0-9]+(-[a-z0-9]+)*$", options: .regularExpression) == nil {
                problems.append("Converter ID \"\(info.id)\" should be lower-case words joined by dashes.")
            }
            if (info.accepts.isEmpty && !info.isBroad) || info.produces.isEmpty { problems.append("\(info.id) must say what it accepts and produces.") }
            for type in info.accepts + info.produces where type != type.lowercased() || type.hasPrefix(".") {
                problems.append("\(info.id): write the type \"\(type)\" in lower case without a dot.")
            }
            if Set(info.settings.map(\.id)).count < info.settings.count { problems.append("\(info.id) has two settings with the same ID.") }
            for setting in info.settings {
                let ids = setting.choices.map(\.id)
                if !(2...4).contains(ids.count) || Set(ids).count < ids.count { problems.append("\(info.id): the setting \"\(setting.id)\" needs 2 to 4 choices with different IDs.") }
                if !ids.contains(setting.usual) { problems.append("\(info.id): the usual choice \"\(setting.usual)\" of \"\(setting.id)\" isn't one of its choices.") }
            }
        }
        return problems.sorted()
    }
}

public enum Inputs {
    /// Checks that a dropped item is a file that can be read, or a folder if the converter has `acceptsFolders`.
    /// Converters that combine files must call this for each.
    public static func check(_ file: URL, allowingFolders: Bool = false) throws {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: file.path, isDirectory: &isDirectory) else { throw ConversionError.missing }
        if isDirectory.boolValue, !allowingFolders { throw ConversionError.isFolder }
        guard FileManager.default.isReadableFile(atPath: file.path) else { throw ConversionError.unreadable("permission denied") }
    }

    /// The same address, but with `hasDirectoryPath` telling the truth. Looks at the disk.
    static func marked(_ file: URL) -> URL {
        var isDirectory: ObjCBool = false
        guard !file.hasDirectoryPath, FileManager.default.fileExists(atPath: file.path, isDirectory: &isDirectory), isDirectory.boolValue else { return file }
        return URL(fileURLWithPath: file.path, isDirectory: true)
    }
}

extension URL {
    /// The file name without its extension. A folder's whole name, because "Notes 1.2" has none.
    public var baseName: String { hasDirectoryPath ? lastPathComponent : deletingPathExtension().lastPathComponent }
}
