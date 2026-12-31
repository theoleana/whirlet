import CoreGraphics
import Foundation

/// An option that the owner made in Settings: several steps in one drop, such as clean, compress, then move to a folder.
public struct CombinedOption: Codable, Equatable, Identifiable, Sendable {
    /// What the owner chose while setting up, for a step that asks something. Never a password.
    public enum Answer: Codable, Hashable, Sendable {
        /// In bytes.
        case size(Int)
        case text(String)
        case choice(String)
        case picture(width: Int?, height: Int?)
    }

    public struct Step: Codable, Equatable, Sendable {
        /// The ID of the wheel option that does the work, such as "compress".
        public let option: String
        /// What it was called when it was added, in case a later version no longer has it.
        public private(set) var title: String
        public var answer: Answer?

        public init(_ option: WheelOption, answer: Answer? = nil) { (self.option, title, self.answer) = (option.id, option.title, answer) }

        func called(_ title: String) -> Step {
            var step = self
            step.title = title
            return step
        }
    }

    /// Where the finished file goes in the end.
    public struct Ending: Codable, Equatable, Sendable {
        /// The path of the folder.
        public var folder: String
        /// True: the result is also saved in the usual place. False: only in the folder.
        public var copies: Bool

        public init(folder: URL, copies: Bool = false) { (self.folder, self.copies) = (folder.path, copies) }
        public var url: URL { URL(fileURLWithPath: folder, isDirectory: true) }
        public var isThere: Bool {
            var isFolder: ObjCBool = false
            return FileManager.default.fileExists(atPath: folder, isDirectory: &isFolder) && isFolder.boolValue && FileManager.default.isWritableFile(atPath: folder)
        }
    }

    /// As many as one ring of the wheel can show, so that none is ever under "More".
    public static let limit = WheelMenu.ringLimit
    public static let longestName = 15

    public let id: String
    public var name: String
    /// The kind of files it is for.
    public var kind: FileKind
    public var steps: [Step]
    public var ending: Ending?

    public init(id: String = "steps-\(UUID().uuidString.lowercased())", name: String, kind: FileKind, steps: [Step] = [], ending: Ending? = nil) {
        (self.id, self.name, self.kind, self.steps, self.ending) = (id, name, kind, steps, ending)
    }

    public var title: String {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "My steps" : String(name.prefix(Self.longestName))
    }

    /// `place` is among the owner's combined options.
    func wheelOption(_ place: Int) -> WheelOption {
        WheelOption(id: id, title: title, symbol: "checklist", order: 7000 + place, failureTitle: "“\(title)” didn't work for {files}", group: .steps, combinedVerb: "Turned")
    }
}

extension AppSettings {
    /// The owner's combined options, in their order. A damaged one never takes the others with it.
    public var combinedOptions: [CombinedOption] {
        get { strings("CombinedOptions").compactMap { try? JSONDecoder().decode(CombinedOption.self, from: Data($0.utf8)) } }
        set { store(newValue.compactMap { (try? JSONEncoder().encode($0)).map { String(decoding: $0, as: UTF8.self) } }, "CombinedOptions") }
    }
}

/// Which steps fit together. Goes by the types that converters name; nothing here looks at files.
public struct StepRules {
    /// The converters without the owner's own options.
    let converters: [any Converter]

    private struct Result { let types: Set<String>, isBundle: Bool }
    private let byOption: [String: [any Converter]]
    private let kinds: [FileKind: Set<String>]
    /// What each option makes of each type that it takes, worked out once: Settings asks for it all the time.
    private let table: [String: [String: Result]]
    /// The options that take folders as they are.
    private let takesFolders: Set<String>

    public init(_ catalog: Catalog) {
        converters = catalog.converters.filter { !($0 is any StepsConverter) }
        byOption = Dictionary(grouping: converters, by: \.info.option.id)
        let infos = converters.map(\.info), types = Set(infos.flatMap(\.accepts)), known = types.union(infos.flatMap(\.produces))
        let kindOf = Dictionary(uniqueKeysWithValues: known.map { ($0, FileKind(type: $0)) })
        kinds = Dictionary(grouping: types) { kindOf[$0]! }.mapValues(Set.init)
        takesFolders = Set(infos.filter(\.acceptsFolders).map(\.option.id))
        table = byOption.mapValues { all in
            var results: [String: Result] = [:]
            func add(_ info: ConverterInfo, _ types: some Sequence<String>) {
                for type in types where results[type] == nil {
                    results[type] = info.produces.contains(type) ? Result(types: [type], isBundle: false)
                        // Comes in a folder that must stay together, such as Markdown with its pictures.
                        : Result(types: Set(info.produces), isBundle: Set(info.produces.map { kindOf[$0]! }).count > 1)
                }
            }
            for info in all.map(\.info) { add(info, info.accepts) }
            for info in all.map(\.info) where info.acceptsAnyFile { add(info, known) }
            return results
        }
    }

    func candidates(_ option: String) -> [any Converter] { byOption[option] ?? [] }

    /// What the step is called now: Settings can change "2x speed" to "3x speed".
    public func title(_ step: CombinedOption.Step, _ stored: [String: String]) -> String {
        let all = candidates(step.option)
        return all.first.map { Catalog.named($0.info.option, all, stored).title } ?? step.title
    }

    /// The converter that gets a file of this type.
    func converter(_ option: String, for type: String) -> (any Converter)? {
        let all = candidates(option)
        return all.first { $0.info.accepts.contains(type) } ?? all.first { $0.info.acceptsAnyFile }
    }

    /// The types that make it through all steps.
    public func types(_ steps: [CombinedOption.Step], kind: FileKind) -> Set<String> {
        guard !steps.isEmpty else { return [] }
        return (kinds[kind] ?? []).filter { type in
            var now: Set<String> = [type], isBundle = false
            for step in steps {
                // Only something like Zip can take a folder as it is.
                if isBundle, !takesFolders.contains(step.option) { return false }
                let results = now.map { table[step.option]?[$0] }
                guard results.allSatisfy({ $0 != nil }) else { return false }
                now = results.reduce(into: []) { $0.formUnion($1!.types) }
                isBundle = results.contains { $0!.isBundle }
            }
            return true
        }
    }

    /// Every converter that may be needed for files of these types.
    func workers(_ steps: [CombinedOption.Step], types: Set<String>) -> [any Converter] {
        var now = types, all: [any Converter] = []
        for step in steps {
            all += candidates(step.option).filter { converter in now.contains { self.converter(step.option, for: $0)?.info.id == converter.info.id } }
            now = now.reduce(into: []) { $0.formUnion(table[step.option]?[$1]?.types ?? []) }
        }
        return all
    }

    /// Why this option can't work any more, in words for the owner, or nil.
    public func problem(_ option: CombinedOption) -> String? {
        if option.steps.isEmpty { return "It has no steps yet." }
        if let (place, step) = option.steps.enumerated().first(where: { candidates($0.element.option).isEmpty }) {
            return "Step \(place + 1), \(step.title), no longer exists. Remove it from “\(option.title)” in Settings, under My steps."
        }
        if types(option.steps, kind: option.kind).isEmpty { return "The steps of “\(option.title)” no longer fit together. Change them in Settings, under My steps." }
        if let ending = option.ending, !ending.isThere {
            return "The folder “\(ending.url.lastPathComponent)” was moved, renamed or can't be written to. Choose it again in Settings, under My steps."
        }
        return nil
    }
}

/// What can be added while setting up. Asks the converters themselves what they need to know, which takes a moment, and remembers it.
public final class StepChoices {
    public let rules: StepRules
    private let options: [WheelOption]
    private var known: [String: (isPossible: Bool, question: InputRequest?)] = [:]
    private var following: [String: [WheelOption]] = [:]

    public init(_ catalog: Catalog) {
        rules = StepRules(catalog)
        let own = Set(rules.converters.map(\.info.option.id))
        options = catalog.options.filter { own.contains($0.id) }
    }

    /// Cropping needs someone to look at the result. The others that need someone say so themselves, by what they ask.
    private static let needsEyes: Set<String> = ["crop-margins"]

    /// What can come after `steps`, in wheel order.
    public func next(after steps: [CombinedOption.Step], kind: FileKind) -> [WheelOption] {
        let key = ([kind.rawValue] + steps.map(\.option)).joined(separator: "/")
        if let known = following[key] { return known }
        let found = find(after: steps, kind: kind)
        following[key] = found
        return found
    }

    private func find(after steps: [CombinedOption.Step], kind: FileKind) -> [WheelOption] {
        // Locked with a password: nothing but Zip could still open it.
        let isLocked = steps.contains { asksAtEachDrop($0.option, kind) }
        return options.filter { option in
            guard !steps.contains(where: { $0.option == option.id }), !isLocked || rules.candidates(option.id).contains(where: \.info.acceptsFolders) else { return false }
            return !rules.types(steps + [.init(option)], kind: kind).isEmpty && isPossible(option.id, kind)
        }
    }

    /// True if the steps can stay in this order.
    public func fits(_ steps: [CombinedOption.Step], kind: FileKind) -> Bool {
        steps.indices.allSatisfy { place in next(after: Array(steps[..<place]), kind: kind).contains { $0.id == steps[place].option } }
    }

    /// The question that is answered once, while setting up, or nil.
    public func question(_ option: String, _ kind: FileKind) -> InputRequest? {
        guard let question = known(option, kind).question, !question.isPassword else { return nil }
        return question
    }

    /// A password: asked at every drop and never saved.
    public func asksAtEachDrop(_ option: String, _ kind: FileKind) -> Bool { known(option, kind).question.map { $0.isPassword && !$0.isOptional } ?? false }

    func isPossible(_ option: String, _ kind: FileKind) -> Bool { known(option, kind).isPossible }

    private func known(_ option: String, _ kind: FileKind) -> (isPossible: Bool, question: InputRequest?) {
        if let answer = known["\(option)/\(kind.rawValue)"] { return answer }
        let answer = look(option)
        known["\(option)/\(kind.rawValue)"] = answer
        return answer
    }

    private func look(_ option: String) -> (Bool, InputRequest?) {
        let candidates = rules.candidates(option)
        guard !candidates.isEmpty, !Self.needsEyes.contains(option), candidates.allSatisfy({ !$0.info.oneFileOnly && !$0.info.produces.contains("folder") }) else { return (false, nil) }
        var question: InputRequest?
        for converter in candidates {
            let type = converter.info.accepts.sorted().first ?? "txt"
            do {
                guard let request = try Sample.with(type, { try converter.input(for: [$0]) }) else { continue }
                // Pages, areas, a time or a signature: different for every file.
                guard request.isPassword || request.canBeAnsweredAhead else { return (false, nil) }
                question = question ?? request
            } catch { return (false, nil) }
        }
        return (true, question)
    }
}

/// A file to ask converters about, when there is no real one. A PDF has to be a real one.
enum Sample {
    static func with<T>(_ type: String, _ body: (URL) throws -> T) throws -> T {
        guard type == "pdf" else { return try body(URL(fileURLWithPath: "/nowhere/sample.\(type)")) }
        let folder = TemporaryFolder.new(), file = folder.appendingPathComponent("sample.pdf")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        if let context = CGContext(file as CFURL, mediaBox: nil, nil) {
            context.beginPDFPage(nil)
            context.endPDFPage()
            context.closePDF()
        }
        return try body(file)
    }
}

extension InputRequest {
    /// It asks for a password: that is what is left if it asks for nothing else.
    var isPassword: Bool {
        !isAgreement && size == nil && text == nil && time == nil && pages == nil && choice == nil && areas == nil && crop == nil && signature == nil && filling == nil && picture == nil
    }
    /// The same answer can serve for any file.
    var canBeAnsweredAhead: Bool { size != nil || text != nil || choice != nil || picture != nil }

    /// The usual answer, until the owner picks another. Nil if there is none, such as for the words of a watermark.
    public var usualAnswer: CombinedOption.Answer? {
        if let size { return .size(Int(size.suggested * Double(SizeQuestion.bytesPerMB))) }
        if let text { return (try? TextQuestion.text(from: text.suggested).get()).map { .text($0) } }
        if let choice { return choice.choices.indices.contains(choice.firstIndex) ? .choice(choice.choices[choice.firstIndex].id) : nil }
        if let picture { return picture.presets.first.map { .picture(width: $0.width, height: $0.height) } }
        return nil
    }

    /// The saved answer as the converter wants it. Throws, in words, if it doesn't answer this question or isn't possible for these files.
    func job(_ answer: CombinedOption.Answer?) throws -> Job {
        func checked(_ problem: String?) throws { if let problem { throw ConversionError(problem) } }
        switch answer {
        case .size(let bytes)?:
            guard let size else { break }
            try checked(size.check(bytes))
            return Job(sizeLimit: bytes)
        case .text(let words)?:
            guard let text, case .success(let line) = TextQuestion.text(from: words) else { break }
            try checked(text.check(line))
            return Job(text: line)
        case .choice(let id)?:
            guard let choice, choice.choices.contains(where: { $0.id == id }) else { break }
            return Job(choice: id)
        case .picture(let width, let height)?:
            let wanted = PictureSize(width: width, height: height)
            guard let picture, wanted.isValid else { break }
            try checked(picture.check(wanted))
            return Job(pictureSize: wanted)
        case nil: break
        }
        throw ConversionError(canBeAnsweredAhead ? "it needs a choice from you. Make it in Settings, under My steps" : "it needs an answer that can't be saved")
    }
}
