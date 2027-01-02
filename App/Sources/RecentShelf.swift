import AppKit
import ConverterCore
import QuickLookThumbnailing
import UniformTypeIdentifiers

/// The newest files of the folder that the pointer rests on, for the ring and for the list. Looks at a folder only then,
/// keeps what it found while the wheel is open, and does nothing at all otherwise.
final class RecentShelf {
    struct Item: Equatable {
        let file: RecentFile
        /// The system's icon at first, then a preview.
        var picture: NSImage
        var name: String { file.url.lastPathComponent }
    }

    /// How long the pointer must stay on a folder.
    static let pause: TimeInterval = 0.4
    static let pictureSize = NSSize(width: 56, height: 44)

    /// The files of a folder are ready; there may be none.
    var onFiles: ((_ folder: URL) -> Void)?
    /// A preview is ready.
    var onPicture: (() -> Void)?
    /// Replaced in tests.
    var find: (URL) -> [RecentFile] = { (try? RecentFile.newest(in: $0)) ?? [] }

    private var found: [URL: [Item]] = [:]
    private var looking: Set<URL> = []
    private var resting: (folder: URL, timer: Timer)?
    private var wanted: URL?
    private var previews: [QLThumbnailGenerator.Request] = []
    /// A new number each time the wheel closes, so that a late answer is dropped.
    private var visit = 0

    func items(_ folder: URL) -> [Item] { found[folder] ?? [] }

    /// Call it whenever the pointer moves. Nil if it isn't on a folder, or on the one whose files are shown already.
    func rest(on folder: URL?) {
        guard folder != resting?.folder else { return }
        resting?.timer.invalidate()
        resting = nil
        wanted = nil
        guard let folder else { return }
        let timer = Timer(timeInterval: Self.pause, repeats: false) { [weak self] _ in self?.look(in: folder) }
        RunLoop.main.add(timer, forMode: .common)
        resting = (folder, timer)
    }

    /// At once, for the keyboard.
    func look(in folder: URL) {
        wanted = folder
        if found[folder] != nil { onFiles?(folder); return }
        guard looking.insert(folder).inserted else { return }
        let visit = visit
        DispatchQueue.global(qos: .userInitiated).async { [find] in
            let files = find(folder)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.looking.remove(folder)
                guard visit == self.visit else { return }
                self.found[folder] = files.map { Item(file: $0, picture: Self.icon($0)) }
                guard self.wanted == folder else { return }  // The pointer has moved on.
                self.preview(folder)
                self.onFiles?(folder)
            }
        }
    }

    func close() {
        rest(on: nil)
        visit += 1
        previews.forEach(QLThumbnailGenerator.shared.cancel)
        (previews, found, looking) = ([], [:], [])
    }

    private static func icon(_ file: RecentFile) -> NSImage {
        file.isElsewhere ? NSWorkspace.shared.icon(for: UTType(filenameExtension: file.url.pathExtension) ?? .data) : NSWorkspace.shared.icon(forFile: file.url.path)
    }

    /// A file that is only in the cloud keeps its icon: a preview would download it.
    private func preview(_ folder: URL) {
        let visit = visit, scale = NSScreen.screens.map(\.backingScaleFactor).max() ?? 2
        for (place, item) in items(folder).enumerated() where !item.file.isElsewhere {
            let request = QLThumbnailGenerator.Request(fileAt: item.file.url, size: Self.pictureSize, scale: scale, representationTypes: .thumbnail)
            previews.append(request)
            QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { [weak self] preview, _ in
                guard let picture = preview?.nsImage else { return }
                DispatchQueue.main.async {
                    guard let self, visit == self.visit, self.found[folder]?.indices.contains(place) == true else { return }
                    self.found[folder]?[place].picture = picture
                    self.onPicture?()
                }
            }
        }
    }
}

/// Drags a file out of the ring or the list. It goes wherever a file from Finder can go. Whirlet itself does nothing to it, unless Shift
/// opens the wheel for it on the way: then it is like any file from Finder.
final class FileDrag: NSObject, NSDraggingSource {
    private(set) var isRunning = false
    /// Shift opened the wheel for this file.
    private(set) var isForWheel = false
    /// Just before it starts.
    var onBegin: (() -> Void)?
    /// The file that is on its way out.
    private(set) var place: Int?
    /// The original stays, wherever the file is dropped. If not, it goes as from Finder: moved on the same disk, copied to another one or into an app.
    var copies = false
    /// On the screen.
    var onMove: ((NSPoint) -> Void)?
    var onEnd: ((_ wasTaken: Bool, NSPoint) -> Void)?

    /// `frame` is where the picture is in `view`.
    func begin(_ item: RecentShelf.Item, at place: Int, from view: NSView, _ frame: NSRect, _ event: NSEvent) {
        guard !isRunning else { return }
        let dragged = NSDraggingItem(pasteboardWriter: item.file.url as NSURL)
        dragged.setDraggingFrame(frame, contents: item.picture)
        pretend(place)
        onBegin?()
        view.beginDraggingSession(with: [dragged], event: event, source: self)
    }

    /// Everything but the system's part, which needs a real mouse.
    func pretend(_ place: Int) { (isRunning, isForWheel, self.place) = (true, false, place) }

    /// From here on the wheel treats the file as if it came from Finder.
    func handOver() { (isRunning, isForWheel, place) = (false, true, nil) }

    /// As from Finder, but without `.delete`, which would ask Whirlet to remove the file.
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { mask(context) }
    func mask(_ context: NSDraggingContext) -> NSDragOperation {
        // Within Whirlet only the bin and the wheel take it, and they do the work themselves. They choose what the pointer shows.
        context == .withinApplication ? [.generic, .copy, .link] : copies ? .copy : [.copy, .link, .generic, .move]
    }

    /// With only a copy offered, holding Command would leave nothing to do.
    func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { copies }

    func draggingSession(_ session: NSDraggingSession, movedTo point: NSPoint) { if !isForWheel { onMove?(point) } }

    func draggingSession(_ session: NSDraggingSession, endedAt point: NSPoint, operation: NSDragOperation) { finish(operation != [], point) }

    func finish(_ wasTaken: Bool, _ point: NSPoint) {
        // The wheel hears about the end itself, but perhaps after this.
        guard !isForWheel else { return DispatchQueue.main.async { self.isForWheel = false } }
        place = nil
        onEnd?(wasTaken, point)
        // The views that the file passed over are told about the end as well, perhaps after this.
        DispatchQueue.main.async { self.isRunning = false }
    }
}
