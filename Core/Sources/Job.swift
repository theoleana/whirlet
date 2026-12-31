import Foundation

/// One drop being worked on. Converters save through it, run tools through it, and stop when it is cancelled.
public final class Job {
    private let lock = NSLock()
    private var cancelled = false
    private var stopActions: [UUID: () -> Void] = [:]

    private let secret: Secret?
    private let limit: Int?
    private let words: String?
    private let times: TimeRange?
    private let list: [PageChoice]?
    private let picked: String?
    private let picture: PictureSize?
    private let boxes: [PageArea]?
    private let signed: Signature?
    private let filled: Filling?
    private let cut: PictureCrop?

    private var handler: ((JobProgress) -> Void)?
    private var file = 1, files = 1
    private var lastReport: (time: TimeInterval, text: String?)?

    /// The folder the owner chose for all results; nil means beside each original. Set it before the job starts.
    public var destination: URL?
    /// Never falls back to the folder beside the original. For work that isn't finished yet.
    var savesOnlyInDestination = false
    /// What the owner changed about converters, as `AppSettings.converterSettings` has it. Set it before the job starts.
    public var settings: [String: String] = [:]
    /// The converter at work.
    var converter: ConverterInfo?
    private var items: [SavedItem] = []
    private var copies: Set<String> = []
    private var usedDestination = false, missedDestination = false

    /// The user's answer to the converter's `input` request. `sizeLimit` is in bytes.
    public init(password: Secret? = nil, sizeLimit: Int? = nil, text: String? = nil, timeRange: TimeRange? = nil, pages: [PageChoice]? = nil,
                choice: String? = nil, pictureSize: PictureSize? = nil, areas: [PageArea]? = nil, signature: Signature? = nil, filling: Filling? = nil,
                crop: PictureCrop? = nil) {
        secret = password
        limit = sizeLimit
        times = timeRange
        list = pages
        picked = choice
        picture = pictureSize
        boxes = areas
        signed = signature
        filled = filling
        cut = crop
        words = text.flatMap { try? TextQuestion.text(from: $0).get() }
    }

    public convenience init(answer: InputAnswer) {
        switch answer {
        case .password(let secret): self.init(password: secret)
        case .sizeLimit(let bytes): self.init(sizeLimit: bytes)
        case .text(let text): self.init(text: text)
        case .timeRange(let range): self.init(timeRange: range)
        case .pages(let pages): self.init(pages: pages)
        case .choice(let id): self.init(choice: id)
        case .pictureSize(let size): self.init(pictureSize: size)
        case .areas(let areas): self.init(areas: areas)
        case .signature(let signature): self.init(signature: signature)
        case .filling(let filling): self.init(filling: filling)
        case .crop(let crop): self.init(crop: crop)
        case .agreed: self.init()
        }
    }

    /// The limit the user picked, in bytes. Save nothing that is larger; throw an error in words instead.
    /// Only for converters whose `input` asks for it.
    public func sizeLimit() throws -> Int {
        guard let limit else { throw ConversionError.noSizeLimit }
        return limit
    }

    /// The text the user typed: one line, trimmed, never empty, at most `TextQuestion.longest` characters.
    /// Only for converters whose `input` asks for it.
    public func text() throws -> String {
        guard let words else { throw ConversionError.noTextTyped }
        return words
    }

    /// The part to keep, in seconds. The end is after the start, and nil means the end of the file.
    /// Only for converters whose `input` asks for it.
    public func timeRange() throws -> TimeRange {
        guard let times else { throw ConversionError.noTimeRange }
        return times
    }

    /// The finished document: which original pages, in which order, and how far each is turned. Never empty, and no page twice.
    /// Only for converters whose `input` asks for it. If the file may have changed since, check the indexes against its pages.
    public func pages() throws -> [PageChoice] {
        guard let list, PageQuestion.problem(list) == nil else { throw ConversionError.noPages }
        return list
    }

    /// The id of the picked choice. Only for converters whose `input` asks for it.
    public func choice() throws -> String {
        guard let picked else { throw ConversionError.noChoice }
        return picked
    }

    /// The wanted size in pixels, with at least one side set. Only for converters whose `input` asks for it.
    public func pictureSize() throws -> PictureSize {
        guard let picture, picture.isValid else { throw ConversionError.noPictureSize }
        return picture
    }

    /// The parts of the pages that the user marked, in any order; they may overlap. Never empty, and each lies on its page.
    /// Only for converters whose `input` asks for it. If the file may have changed since, check the indexes against its pages.
    public func areas() throws -> [PageArea] {
        guard let boxes, PageArea.problem(boxes) == nil else { throw ConversionError.noAreas }
        return boxes
    }

    /// The signature's picture and its places. Never put the picture anywhere but on the pages.
    /// Only for converters whose `input` asks for it. If the file may have changed since, check the indexes against its pages.
    public func signature() throws -> Signature {
        guard let signed, signed.problem() == nil else { throw ConversionError.noSignature }
        return signed
    }

    /// What was typed into the form fields and on the pages. Never empty, and it may be private, so keep it out of names, notes and errors.
    /// Only for converters whose `input` asks for it. If the file may have changed since, check the pages and places against it.
    public func filling() throws -> Filling {
        guard let filled, filled.problem() == nil else { throw ConversionError.noFilling }
        return filled
    }

    /// The part to keep, and how far to turn the picture. Only for converters whose `input` asks for it.
    /// If the file may have changed since, check it with `problem(in:)` against the picture's size.
    public func crop() throws -> PictureCrop {
        guard let cut, cut.problem() == nil else { throw ConversionError.noCrop }
        return cut
    }

    /// The ID of what the owner chose in Settings for one of the converter's own `settings`, or else the usual choice.
    public func setting(_ id: String) -> String {
        guard let converter, let setting = converter.settings.first(where: { $0.id == id }) else {
            assertionFailure("\(converter?.id ?? "The converter") has no setting \"\(id)\"")
            return ""
        }
        return setting.valid(settings["\(converter.id)/\(id)"])
    }

    // MARK: What was saved

    /// Everything this drop created, for Undo.
    public var saved: [SavedItem] { lock.withLock { items } }
    /// For sharing: everything it created, but not the second copy of the same thing.
    public var results: [URL] { lock.withLock { items.map(\.url).filter { !copies.contains($0.path) } } }
    /// True if the chosen folder couldn't be used.
    public var missedFolder: Bool { lock.withLock { missedDestination } }
    /// Where the results are, for the message, if the owner chose a folder.
    public var place: String? {
        guard let destination else { return nil }
        let name = destination.lastPathComponent
        return lock.withLock {
            missedDestination ? "The folder “\(name)” couldn't be used, so \(usedDestination ? "some results are" : "I saved") next to the original\(usedDestination ? "s" : " instead"). Check Settings."
                : usedDestination ? "In the folder “\(name)”." : nil
        }
    }

    func remember(_ item: SavedItem?) { if let item { lock.withLock { items.append(item) } } }
    func markAsCopy(_ url: URL) { lock.withLock { _ = copies.insert(url.path) } }
    /// Removes what was saved after the first `count` items, because the rest of it failed. Only what is exactly as it was just saved.
    func takeBack(after count: Int) {
        let made = lock.withLock { () -> [SavedItem] in
            defer { items.removeSubrange(min(count, items.count)...) }
            return Array(items.dropFirst(count))
        }
        made.filter(\.isUntouched).forEach { try? FileManager.default.removeItem(at: $0.url) }
    }
    func remember(usedDestination used: Bool) { lock.withLock { if used { usedDestination = true } else { missedDestination = true } } }

    // MARK: Progress

    /// Tells the user how far the current file is: `fraction` from 0 to 1, or nil if unknown, and a few words
    /// such as "Making the video smaller". Optional, and cheap enough to call often, from any thread.
    public func report(_ fraction: Double?, _ text: String? = nil) {
        send(fraction.map { $0.isFinite ? min(max($0, 0), 1) : 0 }, text)
    }

    /// Called with every report worth showing, on the reporting thread.
    public func onProgress(_ handler: @escaping (JobProgress) -> Void) { lock.withLock { self.handler = handler } }

    /// The file being converted.
    private(set) var source: URL?

    func begin(file: Int, of files: Int, source: URL? = nil) {
        self.source = source
        lock.withLock { (self.file, self.files, lastReport) = (file, files, nil) }
        send(files > 1 ? 0 : nil, nil)
        lock.withLock { lastReport = nil }  // The converter's first report always counts.
    }

    private func send(_ fraction: Double?, _ text: String?) {
        let now = ProcessInfo.processInfo.systemUptime
        let call = lock.withLock { () -> (() -> Void)? in
            guard let handler else { return nil }
            // At most ten a second, but never drop new words or the end.
            if let last = lastReport, now - last.time < 0.1, last.text == text, fraction != 1 { return nil }
            lastReport = (now, text)
            let progress = JobProgress(file: file, files: files, fraction: fraction.map { (Double(file - 1) + $0) / Double(files) }, text: text)
            return { handler(progress) }
        }
        call?()
    }

    // MARK: Stopping

    /// The password the user typed. Only for converters that declare `input`.
    public func password() throws -> Secret {
        guard let secret = optionalPassword() else { throw ConversionError.noPassword }
        return secret
    }

    /// For converters that ask with `optional: true`: nil means that the user wants no password.
    public func optionalPassword() -> Secret? { secret.flatMap { $0.reveal().isEmpty ? nil : $0 } }

    public var isCancelled: Bool { lock.withLock { cancelled } }

    /// Stops running tools. Converters with long loops should also check `isCancelled`.
    public func cancel() {
        let actions = lock.withLock { () -> [() -> Void] in
            cancelled = true
            return Array(stopActions.values)
        }
        actions.forEach { $0() }
    }

    /// Runs `body`; if the job is cancelled meanwhile (or already was), `stop` is called.
    func whileCancellable<T>(stop: @escaping () -> Void, _ body: () throws -> T) rethrows -> T {
        let id = UUID()
        let already = lock.withLock { () -> Bool in
            stopActions[id] = stop
            return cancelled
        }
        defer { lock.withLock { stopActions[id] = nil } }
        if already { stop() }
        return try body()
    }
}

/// How far a drop is.
public struct JobProgress: Equatable, Sendable {
    /// The file being worked on, counted from 1.
    public let file: Int
    public let files: Int
    /// Of the whole drop, from 0 to 1. Nil if the converter doesn't say.
    public let fraction: Double?
    public let text: String?
}
