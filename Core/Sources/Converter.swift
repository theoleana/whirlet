import Foundation

/// Where an option goes when the wheel has too many to show at once. Up to 8 fit in one ring;
/// with more, the wheel first shows the groups. Use one of these four if you can.
public struct WheelGroup: Equatable, Sendable {
    /// Lower-case and stable, such as "pages".
    public let id: String
    public let title: String
    /// An SF Symbols name.
    public let symbol: String
    /// Position on the wheel, lowest first, clockwise from the top.
    public let order: Int

    public init(id: String, title: String, symbol: String, order: Int) {
        self.id = id
        self.title = title
        self.symbol = symbol
        self.order = order
    }

    /// Filled by the owner's stars; no converter belongs here.
    static let favourites = WheelGroup(id: "favourites", title: "Favourites", symbol: "star", order: 0)
    /// Makes another type of file. The default.
    public static let convert = WheelGroup(id: "convert", title: "Convert", symbol: "arrow.triangle.2.circlepath", order: 100)
    /// Rearranges pages: split, merge, handouts.
    public static let pages = WheelGroup(id: "pages", title: "Pages", symbol: "doc.on.doc", order: 200)
    /// Keeps private things private: passwords, black out, clean for sharing.
    public static let privacy = WheelGroup(id: "privacy", title: "Private", symbol: "lock.shield", order: 250)
    /// Same type of file, but improved: compress, sign.
    public static let tools = WheelGroup(id: "tools", title: "Tools", symbol: "wrench.and.screwdriver", order: 300)
    /// The options that the owner made in Settings; no converter belongs here.
    static let steps = WheelGroup(id: "steps", title: "My steps", symbol: "checklist", order: 340)
    /// The owner's favourite folders; no converter belongs here.
    static let folders = WheelGroup(id: "folders", title: "Folders", symbol: "folder", order: 350)
    /// Only the app's own Share, so that it stays outside the groups.
    static let share = WheelGroup(id: "share", title: "Share", symbol: "square.and.arrow.up", order: 900)
}

/// One slice of the wheel, such as "PDF". Several converters can share an option: everything that
/// makes a PDF declares `.pdf`, and the right converter is picked for each file.
/// Converters that share an option must declare exactly the same one.
public struct WheelOption: Equatable, Sendable {
    /// Lower-case and stable, such as "pdf".
    public let id: String
    public let title: String
    /// An SF Symbols name.
    public let symbol: String
    /// Position on the wheel, lowest first, clockwise from the top. Ties go by id.
    public let order: Int
    /// The file type this option makes, for "it's already a PDF".
    public let makes: String?
    /// Shown when nothing could be converted. "{files}" becomes "this file" or "these 3 files".
    public let failureTitle: String
    /// Where it goes when the wheel shows groups.
    public let group: WheelGroup

    /// For an option that turns several files into one: "Zipped" makes "Zipped 3 items into Photos.zip".
    public let combinedVerb: String

    public init(id: String, title: String, symbol: String, order: Int, makes: String? = nil,
                failureTitle: String = "Couldn't convert {files}", group: WheelGroup = .convert, combinedVerb: String = "Merged") {
        self.id = id
        self.title = title
        self.symbol = symbol
        self.order = order
        self.makes = makes
        self.failureTitle = failureTitle
        self.group = group
        self.combinedVerb = combinedVerb
    }

    func named(_ title: String) -> WheelOption {
        WheelOption(id: id, title: title, symbol: symbol, order: order, makes: makes, failureTitle: failureTitle, group: group, combinedVerb: combinedVerb)
    }

    /// True if the file already is what this option makes.
    func isAlready(_ file: URL) -> Bool {
        let type = file.pathExtension.lowercased()
        return makes != nil && makes == (type == "jpeg" ? "jpg" : type)
    }

    // Options that many converters may share. Others belong in the converter's own folder.
    /// Same file, smaller, at a sensible quality. For any type.
    public static let compress = WheelOption(id: "compress", title: "Compress", symbol: "arrow.down.right.and.arrow.up.left", order: 200,
                                             failureTitle: "Couldn't make {files} smaller", group: .tools)
    /// Same file, small enough for a limit that the user picks. For any type; see `InputRequest.sizeLimit`.
    public static let sizeLimit = WheelOption(id: "size-limit", title: "Size limit", symbol: "gauge.with.dots.needle.33percent", order: 210,
                                              failureTitle: "Couldn't get {files} under the limit", group: .tools)
    public static let pdf = WheelOption(id: "pdf", title: "PDF", symbol: "doc.richtext", order: 100, makes: "pdf")
    public static let excel = WheelOption(id: "excel", title: "Excel", symbol: "tablecells", order: 370, makes: "xlsx")
    public static let csv = WheelOption(id: "csv", title: "CSV", symbol: "tablecells.badge.ellipsis", order: 375, makes: "csv")
    public static let jpg = WheelOption(id: "jpg", title: "JPG", symbol: "photo", order: 400, makes: "jpg")
    public static let png = WheelOption(id: "png", title: "PNG", symbol: "photo", order: 500, makes: "png")
    /// Hands the files themselves to macOS's sharing. The app does it; no converter makes anything.
    public static let share = WheelOption(id: "share", title: "Share", symbol: "square.and.arrow.up", order: 9000, group: .share)
    public static let text = WheelOption(id: "text", title: "Text", symbol: "text.alignleft", order: 600, makes: "txt")
}

/// Something about a converter that the owner may change in Settings, such as the quality of MP3s. A few named choices, never a number to type.
public struct ConverterSetting: Equatable, Sendable {
    public struct Choice: Equatable, Sendable {
        /// Lower-case and stable: it is stored.
        public let id: String
        /// One or two words, such as "Smaller".
        public let title: String
        /// What that means exactly, such as "128 kbps".
        public let detail: String
        /// What the wheel calls the option while this is chosen, if its usual title would be wrong then, such as "3x speed".
        public let wheelTitle: String?

        public init(_ id: String, _ title: String, _ detail: String, wheelTitle: String? = nil) {
            self.id = id
            self.title = title
            self.detail = detail
            self.wheelTitle = wheelTitle
        }
    }

    /// Unique in its converter, lower-case and stable: it is stored.
    public let id: String
    /// Such as "MP3 quality".
    public let title: String
    /// Two to four, from small to large.
    public let choices: [Choice]
    /// The ID of the choice that counts until the owner picks another.
    public let usual: String
    /// A short sentence below the choices, if they need one.
    public let note: String?

    public init(id: String, title: String, choices: [Choice], usual: String, note: String? = nil) {
        self.id = id
        self.title = title
        self.choices = choices
        self.usual = usual
        self.note = note
    }

    /// The stored choice, or the usual one if that is missing or no longer exists.
    func valid(_ stored: String?) -> String { choices.contains { $0.id == stored } ? stored! : usual }
}

/// What a converter does. Plain facts only: the wheel, the checks and the documentation use them.
public struct ConverterInfo: Sendable {
    /// Unique among all converters, such as "image-to-pdf".
    public let id: String
    public let option: WheelOption
    /// File name extensions it reads, lower-case, without the dot. May be empty if one of the next two is true.
    public let accepts: [String]
    /// Works on every file, whatever its type, such as Zip. This doesn't make a type "known" for anyone else.
    public let acceptsAnyFile: Bool
    /// Works on dropped folders, including apps and other packages, which are folders too.
    public let acceptsFolders: Bool
    /// File name extensions it writes.
    public let produces: [String]
    /// Programs it needs on this Mac.
    public let tools: [Tool]
    /// The result is made to be passed on, so the finished message offers Share more clearly. Nothing is ever sent by itself.
    public let suggestsSharing: Bool
    /// It asks about one file, such as where to sign, so it isn't offered for several at once.
    public let oneFileOnly: Bool
    /// What the owner may change in Settings. Read the answer with `job.setting("…")`.
    public let settings: [ConverterSetting]

    public init(id: String, option: WheelOption, accepts: [String], produces: [String], tools: [Tool] = [],
                acceptsAnyFile: Bool = false, acceptsFolders: Bool = false, suggestsSharing: Bool = false, oneFileOnly: Bool = false,
                settings: [ConverterSetting] = []) {
        self.id = id
        self.option = option
        self.accepts = accepts
        self.produces = produces
        self.tools = tools
        self.acceptsAnyFile = acceptsAnyFile
        self.acceptsFolders = acceptsFolders
        self.suggestsSharing = suggestsSharing
        self.oneFileOnly = oneFileOnly
        self.settings = settings
    }

    /// True if it names this type of file.
    func accepts(_ file: URL) -> Bool { !file.hasDirectoryPath && accepts.contains(file.pathExtension.lowercased()) }
    /// True if it would work on this, by name or because it takes anything.
    func takes(_ file: URL) -> Bool { file.hasDirectoryPath ? acceptsFolders : acceptsAnyFile || accepts(file) }
    var isBroad: Bool { acceptsAnyFile || acceptsFolders }
}

/// Implement `FileConverter` or `CombiningConverter`, not this directly.
public protocol Converter {
    var info: ConverterInfo { get }
    /// For files whose name says nothing: true if the contents are something this converter reads.
    func recognizes(_ file: URL) -> Bool
    /// What to ask the user after the drop, before work starts. Nil, the default, asks nothing.
    /// Called once per drop, off the main thread, with all the dropped files this converter would get, so it
    /// may read them to decide. Throw a `ConversionError` to refuse the whole drop with that message; nothing
    /// is saved then. The answer is in `job.password()`.
    func input(for files: [URL]) throws -> InputRequest?
}

extension Converter {
    public func input(for files: [URL]) throws -> InputRequest? { nil }
    public func recognizes(_ file: URL) -> Bool { false }
}

/// Handles one file at a time. Several dropped files are converted one after the other.
public protocol FileConverter: Converter {
    /// Never called on the main thread. Save results only through `job`; never touch the original.
    func convert(_ file: URL, job: Job) throws -> Output
}

/// Turns several files into one result.
public protocol CombiningConverter: Converter {
    var minimumFiles: Int { get }
    /// Leave it out if there is no limit. With more files the option isn't offered.
    var maximumFiles: Int { get }
    /// The result first, then a failure for each file that had to be left out.
    func combine(_ files: [URL], job: Job) -> [ConversionResult]
}

extension CombiningConverter {
    public var maximumFiles: Int { .max }
    func fits(_ count: Int) -> Bool { count >= minimumFiles && count <= maximumFiles }
}
