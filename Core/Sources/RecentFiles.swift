import CoreGraphics
import Foundation

/// How the folder wheel shows the newest files of a folder that the pointer rests on, as the owner chose in Settings.
public enum RecentFilesStyle: String, CaseIterable, Sendable {
    case ring, list, off

    public var title: String {
        switch self {
        case .ring: "Ring around the wheel"
        case .list: "List beside the wheel"
        case .off: "Off"
        }
    }
}

extension AppSettings {
    public var recentFilesStyle: RecentFilesStyle {
        get { strings("RecentFilesStyle").first.flatMap(RecentFilesStyle.init) ?? .ring }
        set { store([newValue.rawValue], "RecentFilesStyle") }
    }

    /// A recent file that is dragged out leaves a copy behind in its folder.
    public var recentFilesCopy: Bool {
        get { strings("RecentFilesDragged") == ["copy"] }
        set { store([newValue ? "copy" : "move"], "RecentFilesDragged") }
    }
}

public struct RecentFile: Equatable, Sendable {
    public static let limit = 5

    public let url: URL
    /// When it came into the folder, or was last changed on a disk that doesn't note the first.
    public let date: Date
    /// Its contents are only in iCloud or another cloud. Reading them would download it.
    public let isElsewhere: Bool

    public init(url: URL, date: Date, isElsewhere: Bool = false) { (self.url, self.date, self.isElsewhere) = (url, date, isElsewhere) }

    /// Downloads that aren't finished have these endings.
    public static let unfinished: Set<String> = ["download", "crdownload", "part", "partial", "opdownload", "tmp", "temp", "aria2", "filepart", "!ut"]

    /// The newest files right in this folder, newest first. Never opens a file. Call it off the main thread: a disk may be asleep,
    /// and macOS may ask for permission.
    public static func newest(in folder: URL, limit: Int = limit) throws -> [RecentFile] {
        let keys: Set<URLResourceKey> = [.addedToDirectoryDateKey, .contentModificationDateKey, .isDirectoryKey, .isPackageKey]
        let found = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles).compactMap { url -> RecentFile? in
            guard !unfinished.contains(url.pathExtension.lowercased()), let facts = try? url.resourceValues(forKeys: keys), facts.isDirectory != true || facts.isPackage == true,
                  let date = facts.addedToDirectoryDate ?? facts.contentModificationDate else { return nil }
            return RecentFile(url: url, date: date)
        }
        return found.sorted { ($1.date, $0.url.lastPathComponent) < ($0.date, $1.url.lastPathComponent) }.prefix(limit).map { file in
            var info = stat()
            return RecentFile(url: file.url, date: file.date, isElsewhere: lstat(file.url.path, &info) == 0 && info.st_flags & 0x4000_0000 != 0)
        }
    }

    /// Such as "10 minutes ago", "Yesterday", "Monday" or "24 December".
    public func when(now: Date = Date(), calendar: Calendar = .current) -> String {
        let minutes = Int(now.timeIntervalSince(date) / 60), days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        if minutes >= 0, days == 0 {
            if minutes < 1 { return "Just now" }
            return minutes < 60 ? "\(minutes) minute\(minutes == 1 ? "" : "s") ago" : "\(minutes / 60) hour\(minutes / 60 == 1 ? "" : "s") ago"
        }
        if days == 1 { return "Yesterday" }
        let words = DateFormatter()
        (words.calendar, words.timeZone, words.locale) = (calendar, calendar.timeZone, calendar.locale ?? .current)
        words.setLocalizedDateFormatFromTemplate((2...6).contains(days) ? "EEEE" : calendar.isDate(date, equalTo: now, toGranularity: .year) ? "dMMMM" : "dMMMMy")
        return words.string(from: date)
    }
}
