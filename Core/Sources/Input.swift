import CoreGraphics
import Foundation

/// A question for the user after a drop. The app shows it; converters only describe it.
public struct InputRequest: Sendable {
    /// Such as "Add a password".
    public let title: String
    /// A sentence of explanation under the title, or nil.
    public let hint: String?
    /// Ask for the password twice. Use it when a typing mistake would lock the user out.
    public let confirm: Bool
    /// The button that starts the work, such as "Add Password".
    public let button: String
    /// Says what is wrong with a password, in words for the user, or nil if it is right.
    public let check: @Sendable (Secret) -> String?
    /// True if the user may leave the password empty.
    public var isOptional = false
    /// True if this only asks for a yes, with nothing to fill in.
    public var isAgreement = false
    /// Set if this asks for a size limit.
    public var size: SizeQuestion?
    /// Set if this asks for a line of text.
    public var text: TextQuestion?
    /// Set if this asks for a start and an end.
    public var time: TimeQuestion?
    /// Set if this shows the pages of a PDF.
    public var pages: PageQuestion?
    /// Set if this asks to pick one of several choices.
    public var choice: ChoiceQuestion?
    /// Set if this asks for areas on the pages of a PDF.
    public var areas: AreaQuestion?
    /// Set if this asks for a signature and its places.
    public var signature: SignatureQuestion?
    /// Set if this shows a PDF to fill in.
    public var filling: FillQuestion?
    /// Set if this asks which part of a photo or video to keep.
    public var crop: CropQuestion?
    /// Set if this asks for a width and height. If none of these is set, it asks for a password.
    public var picture: PictureSizeQuestion?

    /// Asks for a password in a field that hides it. An empty one is accepted only with `optional: true`; say in the hint
    /// what that does, such as "Leave empty for no password.", and read it with `job.optionalPassword()`.
    ///
    /// `check` runs in the background when the user presses the button. If it returns a message, the
    /// app shows it and lets the user try again. Never put the password in that message.
    public static func password(title: String, hint: String? = nil, confirm: Bool = false, button: String = "Continue", optional: Bool = false,
                                check: @escaping @Sendable (Secret) -> String? = { _ in nil }) -> InputRequest {
        InputRequest(title: title, hint: hint, confirm: confirm, button: button, check: check, isOptional: optional)
    }

    /// Asks before programs are downloaded. The app does this by itself for every `Tool.download`.
    public static func downloads(_ programs: [Download]) -> InputRequest {
        let names = programs.map(\.name).formatted(.list(type: .and).locale(Locale(identifier: "en_GB")))
        let each = programs.map { program in
            "\(program.name) \(program.purpose). It's free, made by \(program.maker), and comes from \(program.address.host ?? "")."
        }
        let sizes = "Download: \(Download.words(programs.map(\.bytes).reduce(0, +))). Space needed: \(Download.words(programs.map(\.installedBytes).reduce(0, +)))."
        return InputRequest(title: "This needs \(names)",
                            hint: (each + [sizes, "Your files stay on this Mac, and the conversion carries on by itself afterwards. You can remove \(programs.count == 1 ? "it" : "them") in Settings."]).joined(separator: "\n\n"),
                            confirm: false, button: "Download", check: { _ in nil }, isAgreement: true)
    }

    /// Asks how big the result may be. The user picks a preset or types a number of MB; `job.sizeLimit()` has it in bytes.
    ///
    /// The window itself says that the limit is for each file, or with `perFile: false` for the finished file.
    /// `check` runs in the background with the limit in bytes. If it returns a message, such as "Even the smallest
    /// version of this video is about 14 MB.", the app shows it and lets the user try again.
    public static func sizeLimit(title: String = "Shrink to a size limit", hint: String? = nil, presets: [Double] = [5, 10, 25], suggested: Double = 10,
                                 perFile: Bool = true, button: String = "Shrink",
                                 check: @escaping @Sendable (Int) -> String? = { _ in nil }) -> InputRequest {
        InputRequest(title: title, hint: hint, confirm: false, button: button, check: { _ in nil },
                     size: SizeQuestion(presets: presets, suggested: suggested, perFile: perFile, check: check))
    }

    /// Asks for one line of text that isn't secret, such as a watermark. `job.text()` has it, trimmed and never empty.
    ///
    /// `placeholder` shows in grey while the field is empty; `suggested` is filled in and ready to be typed over.
    /// `check` runs in the background with the trimmed text. If it returns a message, the app shows it and lets the user try again.
    public static func text(title: String, hint: String? = nil, placeholder: String = "Text", suggested: String = "", button: String = "Continue",
                            check: @escaping @Sendable (String) -> String? = { _ in nil }) -> InputRequest {
        InputRequest(title: title, hint: hint, confirm: false, button: button, check: { _ in nil },
                     text: TextQuestion(placeholder: placeholder, suggested: suggested, check: check))
    }

    /// Asks which part to keep, with a From and a To field. `job.timeRange()` has it in seconds.
    ///
    /// `length` in seconds, or nil if unknown, is shown, and nothing beyond it is accepted. For several files pass the
    /// shortest, and say in the `hint` that the same part is kept of each. `check` runs in the background, as for the others.
    public static func timeRange(title: String, hint: String? = nil, length: Double?, button: String = "Trim",
                                 check: @escaping @Sendable (TimeRange) -> String? = { _ in nil }) -> InputRequest {
        InputRequest(title: title, hint: hint, confirm: false, button: button, check: { _ in nil },
                     time: TimeQuestion(length: length.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }, check: check))
    }

    /// Shows the pages of one PDF in a window, to reorder, turn and delete them. `job.pages()` has the finished list.
    ///
    /// Refuse several, locked and damaged PDFs in `input(for:)`, before the window opens.
    public static func pages(of file: URL, title: String, hint: String? = nil, button: String = "Save a Copy") -> InputRequest {
        InputRequest(title: title, hint: hint, confirm: false, button: button, check: { _ in nil }, pages: PageQuestion(file: file))
    }

    /// Asks to pick one of a few choices. `job.choice()` has its id. `suggested` is an id; nil means the first.
    public static func choice(title: String, hint: String? = nil, choices: [Choice], suggested: String? = nil, button: String = "Continue") -> InputRequest {
        InputRequest(title: title, hint: hint, confirm: false, button: button, check: { _ in nil }, choice: ChoiceQuestion(choices: choices, suggested: suggested))
    }

    /// Asks for a width and a height in pixels. Either may stay empty, which keeps the picture's shape. `job.pictureSize()` has the answer.
    ///
    /// `original` is only shown, so leave it out for several pictures. `check` runs in the background, as for the others.
    public static func pictureSize(title: String = "Resize", hint: String? = nil, presets: [SizePreset] = [], original: (width: Int, height: Int)? = nil, button: String = "Resize",
                                   check: @escaping @Sendable (PictureSize) -> String? = { _ in nil }) -> InputRequest {
        InputRequest(title: title, hint: hint, confirm: false, button: button, check: { _ in nil }, picture: PictureSizeQuestion(presets: presets, original: original, check: check))
    }

    /// Shows the pages of one PDF, to draw black boxes over parts of them or find the words to cover. `job.areas()` has the boxes.
    ///
    /// Refuse several, locked and damaged PDFs in `input(for:)`, before the window opens.
    public static func areas(of file: URL, title: String, hint: String? = nil, button: String = "Black Out") -> InputRequest {
        InputRequest(title: title, hint: hint, confirm: false, button: button, check: { _ in nil }, areas: AreaQuestion(file: file))
    }

    /// Asks for a signature, drawn or from a photo, and where it goes on the pages of one PDF. `job.signature()` has both.
    ///
    /// Refuse several, locked and damaged PDFs in `input(for:)`, before the window opens.
    public static func signature(on file: URL, title: String = "Sign", hint: String? = nil, button: String = "Sign") -> InputRequest {
        InputRequest(title: title, hint: hint, confirm: false, button: button, check: { _ in nil }, signature: SignatureQuestion(file: file))
    }

    /// Whether what is typed so far can be submitted, and a message if it needs one.
    public func typed(_ first: String, repeated second: String) -> (ready: Bool, message: String?) {
        if first.isEmpty { return second.isEmpty || !confirm ? (isOptional, nil) : (false, isOptional ? "The passwords don't match." : nil) }
        if confirm && first != second { return (false, second.isEmpty ? nil : "The passwords don't match.") }
        return (true, nil)
    }
}

public struct SizeQuestion: Sendable {
    /// As in Finder, and never more than what a website means by it. So a result under the limit is safe to upload.
    public static let bytesPerMB = 1_000_000

    /// In MB.
    public let presets: [Double]
    public let suggested: Double
    public let perFile: Bool
    /// Says why a limit in bytes can't work, or nil.
    public let check: @Sendable (Int) -> String?

    /// Reads "10", "2.5", "2,5" or "10 MB". The error is in words for the user, and empty while nothing is typed.
    public static func bytes(from typed: String) -> Result<Int, ConversionError> {
        var text = typed.trimmingCharacters(in: .whitespaces).lowercased()
        if text.hasSuffix("mb") { text = text.dropLast(2).trimmingCharacters(in: .whitespaces) }
        if text.isEmpty { return .failure(ConversionError("")) }
        // "1,000" could mean one or a thousand.
        if text.range(of: #"^\d+[.,]\d{3}$"#, options: .regularExpression) != nil, !text.hasPrefix("0") {
            return .failure(ConversionError("Type the number without a thousands separator, such as 1000."))
        }
        guard text.range(of: #"^(\d+([.,]\d*)?|[.,]\d+)$"#, options: .regularExpression) != nil,
              let megabytes = Double(text.replacingOccurrences(of: ",", with: ".")) else {
            return .failure(ConversionError("Type a number of MB, such as 10 or 2.5."))
        }
        guard megabytes >= 0.1 else { return .failure(ConversionError("The smallest limit is 0.1 MB.")) }
        guard megabytes <= 100_000 else { return .failure(ConversionError("The largest limit is 100000 MB.")) }
        return .success(Int((megabytes * Double(bytesPerMB)).rounded()))
    }
}

public struct TextQuestion: Sendable {
    /// In characters as people count them, so an emoji is one.
    public static let longest = 200

    public let placeholder: String
    public let suggested: String
    /// Says why this text can't be used, or nil.
    public let check: @Sendable (String) -> String?

    /// One line without spaces around it. The error is in words for the user, and empty while nothing is typed.
    public static func text(from typed: String) -> Result<String, ConversionError> {
        // Pasted line breaks and tabs become spaces.
        let line = String(String.UnicodeScalarView(typed.unicodeScalars.map { $0.properties.generalCategory == .control || CharacterSet.newlines.contains($0) ? " " : $0 }))
        let text = line.trimmingCharacters(in: .whitespaces.union(.controlCharacters))
        if text.isEmpty { return .failure(ConversionError("")) }
        guard text.count <= longest else { return .failure(ConversionError("Use at most \(longest) characters. This is \(text.count).")) }
        return .success(text)
    }
}

/// A part of a video or recording, in seconds.
public struct TimeRange: Equatable, Sendable {
    /// 0 is the beginning.
    public let start: Double
    /// Nil is the end of the file.
    public let end: Double?

    public init(start: Double, end: Double? = nil) {
        self.start = start
        self.end = end
    }
}

public struct TimeQuestion: Sendable {
    public let length: Double?
    /// Says why this part can't be used, or nil.
    public let check: @Sendable (TimeRange) -> String?

    /// Reads "90", "1:30", "1:02:05", "1:30.5" or "1:30,5" as seconds, and nothing as nil.
    /// The error is in words for the user, and empty while the time is unfinished.
    static func seconds(from typed: String) -> Result<Double?, ConversionError> {
        let text = typed.trimmingCharacters(in: .whitespaces)
        if text.isEmpty { return .success(nil) }
        guard text.range(of: #"^\d{1,6}(:\d{1,2}){0,2}([.,]\d*)?$"#, options: .regularExpression) != nil else {
            if text.hasSuffix(":"), text.range(of: #"^\d{1,6}(:\d{1,2})?:$"#, options: .regularExpression) != nil { return .failure(ConversionError("")) }
            return .failure(ConversionError("Type a time such as 1:30, or seconds such as 90."))
        }
        let parts = text.replacingOccurrences(of: ",", with: ".").split(separator: ":").compactMap { Double($0) }
        guard parts.dropFirst().allSatisfy({ $0 < 60 }) else { return .failure(ConversionError("After a colon, use 0 to 59, such as 1:30.")) }
        return .success(parts.reduce(0) { $0 * 60 + $1 })
    }

    /// What is typed in both fields. The error is empty while there is nothing to complain about yet.
    public func range(from: String, to: String) -> Result<TimeRange, ConversionError> {
        let start: Double?, end: Double?
        switch (Self.seconds(from: from), Self.seconds(from: to)) {
        case (.success(let first), .success(let second)): (start, end) = (first, second)
        case (.failure(let error), .success), (.success, .failure(let error)): return .failure(error)
        case (.failure(let first), .failure(let second)): return .failure(first.message.isEmpty ? second : first)
        }
        if start == nil, end == nil { return .failure(ConversionError("")) }
        if start ?? 0 == 0, end == nil { return .failure(ConversionError("That keeps everything. Type where it should start or end.")) }
        if let end, end <= start ?? 0 { return .failure(ConversionError(end == 0 ? "The end can't be 0." : "The end must be after the start.")) }
        if let length {
            if let start, start >= length { return .failure(ConversionError("The start must be before \(Self.words(length)), where it ends.")) }
            if let end, end > length { return .failure(ConversionError("The end can't be after \(Self.words(length)).")) }
        }
        return .success(TimeRange(start: start ?? 0, end: end))
    }

    /// Such as "1:02:05" or "0:07.4". Rounded down, so that a length shown can also be typed.
    public static func words(_ seconds: Double) -> String {
        let tenths = Int((seconds * 10 + 0.001).rounded(.down)), whole = tenths / 10
        let end = String(format: "%02d", whole % 60) + (tenths % 10 == 0 ? "" : ".\(tenths % 10)")
        return whole >= 3600 ? "\(whole / 3600):" + String(format: "%02d", whole / 60 % 60) + ":\(end)" : "\(whole / 60):\(end)"
    }
}

/// One page of the finished document.
public struct PageChoice: Equatable, Sendable {
    /// The page in the original, counted from 0.
    public let index: Int
    /// How far it is turned clockwise, on top of the page's own rotation: 0, 90, 180 or 270.
    public let turn: Int

    public init(index: Int, turn: Int = 0) {
        self.index = index
        self.turn = turn
    }
}

public struct PageQuestion: Sendable {
    public let file: URL

    /// What is wrong with a list of pages, or nil. Leave out `pageCount` if it isn't known.
    public static func problem(_ pages: [PageChoice], pageCount: Int? = nil) -> String? {
        if pages.isEmpty { return "no pages" }
        if let page = pages.first(where: { $0.index < 0 || $0.index >= pageCount ?? .max }) { return "there is no page with index \(page.index)" }
        if let page = pages.first(where: { ![0, 90, 180, 270].contains($0.turn) }) { return "a page can't be turned by \(page.turn)" }
        return Set(pages.map(\.index)).count == pages.count ? nil : "a page is there twice"
    }

    /// Reads "3, 1r, 2": pages counted from 1, with r, l or u for turned right, left or upside down.
    public static func pages(from typed: String) -> [PageChoice]? {
        var pages: [PageChoice] = []
        for part in typed.lowercased().split(whereSeparator: { $0 == "," || $0 == " " }) {
            let turn = ["r": 90, "u": 180, "l": 270][part.last.map(String.init) ?? ""]
            guard let number = Int(turn == nil ? part : part.dropLast()) else { return nil }
            pages.append(PageChoice(index: number - 1, turn: turn ?? 0))
        }
        return problem(pages) == nil ? pages : nil
    }
}

public struct Choice: Equatable, Sendable {
    /// What the converter gets, such as "grid".
    public let id: String
    public let title: String
    /// An SF Symbols name.
    public let symbol: String?

    public init(id: String, title: String, symbol: String? = nil) {
        self.id = id
        self.title = title
        self.symbol = symbol
    }
}

public struct ChoiceQuestion: Sendable {
    public let choices: [Choice]
    public let suggested: String?

    /// Where to start.
    public var firstIndex: Int { choices.firstIndex { $0.id == suggested } ?? 0 }
}

public struct SizePreset: Equatable, Sendable {
    public let title: String
    public let width: Int
    public let height: Int

    public init(title: String, width: Int, height: Int) {
        self.title = title
        self.width = width
        self.height = height
    }
}

/// How large a picture should become, in pixels. A side that is nil follows from the picture's shape; never both.
public struct PictureSize: Equatable, Sendable {
    /// What to do if the picture has another shape. Only matters when both sides are set.
    public enum Fit: String, Sendable { case crop, border }

    public let width: Int?
    public let height: Int?
    public let fit: Fit

    public init(width: Int? = nil, height: Int? = nil, fit: Fit = .crop) {
        self.width = width
        self.height = height
        self.fit = fit
    }

    /// At least one side, and each within 1 to 20000.
    public var isValid: Bool { (width != nil || height != nil) && [width, height].allSatisfy { $0.map((1...PictureSizeQuestion.longest).contains) ?? true } }
}

public struct PictureSizeQuestion: Sendable {
    public static let longest = 20_000

    public let presets: [SizePreset]
    public let original: (width: Int, height: Int)?
    /// Says why this size can't be used, or nil.
    public let check: @Sendable (PictureSize) -> String?

    /// The error is in words for the user, and empty while nothing is typed.
    public static func size(width: String, height: String, fit: PictureSize.Fit = .crop) -> Result<PictureSize, ConversionError> {
        var sides: [Int?] = []
        for typed in [width, height] {
            let text = typed.trimmingCharacters(in: .whitespaces)
            if text.isEmpty { sides.append(nil); continue }
            guard text.allSatisfy({ $0.isASCII && $0.isNumber }) else { return .failure(ConversionError("Type whole numbers of pixels, such as 1080.")) }
            guard let side = Int(text), (1...longest).contains(side) else { return .failure(ConversionError("Use 1 to \(longest) pixels.")) }
            sides.append(side)
        }
        let size = PictureSize(width: sides[0], height: sides[1], fit: fit)
        return size.isValid ? .success(size) : .failure(ConversionError(""))
    }
}

/// What the user answered.
public enum InputAnswer: Sendable {
    case password(Secret)
    /// In bytes.
    case sizeLimit(Int)
    case text(String)
    case timeRange(TimeRange)
    case pages([PageChoice])
    case choice(String)
    case pictureSize(PictureSize)
    case areas([PageArea])
    case signature(Signature)
    case filling(Filling)
    case crop(PictureCrop)
    case agreed
}

/// A password. Printing, logging or dumping it shows only dots.
///
/// Never put `reveal()` in a file name, an error, a log, a tool's arguments or its environment:
/// other programs can read those. Give it to a library directly, or to a tool through `job.run(…, stdin:)`.
public struct Secret: Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    private let value: String

    public init(_ value: String) { self.value = value }

    public func reveal() -> String { value }

    public var description: String { "••••" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: []) }
}

extension ConversionError {
    public static let noPassword = ConversionError("it needs a password")
    public static let noSizeLimit = ConversionError("it needs a size limit")
    public static let noTextTyped = ConversionError("it needs some text")
    public static let noTimeRange = ConversionError("it needs a start or an end")
    public static let noPages = ConversionError("it needs to know which pages to keep")
    public static let noChoice = ConversionError("it needs you to pick one of the choices")
    public static let noPictureSize = ConversionError("it needs a width or a height")
    public static let noAreas = ConversionError("it needs to know which parts to cover")
    public static let noSignature = ConversionError("it needs a signature and a place for it")
    static let differentQuestions = ConversionError("these files need different answers, so drop them separately")
}

/// A rectangle on a page, as people see the page: the crop box, after the page's own rotation.
public struct PageArea: Equatable, Sendable {
    /// The page in the original, counted from 0.
    public let index: Int
    /// In fractions of the page, 0 to 1, measured from its top left corner.
    public let rect: CGRect

    public init(index: Int, rect: CGRect) {
        self.index = index
        self.rect = rect
    }

    /// From a rectangle in the page's own coordinates, as PDFKit gives them. `box` is the crop box, `rotation` the page's own.
    public init(index: Int, pageRect r: CGRect, box: CGRect, rotation: Int) {
        let x = (r.minX - box.minX) / box.width, y = (box.maxY - r.maxY) / box.height, w = r.width / box.width, h = r.height / box.height
        switch (rotation % 360 + 360) % 360 {
        case 90: self.init(index: index, rect: CGRect(x: 1 - y - h, y: x, width: h, height: w))
        case 180: self.init(index: index, rect: CGRect(x: 1 - x - w, y: 1 - y - h, width: w, height: h))
        case 270: self.init(index: index, rect: CGRect(x: y, y: 1 - x - w, width: h, height: w))
        default: self.init(index: index, rect: CGRect(x: x, y: y, width: w, height: h))
        }
    }

    /// The same rectangle in the page's own coordinates, for drawing on it or making an annotation.
    public func pageRect(box: CGRect, rotation: Int) -> CGRect {
        let r = rect, x, y, w, h: CGFloat
        switch (rotation % 360 + 360) % 360 {
        case 90: (x, y, w, h) = (r.minY, 1 - r.maxX, r.height, r.width)
        case 180: (x, y, w, h) = (1 - r.maxX, 1 - r.maxY, r.width, r.height)
        case 270: (x, y, w, h) = (1 - r.maxY, r.minX, r.height, r.width)
        default: (x, y, w, h) = (r.minX, r.minY, r.width, r.height)
        }
        return CGRect(x: box.minX + x * box.width, y: box.maxY - (y + h) * box.height, width: w * box.width, height: h * box.height)
    }

    /// What is wrong with a list of areas, or nil. Leave out `pageCount` if it isn't known.
    public static func problem(_ areas: [PageArea], pageCount: Int? = nil) -> String? {
        if areas.isEmpty { return "no areas" }
        if let area = areas.first(where: { $0.index < 0 || $0.index >= pageCount ?? .max }) { return "there is no page with index \(area.index)" }
        let page = CGRect(x: -0.000_001, y: -0.000_001, width: 1.000_002, height: 1.000_002)
        return areas.allSatisfy { $0.rect.width > 0 && $0.rect.height > 0 && page.contains($0.rect) } ? nil : "an area isn't inside its page"
    }

    /// Cut off at the edges of the page, or nil if nothing is left.
    public var onPage: PageArea? {
        let cut = rect.intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        return cut.isNull || cut.width <= 0 || cut.height <= 0 ? nil : PageArea(index: index, rect: cut)
    }
}

public struct AreaQuestion: Sendable {
    public let file: URL
}

public struct SignatureQuestion: Sendable {
    public let file: URL
}

/// Someone's signature and where it goes. Printing, logging or dumping it shows nothing of it.
public struct Signature: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    /// A PNG with a transparent background, trimmed to the ink.
    public let picture: Data
    /// Never empty. Each has the shape of the picture, so draw it to fill the place.
    public let places: [PageArea]

    public init(picture: Data, places: [PageArea]) {
        self.picture = picture
        self.places = places
    }

    public var description: String { "Signature" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: []) }

    /// What is wrong with it, or nil. Leave out `pageCount` if it isn't known.
    public func problem(pageCount: Int? = nil) -> String? {
        picture.starts(with: [0x89, 0x50, 0x4E, 0x47]) ? PageArea.problem(places, pageCount: pageCount) : "the picture isn't a PNG"
    }
}
