import Darwin
import Foundation

/// The folders for unfinished work. They are removed as soon as the work is done, and their names say which process made them, so
/// that the app can clear up at its next start if it crashed or was forced to quit.
public enum TemporaryFolder {
    /// Without spaces, because LaTeX and others trip over them.
    private static let prefix = "whirlet-work-"
    /// What older versions called them, with spaces instead of hyphens. Nothing makes these any more.
    private static let oldPrefix = "Whirlet page "

    /// A new address. Nothing is created yet.
    public static func new() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("\(prefix)\(getpid())-\(UUID().uuidString)")
    }

    /// Removes the folders of processes that are gone. Those of other running copies, such as tests, stay.
    public static func removeAbandoned(in place: URL = FileManager.default.temporaryDirectory) {
        for name in (try? FileManager.default.contentsOfDirectory(atPath: place.path)) ?? [] {
            guard let (start, separator) = [(prefix, Character("-")), (oldPrefix, " ")].first(where: { name.hasPrefix($0.0) }) else { continue }
            let parts = name.dropFirst(start.count).split(separator: separator, maxSplits: 1)
            guard parts.count == 2, let process = pid_t(parts[0]), process > 0, UUID(uuidString: String(parts[1])) != nil else { continue }
            if kill(process, 0) == -1, errno == ESRCH { try? FileManager.default.removeItem(at: place.appendingPathComponent(name)) }
        }
    }
}
