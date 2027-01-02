import AppKit
import ConverterCore

/// Notices file drags in other apps. Watches mouse events only, and *asks* for the state of Shift and
/// Escape while a button is held, so macOS needs no Accessibility or Input Monitoring permission.
final class DragWatcher {
    var onOpen: (() -> Void)?
    var onClose: (() -> Void)?
    /// About 30 times a second while the wheel is open for a drag.
    var onFollow: (() -> Void)?

    private let pasteboard = NSPasteboard(name: .drag)
    private lazy var tracker = DragTracker(changeCount: pasteboard.changeCount)
    private var monitor: Any?
    private var timer: Timer?

    func start() {
        _ = tracker
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged]) { [weak self] event in
            guard let self else { return }
            if event.type == .leftMouseDown { self.tracker.mouseDown(changeCount: self.pasteboard.changeCount) }
            if event.type == .leftMouseDragged { self.startPolling() }
        }
    }

    /// A file is about to be dragged out of the wheel. macOS tells an app nothing about the mouse in its own windows.
    func ownDragBegins() {
        tracker.mouseDown(changeCount: pasteboard.changeCount, shift: NSEvent.modifierFlags.contains(Build.modifier))
        startPolling()
    }

    /// Polls only while the button is held, so Shift works even when the mouse is still.
    private func startPolling() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        tick()
    }

    private func tick() {
        let buttonDown = NSEvent.pressedMouseButtons & 1 == 1
        let action = tracker.update(
            buttonDown: buttonDown,
            changeCount: pasteboard.changeCount,
            // Looks at the kind of content only, never at the files themselves.
            hasFiles: pasteboard.types?.contains(.fileURL) ?? false,
            shift: NSEvent.modifierFlags.contains(Build.modifier),
            escape: CGEventSource.keyState(.combinedSessionState, key: 53)
        )
        switch action {
        case .open: onOpen?()
        case .close: onClose?()
        case .none: if tracker.isWheelOpen { onFollow?() }
        }
        if !buttonDown {
            timer?.invalidate()
            timer = nil
        }
    }
}
