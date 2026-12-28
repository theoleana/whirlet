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

    /// Asks for a password in a field that hides it. Empty passwords are never accepted.
    ///
    /// `check` runs in the background when the user presses the button. If it returns a message, the
    /// app shows it and lets the user try again. Never put the password in that message.
    public static func password(title: String, hint: String? = nil, confirm: Bool = false, button: String = "Continue",
                                check: @escaping @Sendable (Secret) -> String? = { _ in nil }) -> InputRequest {
        InputRequest(title: title, hint: hint, confirm: confirm, button: button, check: check)
    }

    /// Whether what is typed so far can be submitted, and a message if it needs one.
    public func typed(_ first: String, repeated second: String) -> (ready: Bool, message: String?) {
        if first.isEmpty { return (false, nil) }
        if confirm && first != second { return (false, second.isEmpty ? nil : "The passwords don't match.") }
        return (true, nil)
    }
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
    static let differentQuestions = ConversionError("these files need different answers, so drop them separately")
}
