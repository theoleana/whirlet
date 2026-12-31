import AppKit
import ConverterCore

/// The two keyboard shortcuts: one opens the favourite folders from any app, the other the wheel for the files selected in Finder.
/// They may be the same keys. The usual one for files belongs to macOS (see `FinderService`); this has it only if the owner chose others.
/// macOS wakes the app when one is pressed, so nothing runs in between.
final class Shortcuts {
    /// Opens or closes the folder wheel.
    var onFolders = {}
    /// Opens the wheel for these files. Empty if nothing is selected.
    var onFiles: ([URL]) -> Void = { _ in }
    /// macOS doesn't let the app ask Finder what is selected.
    var onRefused = {}
    var isWheelOpen: () -> Bool = { false }
    /// Replaced in tests.
    var isFinderInFront = { Finder.isInFront }
    var selection = Finder.selection
    var serviceWords = { FinderShortcut.current }
    var clock = { ProcessInfo.processInfo.systemUptime }
    var pointer = { NSEvent.mouseLocation }
    var isButtonDown = { NSEvent.pressedMouseButtons != 0 }
    var heldNow = { NSEvent.modifierFlags }

    let folderKey = HotKey(), fileKey = HotKey()
    private let settings: AppSettings
    private var observer: NSObjectProtocol?

    init(_ settings: AppSettings) {
        self.settings = settings
        folderKey.onPress = { [weak self] in self?.folderKeysPressed() }
        folderKey.onRelease = { [weak self] in self?.released() }
        fileKey.onPress = { [weak self] in self?.askForFiles() }
    }

    deinit { stopWatchingApps() }

    // MARK: Which keys

    /// Only while there are favourite folders, so that the keys stay free for other apps otherwise.
    private var folderKeys: KeyCombination? { settings.favouriteFolders.isEmpty ? nil : settings.folderCombination }

    /// The same keys do both. That includes the ones that macOS has for the files: once they are the folders' too, they come here first.
    private var isShared: Bool { folderKeys.map { $0 == settings.fileCombination || $0.words == serviceWords() } ?? false }

    /// Starts to use what is chosen in Settings.
    func apply() {
        folderKey.use(folderKeys)
        stopWatchingApps()
        guard let own = settings.fileCombination, own != folderKeys else {
            fileKey.use(nil)
            return
        }
        // Other apps keep these keys: they are only taken while Finder is in front.
        observer = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in self?.followFinder(own) }
        followFinder(own)
    }

    private func followFinder(_ keys: KeyCombination) { fileKey.use(isFinderInFront() ? keys : nil) }

    private func stopWatchingApps() {
        if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observer = nil
    }

    /// While new keys are chosen: nil lets go of all of them. False if another app has them.
    func `try`(_ keys: KeyCombination?) -> Bool {
        stopWatchingApps()
        fileKey.use(nil)
        return folderKey.use(keys)
    }

    /// Another app has the folders' keys.
    var isFolderKeyTaken: Bool { folderKey.isRefused }

    // MARK: Pressed

    /// Long enough for Finder, which was measured to need about 10 thousandths of a second, and too short to notice.
    static let patience: TimeInterval = 0.3

    private func folderKeysPressed() {
        guard !isButtonDown() else { return }  // Not in the middle of a drag.
        (pressed, hold) = (clock(), nil)
        guard isShared, !isWheelOpen(), isFinderInFront() else { return onFolders() }
        selection(false, Self.patience) { [weak self] in
            if case .files(let files) = $0, !files.isEmpty { self?.onFiles(files) } else { self?.onFolders() }
        }
    }

    private func askForFiles() {
        guard !isButtonDown() else { return }
        selection(true, 3) { [weak self] in
            switch $0 {
            case .files(let files): self?.onFiles(files)
            case .notAllowed: self?.onRefused()
            case .noAnswer: self?.onFiles([])
            }
        }
    }

    // MARK: Letting go

    /// A tap leaves the wheel open for a click. After this long, letting go chooses.
    static let shortestHold: TimeInterval = 0.3
    /// Near the edge of the screen a folder can be under the pointer from the start, so it must have moved as well.
    static let shortestMove: CGFloat = 4

    /// When the keys went down; nil once they are up.
    private var pressed: TimeInterval?
    private var hold: (start: TimeInterval, place: NSPoint, letGo: (NSPoint) -> Void)?
    private var monitor: Any?

    /// The folder wheel has opened. `letGo` is called with the pointer if the keys are still down now, and are let go over a choice later.
    func wheelOpened(letGo: @escaping (NSPoint) -> Void) {
        wheelClosed()
        guard settings.letGoOpens, let pressed, let keys = folderKey.combination, heldNow().isSuperset(of: keys.held) else { return }
        hold = (pressed, pointer(), letGo)
        // Control or Option may come up before the letter. The open wheel has the keyboard, so the app is told.
        monitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            if !event.modifierFlags.isSuperset(of: keys.held) { self?.released() }
            return event
        }
    }

    func wheelClosed() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        (monitor, hold) = (nil, nil)
    }

    private func released() {
        pressed = nil
        guard let hold else { return }
        wheelClosed()  // Whichever key comes up first counts, and only once.
        let now = pointer()
        guard !isButtonDown(), clock() - hold.start >= Self.shortestHold, hypot(now.x - hold.place.x, now.y - hold.place.y) >= Self.shortestMove else { return }
        hold.letGo(now)
    }
}
