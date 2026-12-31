import CoreGraphics
import Foundation

/// Where the bin is, as the owner chose in Settings.
public enum BinPlace: String, CaseIterable, Sendable {
    case below, folders, slice, off

    public var title: String {
        switch self {
        case .below: "Below the wheel"
        case .folders: "With my folders"
        case .slice: "Its own slice"
        case .off: "Off"
        }
    }

    /// The bin as a choice on the wheel, or nil if it isn't one.
    public var option: WheelOption? {
        switch self {
        case .below, .off: nil
        case .folders: WheelOption(id: WheelOption.binID, title: "Bin", symbol: "trash", order: 8900, group: .folders)
        case .slice: WheelOption(id: WheelOption.binID, title: "Bin", symbol: "trash", order: 8900, group: WheelGroup(id: "bin", title: "Bin", symbol: "trash", order: 8900))
        }
    }
}

extension WheelOption {
    static let binID = "bin"
    public var isBin: Bool { id == Self.binID }
}

extension AppSettings {
    public var binPlace: BinPlace {
        get { strings("BinPlace").first.flatMap(BinPlace.init) ?? .below }
        set { store([newValue.rawValue], "BinPlace") }
    }
}

/// Puts files in the Mac's own Bin, as Finder does. Nothing here empties it or deletes anything.
public struct FileBin {
    /// Replaced in tests. Returns where the file is now.
    var trash: (URL) throws -> URL? = { file in
        var place: NSURL?
        try FileManager.default.trashItem(at: file, resultingItemURL: &place)
        return place as URL?
    }

    public init() {}

    /// Call it off the main thread. One failure never stops the others.
    public func run(_ files: [URL], job: Job = Job()) -> (feedback: Feedback, record: Undoable?) {
        var gone: [String] = [], moved: [FolderMove.Moved] = [], problems: [String] = [], isStopped = false
        for file in files {
            if job.isCancelled { isStopped = true; break }
            switch ConversionError.catching({ try put(file) }) {
            case .success(let item):
                gone.append(file.lastPathComponent)
                if let item { moved.append(item) }
            case .failure(let error): problems.append("\(file.lastPathComponent): \(error.message)")
            }
        }
        let title: String
        if isStopped { title = "Stopped" } else if gone.isEmpty { title = "Couldn't move \(files.count == 1 ? "this" : "these \(files.count) items") to the Bin" } else if gone.count < files.count {
            title = "Moved \(gone.count) of \(files.count) items to the Bin"
        } else { title = "Moved \(gone.count == 1 ? gone[0] : "\(gone.count) items") to the Bin" }
        var details = problems
        if isStopped { details.append(gone.isEmpty ? "Nothing was moved." : "\(gone.count) of \(files.count) items were already moved.") }
        if details.count > 5 { details = details.prefix(4) + ["…and \(details.count - 4) more"] }
        return (Feedback(title: title, details: details, isFailure: !problems.isEmpty), MoveRecord(moved))
    }

    /// Nil if macOS doesn't say where it went, so that Undo can't bring it back.
    private func put(_ file: URL) throws -> FolderMove.Moved? {
        guard SavedItem.Stamp(file) != nil else { throw ConversionError.missing }
        let source = file.deletingLastPathComponent().resolvingSymlinksInPath().appendingPathComponent(file.lastPathComponent)
        guard !source.pathComponents.contains(where: { $0 == ".Trash" || $0 == ".Trashes" }) else { throw ConversionError("it's already in the Bin") }
        guard (try? source.resourceValues(forKeys: [.isVolumeKey]))?.isVolume != true else { throw ConversionError.wholeDisk("moved") }
        guard !FolderMove.belongsToAnApp(source) else { throw ConversionError.belongsToAnApp }
        guard !FolderMove.isLocked(source) else { throw ConversionError.cannot("moved", "it's locked") }
        do {
            guard let place = try trash(source), let stamp = SavedItem.Stamp(place) else { return nil }
            return FolderMove.Moved(from: file, to: place, stamp: stamp, wasCopied: false, isOriginalLeft: false, isBinned: true)
        } catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFeatureUnsupportedError {
            throw ConversionError("this disk has no Bin, so it stays where it is")
        } catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFileWriteNoPermissionError {
            throw ConversionError.cannot("moved", "macOS doesn't allow it")
        }
    }
}

/// Decides when the bin beside the wheel shows: once the file was on the wheel and is dragged off it, until it is back on.
public struct BinReveal {
    /// Moving to and fro across the edge mustn't make it flicker.
    static let slack: CGFloat = 8
    private var hasBeenOn = false
    public private(set) var isShown = false

    public init() {}

    /// `distance` from the wheel's middle, `radius` of the glass as it is now.
    public mutating func move(_ distance: CGFloat, radius: CGFloat) {
        if distance <= radius { (hasBeenOn, isShown) = (true, false) } else if hasBeenOn, distance > radius + Self.slack { isShown = true }
    }

    /// The drag is over, but the wheel stays. It must be on the wheel again before the bin can show.
    public mutating func end() { (hasBeenOn, isShown) = (false, false) }

    /// The middle of the bin: below the wheel at its full size, so that it never moves while someone aims at it. Above, if there is no room.
    public static func center(wheel: CGPoint, fullRadius: CGFloat, binRadius: CGFloat, inside area: CGRect) -> CGPoint {
        let away = fullRadius + 10 + binRadius, below = wheel.y - away
        return CGPoint(x: wheel.x, y: below - binRadius >= area.minY ? below : wheel.y + away)
    }
}
