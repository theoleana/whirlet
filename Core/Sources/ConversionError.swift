import Foundation

/// Why a file couldn't be converted, in words for the user. It is shown as "photo.jpg: <message>".
/// Converters add their own in their own folder:
/// `extension ConversionError { static let noSubtitles = ConversionError("it has no subtitles") }`
public struct ConversionError: Error, Equatable {
    public let message: String

    /// The file is already as the option would make it. Combined steps then go on with the file as it is.
    public let isNothingToDo: Bool
    /// For `isNothingToDo`: what might still give something away. See `Output.stillInside`.
    public let stillInside: [String]
    /// The person stopped it.
    let isStop: Bool

    public init(_ message: String) { self.init(message, isNothingToDo: false) }

    private init(_ message: String, isNothingToDo: Bool, stillInside: [String] = [], isStop: Bool = false) {
        (self.message, self.isNothingToDo, self.stillInside, self.isStop) = (message, isNothingToDo, stillInside, isStop)
    }

    /// Use it when a file needs no work, such as a PDF that can't get any smaller.
    public static func nothingToDo(_ message: String, stillInside: [String] = []) -> ConversionError { .init(message, isNothingToDo: true, stillInside: stillInside) }
    static func stopped(during step: String) -> ConversionError { .init("stopped during \(step)", isNothingToDo: false, isStop: true) }

    public static let unsupported = ConversionError("this type of file isn't supported")
    public static let isFolder = ConversionError("folders aren't supported")
    public static let missing = ConversionError("the file could not be found")
    public static let damaged = ConversionError("the file is damaged or incomplete")
    public static let empty = ConversionError("the file is empty")
    public static let passwordProtected = ConversionError("it's protected with a password")
    public static let timedOut = ConversionError("it took too long, so I stopped")
    public static let cancelled = ConversionError("it was stopped", isNothingToDo: false, isStop: true)
    public static let renderFailed = ConversionError("the pages couldn't be drawn")
    public static func unreadable(_ why: String) -> ConversionError { .init("couldn't be opened (\(why))") }
    public static func cannotWrite(_ why: String) -> ConversionError { .init("couldn't save the result (\(why))") }
    public static func already(_ title: String) -> ConversionError { .init("it's already a \(title)") }

    /// Runs `body`, turning any other error into one with a message.
    public static func catching<T>(_ body: () throws -> T) -> Result<T, ConversionError> {
        autoreleasepool {
            do { return .success(try body()) } catch let error as ConversionError { return .failure(error) } catch {
                return .failure(.unreadable(error.localizedDescription))
            }
        }
    }
}
