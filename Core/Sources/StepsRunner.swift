import Foundation

/// Runs the owner's combined option. The catalog treats it like any other converter.
protocol StepsConverter: Converter {
    var steps: StepsRunner { get }
}

/// For options whose steps handle one file at a time.
struct SingleSteps: FileConverter, StepsConverter {
    let steps: StepsRunner
    var info: ConverterInfo { steps.info }
    func input(for files: [URL]) throws -> InputRequest? { try steps.input(for: files) }
    func convert(_ file: URL, job: Job) throws -> Output { try steps.run([file], job: job)[0].outcome.get() }
}

/// For options with a step that needs all files at once, such as Merge.
struct JoiningSteps: CombiningConverter, StepsConverter {
    let steps: StepsRunner
    let minimumFiles: Int
    let maximumFiles: Int
    var info: ConverterInfo { steps.info }
    func input(for files: [URL]) throws -> InputRequest? { try steps.input(for: files) }
    func combine(_ files: [URL], job: Job) -> [ConversionResult] {
        // Saved results first, as for every converter that combines.
        let results = steps.run(files, job: job)
        return results.filter { (try? $0.outcome.get()) != nil } + results.filter { (try? $0.outcome.get()) == nil }
    }
}

struct StepsRunner {
    let option: CombinedOption
    let rules: StepRules
    let info: ConverterInfo

    static func converter(_ option: CombinedOption, _ place: Int, _ rules: StepRules) -> any Converter {
        let types = rules.types(option.steps, kind: option.kind)
        // With a step missing, it stays on the wheel for the files it used to take as far as that can be told, and says what is wrong.
        let accepts = types.isEmpty ? Set(option.steps.first.map { rules.candidates($0.option) }?.flatMap(\.info.accepts) ?? []).filter { FileKind(type: $0) == option.kind } : types
        let last = option.steps.last.map { rules.candidates($0.option) } ?? []
        let info = ConverterInfo(id: option.id, option: option.wheelOption(place), accepts: accepts.sorted(), produces: Set(last.flatMap(\.info.produces)).sorted(),
                                 suggestsSharing: option.steps.contains { rules.candidates($0.option).contains { $0.info.suggestsSharing } })
        let runner = StepsRunner(option: option, rules: rules, info: info)
        let joining = option.steps.enumerated().compactMap { place, step in
            rules.candidates(step.option).lazy.compactMap { $0 as? any CombiningConverter }.first.map { (place, $0) }
        }
        guard let (first, converter) = joining.first else { return SingleSteps(steps: runner) }
        // After another step, one file may have become several.
        return JoiningSteps(steps: runner, minimumFiles: first == 0 ? converter.minimumFiles : 1, maximumFiles: first == 0 ? converter.maximumFiles : .max)
    }

    func workers(for files: [URL]) -> [any Converter] {
        rules.workers(option.steps, types: Set(files.map { $0.pathExtension.lowercased() }).intersection(info.accepts))
    }

    /// Refuses at once if a step or the folder is gone. Asks for a password now, so that nobody has to wait for the question.
    func input(for files: [URL]) throws -> InputRequest? {
        if let problem = rules.problem(option) { throw ConversionError(problem) }
        let needed = Set(workers(for: files).map(\.info.id))
        for (place, step) in option.steps.enumerated() {
            for converter in rules.candidates(step.option) where needed.contains(converter.info.id) {
                let own = files.filter(converter.info.takes), type = converter.info.accepts.contains("pdf") ? "pdf" : converter.info.accepts.first ?? "txt"
                guard let request = try place == 0 && !own.isEmpty ? converter.input(for: own) : Sample.with(type, { try converter.input(for: [$0]) }) else { continue }
                if !request.isPassword { if step.answer == nil { throw ConversionError("Step \(place + 1), \(step.title), needs a choice from you. Make it in Settings, under My steps.") } }
                else if !request.isOptional { return request }
            }
        }
        return nil
    }

    /// One dropped file on its way, or what several of them became.
    private struct Track {
        let source: URL
        let base: String
        /// Files, or folders with files in them.
        var items: [URL]
        var notes: [String] = []
        var stillInside: [String] = []
        var isJoined = false
    }

    /// Everything happens in one private folder. Only finished results leave it, so there is nothing to tidy up elsewhere.
    func run(_ files: [URL], job: Job) -> [ConversionResult] {
        func all(_ error: ConversionError) -> [ConversionResult] { files.map { ConversionResult(source: $0, outcome: .failure(error)) } }
        if let problem = rules.problem(option) { return all(ConversionError(problem)) }
        do {
            return try job.withTemporaryFolder { work in run(files, in: work, job: job) }
        } catch { return all(error as? ConversionError ?? .unreadable(error.localizedDescription)) }
    }

    private func run(_ files: [URL], in work: URL, job: Job) -> [ConversionResult] {
        var failures: [ConversionResult] = [], tracks: [Track] = []
        for file in files {
            switch ConversionError.catching({ try Inputs.check(file) }) {
            case .success: tracks.append(Track(source: file, base: file.baseName, items: [file]))
            case .failure(let error): failures.append(ConversionResult(source: file, outcome: .failure(error)))
            }
        }
        for (place, saved) in option.steps.enumerated() where !tracks.isEmpty {
            let step = saved.called(rules.title(saved, job.settings))
            let desk = Desk(work: work, place: place, steps: option.steps.count, title: step.title, job: job)
            let joining = rules.candidates(step.option).lazy.compactMap { $0 as? any CombiningConverter }.first
            if let joining {
                let (joined, problems) = join(tracks, with: joining, step, desk, files.count)
                tracks = joined.map { [$0] } ?? []
                failures += problems
            } else {
                var next: [Track] = []
                let count = tracks.count
                for (index, track) in tracks.enumerated() {
                    switch ConversionError.catching({ try advance(track, step, desk, part: (index, count)) }) {
                    case .success(let track): next.append(track)
                    case .failure(let error): failures.append(ConversionResult(source: track.source, outcome: .failure(desk.explain(error))))
                    }
                }
                tracks = next
            }
        }
        return tracks.map { track in ConversionResult(source: track.source, outcome: ConversionError.catching { try save(track, in: work, job: job) }) } + failures
    }

    // MARK: Steps

    /// Where one step does its work, and how it says so.
    private final class Desk {
        let work: URL, place: Int, steps: Int, title: String, job: Job
        private var folders = 0

        init(work: URL, place: Int, steps: Int, title: String, job: Job) { (self.work, self.place, self.steps, self.title, self.job) = (work, place, steps, title, job) }

        func newFolder() throws -> URL {
            folders += 1
            let folder = work.appendingPathComponent("\(place + 1)-\(folders)", isDirectory: true)
            do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) } catch { throw ConversionError.cannotWrite(error.localizedDescription) }
            return folder
        }

        /// Runs `body` with a job of its own, which can only save in a new folder here and stops together with the drop.
        func run<T>(_ inner: Job, _ converter: ConverterInfo, source: URL, from start: Double, to end: Double, _ body: () throws -> T) throws -> T {
            if job.isCancelled { throw ConversionError.cancelled }
            inner.destination = try newFolder()
            inner.savesOnlyInDestination = true
            inner.settings = job.settings
            inner.converter = converter
            inner.begin(file: 1, of: 1, source: source)
            func report(_ fraction: Double) { job.report((Double(place) + start + (end - start) * fraction) / Double(steps), "Step \(place + 1) of \(steps): \(title)") }
            report(0)
            inner.onProgress { report($0.fraction ?? 0) }
            return try job.whileCancellable(stop: { inner.cancel() }) { try body() }
        }

        func explain(_ error: ConversionError) -> ConversionError {
            let step = "step \(place + 1), \(title)"
            return error.isStop ? .stopped(during: step) : ConversionError("\(step): \(error.message)")
        }
    }

    /// A job with what the owner chose for this step.
    private func job(_ step: CombinedOption.Step, _ converter: any Converter, _ files: [URL], _ job: Job) throws -> Job {
        guard let request = try converter.input(for: files) else { return Job() }
        guard request.isPassword else { return try request.job(step.answer) }
        if request.isOptional { return Job() }
        let secret = try job.password()
        if let problem = request.check(secret) { throw ConversionError(problem) }
        return Job(password: secret)
    }

    private func advance(_ track: Track, _ step: CombinedOption.Step, _ desk: Desk, part: (index: Int, count: Int)) throws -> Track {
        var track = track, results: [URL] = []
        let files = track.items.flatMap(Self.files), isOne = files.count == 1
        for (index, file) in files.enumerated() {
            guard let converter = rules.converter(step.option, for: file.pathExtension.lowercased()) as? any FileConverter else { throw ConversionError.unsupported }
            func named(_ words: String) -> String { isOne ? words : "\(file.lastPathComponent): \(words)" }
            func share(_ done: Int) -> Double { (Double(part.index) + Double(done) / Double(files.count)) / Double(part.count) }
            do {
                let inner = try job(step, converter, [file], desk.job)
                let output = try desk.run(inner, converter.info, source: track.source, from: share(index), to: share(index + 1)) { try converter.convert(file, job: inner) }
                // Undoes "report compressed": the steps don't leave their marks on the name.
                results.append(Self.renamed(output.url, to: file.baseName))
                if let note = output.note { track.notes.append(named("\(step.title): \(note)")) }
                track.stillInside += output.stillInside.map(named)
            } catch let error as ConversionError where error.isNothingToDo {
                results.append(file)
                track.notes.append(named("\(step.title): \(error.message.replacingOccurrences(of: ", so nothing was saved", with: ""))"))
                track.stillInside += error.stillInside.map(named)
            } catch let error as ConversionError where !isOne && !error.isStop {
                throw ConversionError("\(file.lastPathComponent): \(error.message)")
            }
        }
        track.items = results
        return track
    }

    private func join(_ tracks: [Track], with converter: any CombiningConverter, _ step: CombinedOption.Step, _ desk: Desk, _ dropped: Int) -> (Track?, [ConversionResult]) {
        func source(of file: URL) -> URL { tracks.first { track in track.items.contains { file.path == $0.path || file.path.hasPrefix($0.path + "/") } }?.source ?? tracks[0].source }
        let files = tracks.flatMap { $0.items.flatMap { converter.info.acceptsFolders ? [$0] : Self.files($0) } }
        let results: [ConversionResult]
        switch ConversionError.catching({ () -> [ConversionResult] in
            guard converter.fits(files.count) else { throw ConversionError("it needs at least \(converter.minimumFiles) files") }
            let inner = try job(step, converter, files, desk.job)
            return try desk.run(inner, converter.info, source: tracks[0].source, from: 0, to: 1) { converter.combine(files, job: inner) }
        }) {
        case .success(let done): results = done
        case .failure(let error): return (nil, tracks.map { ConversionResult(source: $0.source, outcome: .failure(desk.explain(error))) })
        }
        var joined: Track?, failures: [ConversionResult] = []
        for result in results {
            switch result.outcome {
            case .success(let output):
                let base = dropped == 1 ? tracks[0].base : option.title
                joined = Track(source: tracks[0].source, base: base, items: [Self.renamed(output.url, to: base)],
                               notes: tracks.flatMap(\.notes) + [output.note.map { "\(step.title): \($0)" }].compactMap { $0 },
                               stillInside: tracks.flatMap(\.stillInside) + output.stillInside, isJoined: dropped > 1)
            case .failure(let error): failures.append(ConversionResult(source: source(of: result.source), outcome: .failure(desk.explain(error))))
            }
        }
        // One bad page of a file is one problem with that file.
        var seen: Set<String> = []
        return (joined, failures.filter { seen.insert($0.source.path).inserted })
    }

    /// A file itself, or every file in a folder, in the order of their names.
    private static func files(_ item: URL) -> [URL] {
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: item.path, isDirectory: &isFolder), isFolder.boolValue else { return [item] }
        return ((try? FileManager.default.contentsOfDirectory(atPath: item.path)) ?? []).filter { $0 != ".DS_Store" }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }.flatMap { files(item.appendingPathComponent($0, isDirectory: false)) }
    }

    /// Only for what a step has just made in its own folder.
    private static func renamed(_ made: URL, to base: String) -> URL {
        let ending = made.hasDirectoryPath || made.pathExtension.isEmpty ? "" : ".\(made.pathExtension)"
        var isFolder: ObjCBool = false
        FileManager.default.fileExists(atPath: made.path, isDirectory: &isFolder)
        let wanted = made.deletingLastPathComponent().appendingPathComponent(Job.fileName(base, ending: isFolder.boolValue ? "" : ending), isDirectory: false)
        return wanted.path != made.path && renamex_np(made.path, wanted.path, UInt32(RENAME_EXCL)) == 0 ? wanted : made
    }

    // MARK: Saving

    private func save(_ track: Track, in work: URL, job: Job) throws -> Output {
        if job.isCancelled { throw ConversionError.stopped(during: "the last step, saving") }
        let isUnchanged = track.items.map(\.path) == [track.source.path] && !track.isJoined
        if isUnchanged, option.ending == nil {
            throw ConversionError.nothingToDo("none of the steps had anything to do, so nothing was saved", stillInside: track.stillInside)
        }
        let finished = try gathered(track, in: work), home = track.source.deletingLastPathComponent()
        var isFolder: ObjCBool = false
        FileManager.default.fileExists(atPath: finished.path, isDirectory: &isFolder)
        let type = finished.pathExtension

        func save(in folder: URL, name: String) throws -> Output {
            if isFolder.boolValue { return try job.saveFolder(copying: finished, in: folder, name: name) }
            return Output(url: try job.save(fileAt: finished, in: folder, name: name, type: type))
        }
        func saveAsUsual() throws -> Output {
            // Beside "report.pdf", another PDF needs another name.
            let isSameType = !isFolder.boolValue && !track.isJoined && type.lowercased() == track.source.pathExtension.lowercased()
            return try save(in: home, name: isSameType ? "\(track.base) \(option.title)" : track.base)
        }

        var output: Output, notes = track.notes
        if let ending = option.ending {
            guard ending.isThere else { throw ConversionError.folderMissing(ending.url.lastPathComponent) }
            let before = job.saved.count, usual = job.destination
            // Into this folder or not at all: never quietly somewhere else.
            job.destination = nil
            defer { job.destination = usual }
            output = try save(in: ending.url, name: track.base)
            if ending.copies {
                job.destination = usual
                let copy = output.url
                do { output = try saveAsUsual() } catch {
                    job.takeBack(after: before)
                    throw error
                }
                job.markAsCopy(copy)
            }
            notes.append("\(ending.copies ? "Copied" : "Moved") to “\(ending.url.lastPathComponent)”\(ending.copies ? " as well" : "")")
        } else { output = try saveAsUsual() }

        var seen: Set<String> = []
        notes = (notes + [output.note].compactMap { $0 }).filter { seen.insert($0).inserted }
        if notes.count > 4 { notes = notes.prefix(2) + ["\(notes.count - 3) more"] + notes.suffix(1) }
        output.note = notes.isEmpty ? nil : notes.joined(separator: " · ")
        output.stillInside = track.stillInside.filter { seen.insert($0).inserted }
        return output
    }

    /// One file or one folder with everything in it. The original itself is only ever read.
    private func gathered(_ track: Track, in work: URL) throws -> URL {
        if track.items.count == 1 { return track.items[0] }
        let folder = work.appendingPathComponent("finished-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for item in track.items {
                let base = item.deletingPathExtension().lastPathComponent, ending = item.pathExtension.isEmpty ? "" : ".\(item.pathExtension)"
                var target = folder.appendingPathComponent(item.lastPathComponent, isDirectory: false), number = 2
                while FileManager.default.fileExists(atPath: target.path) {
                    target = folder.appendingPathComponent(Job.fileName(base, ending: " \(number)\(ending)"), isDirectory: false)
                    number += 1
                }
                if item.path.hasPrefix(work.path + "/") { try FileManager.default.moveItem(at: item, to: target) } else { try FileManager.default.copyItem(at: item, to: target) }
            }
        } catch { throw ConversionError.cannotWrite(error.localizedDescription) }
        return folder
    }
}

extension Catalog {
    /// The same converters, with the owner's own options.
    public func with(_ combined: [CombinedOption]) -> Catalog {
        guard !combined.isEmpty else { return Catalog(converters.filter { !($0 is any StepsConverter) }, extras: extras) }
        let rules = StepRules(self)
        let own = combined.prefix(CombinedOption.limit).enumerated().filter { !$0.element.steps.isEmpty }.map { StepsRunner.converter($0.element, $0.offset, rules) }
        return Catalog(rules.converters + own, extras: extras)
    }
}
