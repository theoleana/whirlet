import AppKit
import ConverterCore
import ConverterRegistry

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let catalog = Catalog(ConverterRegistry.allConverters)
    private let watcher = DragWatcher()
    private let wheelPanel = WheelPanel(segments: [])
    private let message = MessagePanel()
    /// One queue for each option: a long video doesn't hold up a photo, but the same converter never runs twice at once.
    private var queues: [String: DispatchQueue] = [:]
    private var running: [RunningJob] = []
    private var questions: [InputWindow] = []
    private var statusItem: NSStatusItem?
    private var openCount = 0
    private var runningItem: NSMenuItem?
    private var quitWhenDone = false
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
        source.setEventHandler { [weak self] in
            self?.quitWhenDone = true  // Don't ask; let them finish.
            NSApp.terminate(nil)
        }
        source.resume()
        quitSignal = source
    }

    /// Nothing half-written is ever left behind: running conversions either finish or are stopped and tidied up.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !running.isEmpty else { return .terminateNow }
        if !quitWhenDone {
            let alert = NSAlert()
            alert.messageText = running.count == 1 ? "A conversion is still running." : "\(running.count) conversions are still running."
            alert.informativeText = "If you stop now, unfinished results are removed. Your originals are safe either way."
            ["Finish, Then Quit", "Stop and Quit", "Don't Quit"].forEach { alert.addButton(withTitle: $0) }
            NSApp.activate(ignoringOtherApps: true)
            switch alert.runModal() {
            case .alertFirstButtonReturn: break
            case .alertSecondButtonReturn: running.forEach { $0.job.cancel() }
            default: return .terminateCancel
            }
            if running.isEmpty { return .terminateNow }  // They finished while the question was open.
        }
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
            if let answer { self?.start(option, on: files, job: Job(answer: answer), near: place) }
        }
        questions.append(window)
        window.ask(near: place)
    }

    private func start(_ option: WheelOption, on files: [URL], job: Job, near place: NSPoint) {
        let entry = RunningJob(job)
        let queue = queues[option.id] ?? DispatchQueue(label: "conversion \(option.id)", qos: .userInitiated)
        queues[option.id] = queue
        entry.message.showWorking("Working on \(files.count == 1 ? "1 file" : "\(files.count) files")…", near: freePlace(place)) { job.cancel() }
        job.onProgress { [weak entry] progress in DispatchQueue.main.async { entry?.message.working?.show(progress) } }
        running.append(entry)
        showActivity()
        // Keeps macOS from slowing the app down while no window is open.
        let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Converting files")
        queue.async { [catalog] in
            let results = catalog.run(option, on: files, job: job)
            let feedback = Feedback(option, combines: catalog.combines(option), files: files.count, results: results)
            DispatchQueue.main.async { [weak self] in
                ProcessInfo.processInfo.endActivity(activity)
                guard let self else { return }
                let frame = entry.message.frame  // It may have been moved.
                entry.message.show(
                    feedback,
                    symbol: feedback.isFailure ? "exclamationmark.triangle.fill" : job.isCancelled ? "xmark.circle.fill" : "checkmark.circle.fill",
                    near: NSPoint(x: frame.midX, y: frame.midY), for: feedback.isFailure ? 8 : (feedback.details.isEmpty ? 2.5 : 4))
                self.running.removeAll { $0 === entry }
                self.showActivity()
                if self.isQuitting, self.running.isEmpty { NSApp.reply(toApplicationShouldTerminate: true) }
            }
        }
    }

    /// Moves down until no other working message is in the way.
    private func freePlace(_ point: NSPoint) -> NSPoint {
        var place = point
        let taken = running.filter { $0.message.isVisible }.map { $0.message.frame }
        for _ in 0..<6 {
            let size = WorkingView.size
            let mine = NSRect(x: place.x - size.width / 2, y: place.y - size.height / 2, width: size.width, height: size.height)
            guard taken.contains(where: mine.intersects) else { break }
            place.y -= size.height + 10
        }
        return place
    }

    @objc private func showRunning() { running.forEach { $0.message.orderFrontRegardless() } }

    // MARK: Menu bar

    /// The icon is filled while something is being converted, also if the message was dismissed.
    private func showActivity() {
        let base = Build.isDevelopment ? "hammer.circle" : "arrow.triangle.2.circlepath.circle"
        runningItem?.isEnabled = !running.isEmpty
        statusItem?.button?.image = NSImage(systemSymbolName: !running.isEmpty ? base + ".fill" : base,
                                            accessibilityDescription: !running.isEmpty ? "\(Build.name), working" : Build.name)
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
        let show = menu.addItem(withTitle: "Show Running Conversions", action: #selector(showRunning), keyEquivalent: "")
        show.target = self
        runningItem = show
        menu.addItem(withTitle: "Quit \(Build.name)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu
        statusItem = item
        showActivity()
    }
}

private final class RunningJob {
    let job: Job
    let message = MessagePanel()
    init(_ job: Job) { self.job = job }
}
