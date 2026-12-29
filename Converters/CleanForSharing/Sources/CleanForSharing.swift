import ConverterCore
import Foundation

public let converters: [any Converter] = [CleanForSharing()]

/// A copy without the details that a file carries along unseen. What people see in it never changes; what might still
/// give something away is named in the message instead.
struct CleanForSharing: FileConverter {
    static let pictures = ["jpg", "jpeg", "jpe", "heic", "heif", "png", "tif", "tiff", "webp", "gif"]
    static let office = ["docx", "xlsx", "pptx"]

    let info = ConverterInfo(
        id: "clean-for-sharing",
        option: WheelOption(id: "clean-for-sharing", title: "Clean copy", symbol: "eraser", order: 242, failureTitle: "Couldn't clean {files}", group: .privacy),
        accepts: pictures + office + ["pdf"], produces: pictures + office + ["pdf"], suggestsSharing: true)

    func convert(_ file: URL, job: Job) throws -> Output {
        let type = file.pathExtension.lowercased()
        let data = try Data(contentsOf: file, options: .mappedIfSafe)
        guard !data.isEmpty else { throw ConversionError.empty }
        let clean: (Data) throws -> Cleaned
        switch type {
        case "pdf": clean = { try PDFCleaner.clean($0, job: job) }
        case _ where Self.office.contains(type): clean = { try OfficeCleaner.clean($0, job: job) }
        default: clean = { try PictureCleaner.clean($0) }
        }
        var result = try clean(data)
        if result.showsName(in: file.baseName) { result.left.append("a removed name in the file's own name") }
        guard !result.removed.isEmpty else {
            throw result.left.isEmpty ? ConversionError.alreadyClean : ConversionError("it has no hidden details to remove, but it does have \(list(result.left))")
        }
        // This is about privacy, so clean the result once more: there must be nothing left to find.
        guard try clean(result.data).removed.isEmpty else { throw ConversionError.staysUnclean }
        if job.isCancelled { throw ConversionError.cancelled }
        let url = try job.save(result.data, in: file.deletingLastPathComponent(), name: "\(file.baseName) clean", type: type)
        return Output(url: url, note: result.note)
    }
}

/// Kinds of hidden details, in the order the message names them.
enum Detail: Int, Comparable {
    case place, names, company, dates, camera, titles, app, history, folders, preview, extras, other

    static func < (a: Detail, b: Detail) -> Bool { a.rawValue < b.rawValue }

    var words: String {
        switch self {
        case .place: return "location"
        case .names: return "names"
        case .company: return "company"
        case .dates: return "dates"
        case .camera: return "camera details"
        case .titles: return "title and keywords"
        case .app: return "app details"
        case .history: return "edit history"
        case .folders: return "folder names"
        case .preview: return "preview picture"
        case .extras: return "extra picture or video data"
        case .other: return "other hidden data"
        }
    }
}

struct Cleaned {
    var data = Data()
    var removed: Set<Detail> = []
    /// Things people can see or find in the copy, such as "3 comments". The person decides about those.
    var left: [String] = []
    var remarks: [String] = []
    /// Names that were removed, to look for elsewhere. Never shown.
    var names: Set<String> = []

    var note: String {
        var parts = ["Removed: \(list(removed.sorted().map(\.words)))"]
        if !left.isEmpty { parts.append("Still inside: \(list(left))") }
        return (parts + remarks).joined(separator: ". ")
    }

    mutating func remember(_ name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.count >= 4, !AuthorNames.isStandIn(name) { names.insert(name) }
    }

    func showsName(in text: String) -> Bool { names.contains { text.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil } }
}

/// People in a discussion stay apart, but without their names: "Author 1", "Author 2".
struct AuthorNames {
    private var standIns: [String: Int] = [:]

    static func isStandIn(_ name: String) -> Bool { name == "Author" || number(name) != nil }
    private static func number(_ name: String) -> Int? { name.hasPrefix("Author ") ? Int(name.dropFirst(7)) : nil }

    /// Nil if the name says nothing.
    mutating func standIn(for name: String) -> (name: String, initials: String)? {
        if name.isEmpty || Self.isStandIn(name) { return nil }
        let number = standIns[name] ?? standIns.count + 1
        standIns[name] = number
        return ("Author \(number)", "A\(number)")
    }

    func known(_ name: String) -> String? { standIns[name].map { "Author \($0)" } }
}

func list(_ items: [String]) -> String {
    items.count < 2 ? items.joined() : items.dropLast().joined(separator: ", ") + " and " + items.last!
}

func counted(_ count: Int, _ one: String, _ many: String) -> [String] { count == 0 ? [] : [count == 1 ? "1 \(one)" : "\(count) \(many)"] }

/// "C:\Users\jane\cat.png" gives "cat.png"; nil if there is no folder in it.
func withoutFolders(_ text: String) -> String? {
    guard text.range(of: #"^\s*([A-Za-z]:\\|\\\\|file:|/Users/|/home/|/var/|/private/)"#, options: .regularExpression) != nil else { return nil }
    return text.split { $0 == "/" || $0 == "\\" }.last.map(String.init) ?? ""
}

extension ConversionError {
    static let alreadyClean = ConversionError("I found no hidden details in it, so nothing was saved")
    static let staysUnclean = ConversionError("I couldn't be sure that all hidden details were gone, so nothing was saved")
    static let signed = ConversionError("it has a digital signature, which cleaning would break")
}
