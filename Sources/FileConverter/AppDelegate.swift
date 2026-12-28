import AppKit
import ConverterCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let watcher = DragWatcher()
    private let wheelPanel = WheelPanel(segments: [])
    private let message = MessagePanel()
    private let work = DispatchQueue(label: "conversion", qos: .userInitiated)
    private var statusItem: NSStatusItem?
    private var openCount = 0
    private var runningJobs = 0
    private var isQuitting = false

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

    /// Let running conversions finish so nothing half-written is left behind.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard runningJobs > 0 else { return .terminateNow }
        isQuitting = true
        return .terminateLater
    }

    // MARK: Wheel

    private func openWheel() {
        openCount += 1
        message.orderOut(nil)
        let files = WheelView.files(on: NSPasteboard(name: .drag))
        wheelPanel.wheel.show(Operation.available(for: files).map(Segment.init))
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
        message.show(Feedback(title: "Working on \(count)…"), symbol: "arrow.triangle.2.circlepath", near: place, for: nil)
        runningJobs += 1
        work.async {
            let results = Converter.run(segment.operation, on: files)
            let feedback = Feedback(segment.operation, files: files.count, results: results)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.message.show(
                    feedback,
                    symbol: feedback.isFailure ? "exclamationmark.triangle.fill" : "checkmark.circle.fill",
                    near: place, for: feedback.isFailure ? 8 : (feedback.details.isEmpty ? 2.5 : 4))
                self.runningJobs -= 1
                if self.isQuitting, self.runningJobs == 0 { NSApp.reply(toApplicationShouldTerminate: true) }
            }
        }
    }

    // MARK: Menu bar

    private func showWelcome() {
        guard let area = NSScreen.main?.visibleFrame else { return }
        message.show(
            Feedback(title: "File Converter is running", details: [
                "Drag a file, hold Shift, and drop it on what you want. To quit, use the icon in the menu bar.",
            ]),
            symbol: "arrow.triangle.2.circlepath.circle.fill", near: NSPoint(x: area.maxX, y: area.maxY), for: 6)
    }

    private func makeMenu() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "arrow.triangle.2.circlepath.circle",
                                     accessibilityDescription: "File Converter")
        let menu = NSMenu()
        menu.autoenablesItems = false
        for line in ["How to convert files", "1. Start dragging one or more files",
                     "2. Hold Shift to open the wheel", "3. Drop on what you want",
                     "Results appear next to the originals.", "",
                     "Photos and documents: make a PDF", "PDFs: compress, split, JPG, PNG, text",
                     "Several photos or PDFs: merge, in name order"] {
            if line.isEmpty { menu.addItem(.separator()); continue }
            menu.addItem(withTitle: line, action: nil, keyEquivalent: "").isEnabled = false
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit File Converter", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu
        statusItem = item
    }
}
