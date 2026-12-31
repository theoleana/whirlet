import Foundation

extension WheelOption {
    /// Gives the files themselves new names. The app does it; no converter makes anything.
    /// A slice of its own beside Share, in the same place for every kind of file.
    public static let rename = WheelOption(id: "rename", title: "Rename", symbol: "pencil", order: 8800, group: WheelGroup(id: "rename", title: "Rename", symbol: "pencil", order: 800))
}

/// Dropped files that may get new names: looks at the disk once, and then says what every file would be called.
public struct RenameBatch {
    public enum Order: Int, CaseIterable, Sendable {
        case name, oldest, newest

        public var title: String {
            switch self {
            case .name: "By name"
            case .oldest: "Oldest first"
            case .newest: "Newest first"
            }
        }
    }

    public struct Row: Equatable {
        public let file: URL
        /// The new name as it is on the disk.
        public let name: String
        /// Why this file can't have this name, or nil.
        public let problem: String?

        /// As Finder shows them.
        public var oldTitle: String { RenameBatch.shown(file.lastPathComponent) }
        public var newTitle: String { RenameBatch.shown(name) }
        public var changes: Bool { file.lastPathComponent != name }
    }

    struct Item {
        let file: URL
        /// With the dot, such as ".pdf". Empty if there is none.
        let ending: String
        let date: Date
        /// Why this file can't be renamed at all.
        let problem: String?
        var base: String { String(file.lastPathComponent.dropLast(ending.count)) }
        var folder: String { file.deletingLastPathComponent().path }
    }

    let items: [Item]
    /// The names in each folder when the files were dropped, as `key`.
    private let taken: [String: Set<String>]

    /// Looks at the disk, so call it off the main thread.
    public init(_ files: [URL]) {
        var seen: Set<String> = []
        // The folder's real address, but a link itself stays a link.
        let files = files.map { $0.deletingLastPathComponent().resolvingSymlinksInPath().appendingPathComponent($0.lastPathComponent, isDirectory: false) }.filter { seen.insert($0.path).inserted }
        items = files.map { file in
            let values = try? file.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
            return Item(file: file, ending: Self.ending(file), date: values?.creationDate ?? values?.contentModificationDate ?? .distantPast, problem: Self.standingProblem(file, among: seen))
        }
        var taken: [String: Set<String>] = [:]
        for folder in Set(items.map(\.folder)) { taken[folder] = Set(((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).map(Self.key)) }
        self.taken = taken
    }

    public var count: Int { items.count }
    /// For the name field: one file's own name without its ending. With several, what they have in common, such as "Lecture" for "Lecture 4" and "Lecture 7".
    public var suggested: String {
        guard let first = items.first else { return "" }
        guard items.count > 1 else { return Self.shown(first.base) }
        var common = items.dropFirst().reduce(first.base) { $0.commonPrefix(with: $1.base) }
        // "Report" and "Repair" have no word in common.
        if common.last?.isLetter == true, items.contains(where: { $0.base.dropFirst(common.count).first?.isLetter == true }) { common = String(common[..<(common.lastIndex { !$0.isLetter } ?? common.startIndex)]) }
        return Self.shown(common.trimmingCharacters(in: CharacterSet(charactersIn: " -_.,(#").union(.decimalDigits)))
    }

    /// What every file would be called, in the order of the numbers. `typed` is the name without number and ending.
    /// One file gets just the name; several get "Name 1", "Name 2" and so on. Without a name, they keep theirs.
    public func rows(_ typed: String, start: Int = 1, order: Order = .name) -> [Row] {
        let base = clean(typed)
        let names = sorted(order).enumerated().map { index, item in (item, base.isEmpty ? item.file.lastPathComponent : items.count == 1 ? base + item.ending : "\(base) \(start + index)\(item.ending)") }
        // Names that become free, because their files get others.
        let leaving = Set(names.filter { $0.0.file.lastPathComponent != $0.1 }.map { "\($0.0.folder)/\(Self.key($0.0.file.lastPathComponent))" })
        return names.map { item, name in
            let isTaken = taken[item.folder]?.contains(Self.key(name)) == true && !leaving.contains("\(item.folder)/\(Self.key(name))")
            // A file that keeps its name isn't touched, so nothing can be wrong with it.
            let problem = item.file.lastPathComponent == name ? nil : item.problem ?? (name.utf8.count > 255 ? "that name is too long" : isTaken ? Self.nameTaken : nil)
            return Row(file: item.file, name: name, problem: problem)
        }
    }

    /// What is wrong with the typed name itself, or nil. An empty one isn't a mistake yet.
    public func problem(_ typed: String) -> String? {
        if typed.contains(":") { return "A name can't have a colon in it." }
        // The Mac hides such files.
        if clean(typed).hasPrefix("."), !items.allSatisfy({ $0.file.lastPathComponent.hasPrefix(".") }) { return "A name can't start with a dot." }
        return nil
    }

    public func isEmpty(_ typed: String) -> Bool { clean(typed).isEmpty }

    /// Without spaces around it or an ending that the files have anyway, and as it is stored: Finder shows ":" as "/".
    private func clean(_ typed: String) -> String {
        var name = typed.components(separatedBy: .controlCharacters.union(.newlines)).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        if let ending = items.map(\.ending).first(where: { !$0.isEmpty && name.lowercased().hasSuffix($0.lowercased()) }) {
            name = String(name.dropLast(ending.count)).trimmingCharacters(in: .whitespaces)
        }
        return name.replacingOccurrences(of: "/", with: ":")
    }

    private func sorted(_ order: Order) -> [Item] {
        func byName(_ a: Item, _ b: Item) -> Bool {
            let order = a.file.lastPathComponent.localizedStandardCompare(b.file.lastPathComponent)
            return order == .orderedSame ? a.file.path < b.file.path : order == .orderedAscending
        }
        switch order {
        case .name: return items.sorted(by: byName)
        case .oldest: return items.sorted { $0.date == $1.date ? byName($0, $1) : $0.date < $1.date }
        case .newest: return items.sorted { $0.date == $1.date ? byName($0, $1) : $0.date > $1.date }
        }
    }

    public static let nameTaken = "that name is already used in this folder"
    static func shown(_ name: String) -> String { name.replacingOccurrences(of: ":", with: "/") }
    /// Most disks treat "Notes" and "notes" as the same name, and so does this on all of them.
    static func key(_ name: String) -> String { name.precomposedStringWithCanonicalMapping.lowercased() }

    /// "Notes 1.2" is a folder without an ending, but "Pages.app" has one.
    static func ending(_ file: URL) -> String {
        let name = file.lastPathComponent, ending = file.pathExtension
        guard !ending.isEmpty else { return "" }
        if SavedItem.Stamp(file)?.isFolder == true, (try? file.resourceValues(forKeys: [.isPackageKey]))?.isPackage != true { return "" }
        let both = ".tar." + ending
        return name.lowercased().hasSuffix(both.lowercased()) && name.count > both.count ? String(name.suffix(both.count)) : "." + ending
    }

    private static func standingProblem(_ file: URL, among all: Set<String>) -> String? {
        guard SavedItem.Stamp(file) != nil else { return ConversionError.missing.message }
        if (try? file.resourceValues(forKeys: [.isVolumeKey]))?.isVolume == true { return "a whole disk can't be renamed here" }
        if FolderMove.belongsToAnApp(file) { return "it's kept inside another app, so its name stays" }
        if FolderMove.isLocked(file) { return "it's locked" }
        if access(file.deletingLastPathComponent().path, W_OK) != 0 { return "this folder can't be changed" }
        var parent = file.deletingLastPathComponent()
        while parent.pathComponents.count > 1 {
            if all.contains(parent.path) { return "it's inside \(shown(parent.lastPathComponent)), which is being renamed too" }
            parent = parent.deletingLastPathComponent()
        }
        return nil
    }
}

/// Gives files new names in the folders they are in: all of them or none. If one can't be renamed, the others get their old names back.
/// Nothing is ever overwritten: the system itself refuses a name that is taken.
public struct Renaming {
    public struct Step: Equatable {
        public let from: URL, to: URL
        public init(from: URL, to: URL) { (self.from, self.to) = (from, to) }
    }

    /// Replaced in tests.
    var rename: (URL, URL) throws -> Void = { from, to in
        guard let stamp = SavedItem.Stamp(from) else { throw ConversionError.missing }
        try FolderMove(to: to.deletingLastPathComponent()).rename(from, to: to, isFolder: stamp.isFolder)
    }

    public init() {}

    /// Call it off the main thread.
    public func run(_ rows: [RenameBatch.Row], job: Job = Job()) -> (feedback: Feedback, record: Undoable?) {
        let steps = rows.filter(\.changes).map { Step(from: $0.file, to: $0.file.deletingLastPathComponent().appendingPathComponent($0.name, isDirectory: false)) }
        switch carryOut(steps, job: job) {
        case .done:
            let title = steps.count == 1 ? "Renamed to \(RenameBatch.shown(steps[0].to.lastPathComponent))" : "Renamed \(steps.count) items"
            return (Feedback(title: title, details: []), RenameRecord(steps))
        case .refused(let problem, let stuck):
            let isStopped = problem == nil
            var details = [problem].compactMap { $0 }
            if stuck.isEmpty, steps.count > 1 { details.append("Nothing was renamed: all of them have their old names.") }
            details += stuck.map { "\(RenameBatch.shown($0.from.lastPathComponent)) couldn't get its old name back and is now \(RenameBatch.shown($0.to.lastPathComponent)). Undo tries again." }
            if details.count > 5 { details = details.prefix(4) + ["…and \(details.count - 4) more"] }
            return (Feedback(title: isStopped ? "Stopped" : steps.count == 1 ? "Couldn't rename this" : "Couldn't rename these \(steps.count) items", details: details, isFailure: !isStopped || !stuck.isEmpty), RenameRecord(stuck))
        }
    }

    enum Outcome {
        case done
        /// `stuck` is what couldn't even be put back: `from` is the old name, `to` where it is now. Nearly always empty.
        case refused(problem: String?, stuck: [Step])
    }

    /// The order matters: with "1" to "2" and "2" to "3", "2" goes first. Only files that swap names wait under another name for a moment.
    func carryOut(_ steps: [Step], job: Job = Job()) -> Outcome {
        var waiting = steps.map { (now: $0.from, step: $0) }, done: [(from: URL, to: URL, step: Step)] = []
        func go(_ index: Int, to target: URL) throws {
            let item = waiting[index]
            try rename(item.now, target)
            done.append((item.now, target, item.step))
            if target == item.step.to { waiting.remove(at: index) } else { waiting[index].now = target }
        }
        while !waiting.isEmpty {
            let occupied = Set(waiting.map { Self.place($0.now) })
            // Its new name isn't held by a file that still has to move on, or by itself in other letters.
            let free = waiting.indices.last { !occupied.contains(Self.place(waiting[$0].step.to)) }
            let index = free ?? waiting.firstIndex { $0.now == $0.step.from } ?? 0, item = waiting[index]
            do {
                if job.isCancelled { throw ConversionError.cancelled }
                if free != nil { try go(index, to: item.step.to) } else { try go(index, to: Self.between(item.step.from)) }
            } catch {
                var stuck: [Step] = []
                var lost: Set<String> = []
                // Backwards through everything, so that each old name is free again when its turn comes.
                for move in done.reversed() where !lost.contains(move.step.from.path) {
                    do { try rename(move.to, move.from) } catch {
                        lost.insert(move.step.from.path)
                        stuck.append(Step(from: move.step.from, to: move.to))
                    }
                }
                if let error = error as? ConversionError, error == .cancelled { return .refused(problem: nil, stuck: stuck) }
                return .refused(problem: "\(RenameBatch.shown(item.step.from.lastPathComponent)): \(Self.words(error, item.step.from)).", stuck: stuck)
            }
        }
        return .done
    }

    private static func place(_ file: URL) -> String { "\(file.deletingLastPathComponent().path)/\(RenameBatch.key(file.lastPathComponent))" }

    /// A name that says what it is, in case the Mac loses power at that very moment.
    private static func between(_ file: URL) -> URL {
        file.deletingLastPathComponent().appendingPathComponent(Job.fileName(file.deletingPathExtension().lastPathComponent, ending: " (renaming \(UUID().uuidString.prefix(8)))" + (file.pathExtension.isEmpty ? "" : "." + file.pathExtension)), isDirectory: false)
    }

    private static func words(_ error: Error, _ file: URL) -> String {
        guard let problem = error as? FolderMove.Problem else { return (error as? ConversionError)?.message ?? error.localizedDescription }
        switch problem.code {
        case EEXIST, ENOTEMPTY: return RenameBatch.nameTaken
        case EPERM, EACCES: return FolderMove.isLocked(file) ? "it's locked" : "macOS doesn't allow it"
        case ENAMETOOLONG: return "that name is too long"
        case ENOENT: return ConversionError.missing.message
        default: return String(cString: strerror(problem.code))
        }
    }
}

/// What one renaming did. Undo gives the files their old names back, as they are now, also if they were edited since.
struct RenameRecord: Undoable {
    struct Item {
        let step: Renaming.Step
        let stamp: SavedItem.Stamp
    }
    let items: [Item]

    /// Nil if nothing was renamed.
    init?(_ steps: [Renaming.Step]) { self.init(items: steps.compactMap { step in SavedItem.Stamp(step.to).map { Item(step: step, stamp: $0) } }) }

    private init?(items: [Item]) {
        guard !items.isEmpty else { return nil }
        self.items = items
    }

    private static func now(_ item: Item) -> String { RenameBatch.shown(item.step.to.lastPathComponent) }
    private static func old(_ item: Item) -> String { RenameBatch.shown(item.step.from.lastPathComponent) }

    var name: String { items.count == 1 ? Self.now(items[0]) : "\(Self.now(items[0])) and \(items.count - 1) more" }
    var explanation: String { items.count == 1 ? "Gives the file its old name back: \(Self.old(items[0]))." : "Gives the \(items.count) files their old names back." }

    /// A file that is gone, or whose old name is taken by now, doesn't keep the others from getting theirs.
    func takeBack() -> (feedback: Feedback, rest: Undoable?) {
        var problems: [String] = [], later: [Item] = []
        var ready = items.filter { item in
            guard let now = SavedItem.Stamp(item.step.to) else { problems.append("\(Self.now(item)) was already moved, renamed or deleted."); return false }
            guard now.disk == item.stamp.disk, now.number == item.stamp.number else { problems.append("\(Self.now(item)) was replaced since, so it stays."); return false }
            return true
        }
        // Leaving one out may keep another's old name from becoming free, so look again until nothing changes.
        var isSettled = false
        while !isSettled {
            let leaving = Set(ready.map { Self.identity($0.stamp) })
            let blocked = ready.filter { item in SavedItem.Stamp(item.step.from).map { !leaving.contains(Self.identity($0)) } ?? false }
            isSettled = blocked.isEmpty
            for item in blocked { problems.append("There is another \(Self.old(item)) now, so \(Self.now(item)) keeps its name.") }
            later += blocked
            ready.removeAll { item in blocked.contains { $0.step == item.step } }
        }
        var back = ready
        if case .refused(let problem, let stuck) = Renaming().carryOut(ready.map { Renaming.Step(from: $0.step.to, to: $0.step.from) }) {
            problems.append(problem ?? "It was stopped.")
            // Whatever is stuck between two names is remembered where it is.
            later += ready.compactMap { item in
                guard let place = stuck.first(where: { $0.from == item.step.to })?.to else { return item }
                return place == item.step.from ? nil : Item(step: Renaming.Step(from: item.step.from, to: place), stamp: item.stamp)
            }
            back = []
        }
        let title = back.isEmpty ? "Nothing was undone" : back.count == 1 ? "\(Self.old(back[0])) has its old name back" : "\(back.count) items have their old names back"
        if problems.count > 5 { problems = problems.prefix(4) + ["…and \(problems.count - 4) more"] }
        return (Feedback(title: title, details: problems, isFailure: !problems.isEmpty), RenameRecord(items: later))
    }

    private static func identity(_ stamp: SavedItem.Stamp) -> String { "\(stamp.disk)/\(stamp.number)" }
}
