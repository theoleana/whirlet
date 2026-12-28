import AppKit
import ConverterCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let watcher = DragWatcher()
    private let wheelPanel = WheelPanel(segments: Segment.all)
    private let message = MessagePanel()
    private let work = DispatchQueue(label: "conversion", qos: .userInitiated)
    private var statusItem: NSStatusItem?
    private var openCount = 0

    func applicationDidFinishLaunching(_ notification: Notification) {
        makeMenu()
        watcher.onOpen = { [weak self] in self?.openWheel() }
        watcher.onClose = { [weak self] in self?.dragReleased() }
        wheelPanel.wheel.onDrop = { [weak self] segment, files in self?.convert(files, with: segment) }
        wheelPanel.wheel.onDragFinished = { [weak self] in self?.closeWheel() }
        watcher.start()
        showWelcome()
    }

    /// Opening the app again while it runs: show that it is there.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showWelcome()
        return false
    }

    /// Let a running conversion finish so no half-written PDF is left behind.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        work.sync {}
        return .terminateNow
    }

    // MARK: Wheel

    private func openWheel() {
        openCount += 1
        message.orderOut(nil)
        wheelPanel.wheel.show(Segment.all)
        wheelPanel.show(near: NSEvent.mouseLocation)
        wheelPanel.fadeIn()
    }

    private func closeWheel() { wheelPanel.orderOut(nil) }

    /// The button came up or Escape was pressed. Over the wheel, the drop itself may arrive a moment
    /// later and needs the window to still be there; anywhere else, close at once.
    private func dragReleased() {
        guard wheelPanel.frame.contains(NSEvent.mouseLocation), NSEvent.pressedMouseButtons & 1 == 0 else {
            return closeWheel()
        }
        let current = openCount
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            if self?.openCount == current { self?.closeWheel() }
        }
    }

    private func convert(_ files: [URL], with segment: Segment) {
        let place = NSPoint(x: wheelPanel.frame.midX, y: wheelPanel.frame.midY)
        closeWheel()
        let count = files.count == 1 ? "1 file" : "\(files.count) files"
        message.show(Feedback(title: "Converting \(count)…"), symbol: "arrow.triangle.2.circlepath", near: place, for: nil)
        work.async {
            let feedback = Feedback(results: Batch.run(files, using: segment.convert), format: segment.title)
            DispatchQueue.main.async { [weak self] in
                self?.message.show(
                    feedback,
                    symbol: feedback.isFailure ? "exclamationmark.triangle.fill" : "checkmark.circle.fill",
                    near: place, for: feedback.isFailure ? 8 : 2.5)
            }
        }
    }

    // MARK: Menu bar

    private func showWelcome() {
        guard let area = NSScreen.main?.visibleFrame else { return }
        message.show(
            Feedback(title: "File Converter is running", details: [
                "Drag a photo, hold Shift, and drop it on PDF. To quit, use the icon in the menu bar.",
            ]),
            symbol: "arrow.triangle.2.circlepath.circle.fill", near: NSPoint(x: area.maxX, y: area.maxY), for: 6)
    }

    private func makeMenu() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "arrow.triangle.2.circlepath.circle",
                                     accessibilityDescription: "File Converter")
        let menu = NSMenu()
        menu.autoenablesItems = false
        for line in ["How to convert a photo to PDF", "1. Start dragging a JPG, PNG or HEIC file",
                     "2. Hold Shift to open the wheel", "3. Drop the file on PDF",
                     "The PDF appears next to the original."] {
            menu.addItem(withTitle: line, action: nil, keyEquivalent: "").isEnabled = false
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit File Converter", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu
        statusItem = item
    }
}
