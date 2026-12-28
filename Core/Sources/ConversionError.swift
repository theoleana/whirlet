import Foundation

/// Why a file couldn't be converted, in words for the user. It is shown as "photo.jpg: <message>".
/// Converters add their own in their own folder:
/// `extension ConversionError { static let noSubtitles = ConversionError("it has no subtitles") }`
public struct ConversionError: Error, Equatable {
    public let message: String

    public init(_ message: String) { self.message = message }

    public static let unsupported = ConversionError("this type of file isn't supported")
    public static let isFolder = ConversionError("folders aren't supported")
    public static let missing = ConversionError("the file could not be found")
    public static let damaged = ConversionError("the file is damaged or incomplete")
    public static let empty = ConversionError("the file is empty")
    public static let passwordProtected = ConversionError("it's protected with a password")
    public static let timedOut = ConversionError("it took too long, so I stopped")
    public static let cancelled = ConversionError("it was stopped")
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
