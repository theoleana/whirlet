import AppKit

/// Which build this is. Development builds have their own name and open the wheel with Control
/// instead of Shift, so they can run next to the real app without both answering the same drag.
enum Build {
    static let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "File Converter"
    static let isDevelopment = Bundle.main.object(forInfoDictionaryKey: "FCDevelopmentBuild") as? Bool ?? false
    static let key = isDevelopment ? "Control" : "Shift"
    static let modifier: NSEvent.ModifierFlags = isDevelopment ? .control : .shift
}
