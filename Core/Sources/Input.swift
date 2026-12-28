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
    /// Set if this asks for a size limit.
    public var size: SizeQuestion?
    /// Set if this asks for a line of text. If neither is set, it asks for a password.
    public var text: TextQuestion?

    /// Asks for a password in a field that hides it. Empty passwords are never accepted.
    ///
    /// `check` runs in the background when the user presses the button. If it returns a message, the
    /// app shows it and lets the user try again. Never put the password in that message.
    public static func password(title: String, hint: String? = nil, confirm: Bool = false, button: String = "Continue",
                                check: @escaping @Sendable (Secret) -> String? = { _ in nil }) -> InputRequest {
        InputRequest(title: title, hint: hint, confirm: confirm, button: button, check: check)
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

    /// Whether what is typed so far can be submitted, and a message if it needs one.
    public func typed(_ first: String, repeated second: String) -> (ready: Bool, message: String?) {
        if first.isEmpty { return (false, nil) }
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

/// What the user answered.
public enum InputAnswer: Sendable {
    case password(Secret)
    /// In bytes.
    case sizeLimit(Int)
    case text(String)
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
    static let differentQuestions = ConversionError("these files need different answers, so drop them separately")
}
