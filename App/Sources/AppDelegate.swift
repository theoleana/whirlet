import AppKit
import ConverterCore
import ConverterRegistry

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let catalog = Catalog(ConverterRegistry.allConverters)
    private let watcher = DragWatcher()
    private let wheelPanel = WheelPanel(segments: [])
    private let message = MessagePanel()
    private let work = DispatchQueue(label: "conversion", qos: .userInitiated)
    private var questions: [InputWindow] = []
    private var statusItem: NSStatusItem?
    private var openCount = 0
    private var runningJobs = 0
    private var isQuitting = false
    private var quitSignal: DispatchSourceSignal?

    func applicationDidFinishLaunching(_ notification: Notification) {
        makeMenu()
        watcher.onOpen = { [weak self] in self?.openWheel() }
        watcher.onClose = { [weak self] in self?.dragReleased() }
        wheelPanel.wheel.onDrop = { [weak self] option, files in self?.convert(files, with: option) }
        wheelPanel.wheel.onDragFinished = { [weak self] in self?.closeWheel() }
        watcher.start()
        quitOnSignal()
        showWelcome()
    }

    /// Opening the app again while it runs: show that it is there.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showWelcome()
        return false
    }

    /// `kill`, which scripts/release.sh uses, behaves like choosing Quit.
    private func quitOnSignal() {
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler { NSApp.terminate(nil) }
        source.resume()
        quitSignal = source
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
        wheelPanel.offer(catalog.options(for: files))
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

    private func convert(_ files: [URL], with option: WheelOption) {
        let place = NSPoint(x: wheelPanel.frame.midX, y: wheelPanel.frame.midY)
        closeWheel()
        // A converter may look into the files to decide what to ask, so not on the main thread.
        DispatchQueue.global(qos: .userInitiated).async { [catalog] in
            let question = Result { try catalog.input(for: option, files: files) }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                switch question {
                case .success(nil): self.start(option, on: files, job: Job(), near: place)
                case .success(let request?): self.ask(request, then: option, on: files, near: place)
                case .failure(let error):
                    let refused = Feedback(option, files: files.count, refused: error as? ConversionError ?? .unreadable(error.localizedDescription))
                    self.message.show(refused, symbol: "exclamationmark.triangle.fill", near: place, for: 8)
                }
            }
        }
    }

    private func ask(_ request: InputRequest, then option: WheelOption, on files: [URL], near place: NSPoint) {
        let window = InputWindow(request) { [weak self] window, answer in
            self?.questions.removeAll { $0 === window }
            // No answer means Cancel: nothing starts and nothing is saved.
            if let answer { self?.start(option, on: files, job: Job(password: answer), near: place) }
        }
        questions.append(window)
        window.ask(near: place)
    }

    private func start(_ option: WheelOption, on files: [URL], job: Job, near place: NSPoint) {
        let count = files.count == 1 ? "1 file" : "\(files.count) files"
        message.showWorking("Working on \(count)…", near: place)
        runningJobs += 1
        showActivity()
        work.async { [catalog] in
            let results = catalog.run(option, on: files, job: job)
            let feedback = Feedback(option, combines: catalog.combines(option), files: files.count, results: results)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.message.show(
                    feedback,
                    symbol: feedback.isFailure ? "exclamationmark.triangle.fill" : "checkmark.circle.fill",
                    near: place, for: feedback.isFailure ? 8 : (feedback.details.isEmpty ? 2.5 : 4))
                self.runningJobs -= 1
                self.showActivity()
                if self.isQuitting, self.runningJobs == 0 { NSApp.reply(toApplicationShouldTerminate: true) }
            }
        }
    }

    // MARK: Menu bar

    /// The icon is filled while something is being converted, also if the message was dismissed.
    private func showActivity() {
        let base = Build.isDevelopment ? "hammer.circle" : "arrow.triangle.2.circlepath.circle"
        statusItem?.button?.image = NSImage(systemSymbolName: runningJobs > 0 ? base + ".fill" : base,
                                            accessibilityDescription: runningJobs > 0 ? "\(Build.name), working" : Build.name)
    }

    private func showWelcome() {
        guard let area = NSScreen.main?.visibleFrame else { return }
        message.show(
            Feedback(title: "\(Build.name) is running", details: [
                "Drag a file, hold \(Build.key), and drop it on what you want. To quit, use the icon in the menu bar.",
            ]),
            symbol: "arrow.triangle.2.circlepath.circle.fill", near: NSPoint(x: area.maxX, y: area.maxY), for: 6)
    }

    private func makeMenu() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.autoenablesItems = false
        let help = ["How to convert files", "1. Start dragging one or more files",
                     "2. Hold \(Build.key) to open the wheel", "3. Drop on what you want",
                     "Results appear next to the originals.", "",
                     "The wheel shows what fits your files.", "With many choices, point at a group to open it.", ""]
        for line in help + catalog.summary + ["Merging follows the order of the file names."] {
            if line.isEmpty { menu.addItem(.separator()); continue }
            menu.addItem(withTitle: line, action: nil, keyEquivalent: "").isEnabled = false
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit \(Build.name)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu
        statusItem = item
        showActivity()
    }
}
