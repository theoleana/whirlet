import AppKit
import ConverterCore
import ConverterRegistry
import TextReading

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// With the owner's own options; made again when those change in Settings.
    private lazy var catalog = Catalog(ConverterRegistry.allConverters, extras: [.share, .rename]).with(settings.combinedOptions)
    private let watcher = DragWatcher()
    let wheelPanel = WheelPanel(segments: [])
    private let message = MessagePanel()
    /// A long video doesn't hold up a photo, but the same converter never runs twice at once.
    private let line = WorkLine()
    private let conversions = DispatchQueue(label: "conversions", qos: .userInitiated, attributes: .concurrent)
    private var running: [RunningJob] = []
    var isWorking: Bool { !running.isEmpty }
    private var questions: [AnyObject] = []
    private var statusItem: NSStatusItem?
    private var openCount = 0
    private let menu = StatusMenu()
    private let finder = FinderService()
    private let updates = Updates()
    private var folderWatcher: FolderWatcher?
    private var watched = WatchedQueue()
    private var isAskingAboutWatched = false
    private let settings: AppSettings
    /// Tests must replace it, so that they never touch what the owner copied.
    var clipboard = NSPasteboard.general
    /// How often each option was used up to when the app started. Not brought up to date after each drop, so that
    /// options don't change places while someone is getting used to them.
    private lazy var usesAtStart = settings.uses
    private var ranking: WheelRanking {
        // Switched off or reset in Settings: then at once.
        WheelRanking(starred: settings.starred, uses: settings.uses.isEmpty ? [:] : usesAtStart)
    }
    private lazy var shortcuts = Shortcuts(settings)
    private let moves = DispatchQueue(label: "moving", qos: .userInitiated)
    private var folders: [WheelOption] { FavouriteFolders.options(settings.favouriteFolders, copying: settings.foldersThatCopy) }
    private let login = LoginItem(defaults: .standard)
    private lazy var textReader = TextReaderCare(settings)
    private var settingsWindow: SettingsWindow?
    private let spareMemory = SpareMemory()
    private lazy var screenshots = Screenshots(settings)
    /// The most recent drop that saved something. Forgotten when the app quits.
    private(set) var lastDrop: Undoable?
    /// What the most recent drop made, for sharing. Never from the watched folder.
    private var lastResult: [URL] = []
    private var lastWarnings: [String] = []
    private let shareSheet: ShareSheet = SystemShareSheet()
    private var isUndoing = false
    let copiedLabel = CopiedLabel()
    /// Kept while its files may still be pasted or shared.
    private(set) var lastCopied: CopiedItem?
    private var quitWhenDone = false
    private var isQuitting = false
    private var quitSignal: DispatchSourceSignal?

    /// Tests must pass their own defaults.
    init(_ defaults: UserDefaults = .standard) {
        settings = AppSettings(defaults)
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        _ = usesAtStart
        TextReader.program = Bundle.main.executableURL
        DispatchQueue.global(qos: .utility).async { TemporaryFolder.removeAbandoned() }
        Look.theme = .chosen(in: settings)
        makeMenu()
        watcher.onOpen = { [weak self] in self?.openWheel() }
        watcher.onClose = { [weak self] in self?.dragReleased() }
        wheelPanel.wheel.onDrop = { [weak self] option, files in
            guard let self else { return }
            let place = NSPoint(x: self.wheelPanel.frame.midX, y: self.wheelPanel.frame.midY)
            let keepsOriginal = self.wheelPanel.wheel.keepsOriginal
            self.closeWheel()
            if keepsOriginal, let folder = FavouriteFolders.folder(option) { return self.move(files, to: folder, keepsOriginals: true, near: place) }
            self.convert(files, with: option, near: place)
        }
        wheelPanel.wheel.onDragFinished = { [weak self] in
            guard let self else { return }
            self.wheelPanel.fadeOut(cancelled: self.wheelPanel.isOnHub(NSEvent.mouseLocation))
        }
        wheelPanel.bin.bin.onDrop = { [weak self] files in
            guard let self else { return }
            let place = NSPoint(x: self.wheelPanel.frame.midX, y: self.wheelPanel.frame.midY)
            self.closeWheel()
            self.putInBin(files, near: place)
        }
        wheelPanel.bin.bin.onDragFinished = { [weak self] in if self?.wheelPanel.isDraggingOut == false { self?.closeWheel() } }
        wheelPanel.onOpenFile = { [weak self] in self?.open($0) }
        wheelPanel.onOpenApp = { [weak self] app in
            let place = NSEvent.mouseLocation
            if app == .screenshot { self?.takeScreenshot(near: place); return }
            OpenApp.bringForward(app) {
                self?.message.show(Feedback(title: "Couldn't open \(app.name)", details: ["Open it from the Dock instead."], isFailure: true), symbol: "questionmark.app", near: place, for: 5)
            }
        }
        watcher.onFollow = { [weak self] in self?.wheelPanel.follow(NSEvent.mouseLocation) }
        watcher.start()
        wheelPanel.wheel.drag.onBegin = { [weak self] in self?.watcher.ownDragBegins() }
        finder.onFiles = { [weak self] in self?.chooseForSelected($0) }
        NSApp.servicesProvider = finder
        ServiceRefresh.afterUpdate(to: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String, settings: .standard)
        quitOnSignal()
        login.appStarted()
        updates?.start()
        watchFolder()
        shortcuts.onFolders = { [weak self] in self?.chooseFolder() }
        shortcuts.onFiles = { [weak self] in self?.chooseForSelected($0) }
        shortcuts.onRefused = { [weak self] in
            self?.message.show(Feedback(title: "\(Build.name) can't see what is selected", details: ["Allow it to control Finder in System Settings, under Privacy & Security, Automation. Or right-click the files and choose Convert with \(Build.name)…."], isFailure: true),
                               symbol: "hand.raised.fill", near: NSEvent.mouseLocation, for: 8)
        }
        shortcuts.isWheelOpen = { [weak self] in self?.wheelPanel.isChoosing ?? false }
        shortcuts.apply()
        textReader.check(after: 30)
        if !Self.wasOpenedAtLogin { showWelcome() }
    }

    /// macOS says so in the message that starts the app. Then no welcome: it would appear after every restart.
    private static var wasOpenedAtLogin: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent, event.eventID == AEEventID(kAEOpenApplication) else { return false }
        return event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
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
        wheelPanel.handOverDrag()
        message.orderOut(nil)
        let files = WheelView.files(on: NSPasteboard(name: .drag))
        let hidden = settings.hidden
        let folders = files.isEmpty ? [] : folders
        if folders.isEmpty, let explanation = catalog.allHidden(for: files, hiding: hidden) {
            return message.show(explanation, symbol: "eye.slash", near: NSEvent.mouseLocation, for: 5)
        }
        let ranking = ranking
        wheelPanel.offer(withBin(ranking.sorted(options(for: files, hiding: hidden)) + folders), favourites: ranking.starred)
        wheelPanel.show(near: NSEvent.mouseLocation)
        if !files.isEmpty, settings.binPlace == .below { wheelPanel.offerBin() }
        wheelPanel.fadeIn()
    }

    private func options(for files: [URL], hiding hidden: HiddenOptions) -> [WheelOption] {
        let changes = settings.converterSettings
        return catalog.options(for: files, hiding: hidden).map { catalog.named($0, changes) }
    }

    /// Never alone: the whole wheel would be the bin.
    private func withBin(_ options: [WheelOption]) -> [WheelOption] { options.isEmpty ? [] : options + [settings.binPlace.option].compactMap { $0 } }

    private func closeWheel() { wheelPanel.fadeOut() }

    /// The button came up or Escape was pressed. Over the wheel, the drop itself may arrive a moment
    /// later and needs the window to still be there; anywhere else, close at once.
    private func dragReleased() {
        guard wheelPanel.takesDrop(at: NSEvent.mouseLocation), NSEvent.pressedMouseButtons & 1 == 0 else {
            return closeWheel()
        }
        guard !wheelPanel.isOnHub(NSEvent.mouseLocation) else { return wheelPanel.fadeOut(cancelled: true) }
        let current = openCount
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            if self?.openCount == current { self?.closeWheel() }
        }
    }

    /// Selected in Finder, then the keyboard shortcut or a right-click: the wheel opens for clicks and keys.
    private func chooseForSelected(_ files: [URL]) {
        choose(for: files, near: NSEvent.mouseLocation, isCopied: false)
    }

    /// With `isCopied`, the files were copied in Finder: then they are never moved, and there is no bin.
    private func choose(for files: [URL], near place: NSPoint, isCopied: Bool) {
        let hidden = settings.hidden, ranking = ranking
        openCount += 1
        message.orderOut(nil)
        guard !files.isEmpty else {
            return message.show(Feedback(title: "Nothing is selected", details: ["Select files in Finder first, then try again."]), symbol: "cursorarrow.click", near: place, for: 4)
        }
        if folders.isEmpty, let explanation = catalog.allHidden(for: files, hiding: hidden) { return message.show(explanation, symbol: "eye.slash", near: place, for: 5) }
        let options = ranking.sorted(options(for: files, hiding: hidden)) + folders
        guard !options.isEmpty else {
            return message.show(Feedback(title: "Can't convert this", details: [], isFailure: true), symbol: "nosign", near: place, for: 4)
        }
        wheelPanel.offer(isCopied ? options : withBin(options), favourites: ranking.starred)
        wheelPanel.choose(near: place) { [weak self] option in
            self?.copiedLabel.disappear()
            guard let self, let option else { return }
            if isCopied, let folder = FavouriteFolders.folder(option) {
                self.carry("Copying to \(folder.lastPathComponent)…", near: place) { FolderMove(to: folder, keepsOriginal: true).run(files, job: $0) }
            } else { self.convert(files, with: option, near: place) }
        }
        if isCopied { label(files.count == 1 ? "Copied file" : "\(files.count) copied files", files.map(\.lastPathComponent).joined(separator: ", "), NSWorkspace.shared.icon(forFile: files[0].path)) }
        wheelPanel.fadeIn()
    }

    // MARK: Favourite folders

    /// The shortcut was pressed: the wheel shows the favourite folders, and the chosen one opens in Finder. Pressed again, it closes.
    func chooseFolder() {
        guard !wheelPanel.isDraggingOut else { return }  // A recent file is still on its way out of the wheel.
        if wheelPanel.isChoosing { return wheelPanel.cancelChoice() }
        let place = NSEvent.mouseLocation
        openCount += 1
        message.orderOut(nil)
        FolderWindow.prepare()
        wheelPanel.wheel.drag.copies = settings.recentFilesCopy
        let copied = settings.copiedResult != .off && CopiedItem.kind(clipboard.types) != nil ? [WheelOption.copied] : []
        // Screenshot is with the open apps, or on the wheel if they are off.
        let hasApps = settings.openAppsPlace != .off
        let choices = folders + copied + (settings.offersScreenshot && !hasApps ? [.screenshot] : [])
        // Without folders, one slice would be the whole wheel.
        wheelPanel.offer(folders.isEmpty && choices.count < 2 ? choices + [.addFolders] : withBin(choices), files: settings.recentFilesStyle)
        wheelPanel.choose(near: place, opensFolders: true) { [weak self] option in
            self?.shortcuts.wheelClosed()
            if let folder = option.flatMap(FavouriteFolders.folder) { self?.open(folder, near: place) }
            if option?.isBin == true { self?.openBin(near: place) }
            if option == .screenshot { self?.takeScreenshot(near: place) }
            if option == .copied { self?.chooseForCopied(near: place) }
            if option == .addFolders { self?.openSettings(.folders) }
        }
        if settings.binPlace == .below { wheelPanel.offerBin() }  // For a recent file that is dragged out.
        shortcuts.wheelOpened { [weak self] in self?.wheelPanel.letGo(at: $0) }
        wheelPanel.fadeIn()
        if hasApps { wheelPanel.offer(apps: OpenApp.all() + (settings.offersScreenshot ? [.screenshot] : []), isBeside: settings.openAppsPlace == .beside) }
    }

    // MARK: What was copied

    /// Opens the ordinary wheel for the picture, text or files that were copied last. This is the only place where the app reads it.
    private func chooseForCopied(near place: NSPoint) {
        openCount += 1
        let current = openCount
        // macOS may ask the owner first.
        DispatchQueue.global(qos: .userInitiated).async { [clipboard] in
            let files = CopiedItem.files(from: clipboard), item = CopiedItem(from: clipboard)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.openCount == current else { return }
                if !files.isEmpty { return self.choose(for: files, near: place, isCopied: true) }
                guard let item else {
                    return self.message.show(Feedback(title: "Couldn't use what you copied", details: ["Copy it again and try once more. If macOS asked and you said no, allow \(Build.name) in System Settings, under Privacy & Security, Paste from Other Apps."], isFailure: true),
                                             symbol: "doc.on.clipboard", near: place, for: 8)
                }
                self.choose(for: item, near: place)
            }
        }
    }

    private func choose(for item: CopiedItem, near place: NSPoint) {
        let hidden = settings.hidden, ranking = ranking, options = ranking.sorted(options(for: [item.file], hiding: hidden).filter { $0 != .rename }) + folders  // It has no name of its own.
        if options.isEmpty, let explanation = catalog.allHidden(for: [item.file], hiding: hidden) { return message.show(explanation, symbol: "eye.slash", near: place, for: 5) }
        message.orderOut(nil)
        wheelPanel.offer(options, favourites: ranking.starred)
        wheelPanel.choose(near: place) { [weak self] option in
            self?.copiedLabel.disappear()
            if let option { self?.convert([item.file], with: option, near: place, copied: item) }
        }
        label(item.title, item.words, item.picture)
        wheelPanel.fadeIn()
    }

    /// Says above the wheel what it is for.
    private func label(_ title: String, _ words: String, _ picture: NSImage?) {
        copiedLabel.show(title, words, picture, wheel: NSPoint(x: wheelPanel.frame.midX, y: wheelPanel.frame.midY), fullRadius: wheelPanel.wheel.tracker.fullRadius, inside: (wheelPanel.screen ?? NSScreen.main)?.visibleFrame ?? wheelPanel.frame)
    }

    /// The copied thing itself, as a file in a favourite folder.
    private func save(_ item: CopiedItem, in folder: URL, near place: NSPoint) {
        carry("Saving in \(folder.lastPathComponent)…", near: place) { job in
            let (feedback, record) = FolderMove(to: folder, keepsOriginal: true).run([item.file], job: job)
            let isSaved = !feedback.isFailure && record != nil
            return (isSaved ? Feedback(title: "Saved \(item.file.lastPathComponent) in \(folder.lastPathComponent)", details: feedback.details) : feedback, record)
        }
    }

    /// Puts the results on the clipboard, and keeps `item` if they are in its folder.
    private func makeReadyToPaste(_ files: [URL], of item: CopiedItem?) {
        let needsFiles = CopiedItem.copy(files, to: clipboard)
        lastCopied = needsFiles ? item : nil
    }

    private static func readyToPaste(_ files: [URL], _ feedback: Feedback?, isSaved: Bool) -> Feedback {
        Feedback(title: "Ready to paste", details: ["\(ShareOffer.name(files)).\(isSaved ? "" : " Nothing was saved.")"] + (feedback?.details ?? []), isFailure: feedback?.isFailure ?? false, warnings: feedback?.warnings ?? [])
    }

    private func takeScreenshot(near place: NSPoint) {
        screenshots.onAsk = { [weak self] in self?.ask($0, near: place, then: $1) }
        screenshots.onMessage = { [weak self] in self?.message.show($0, symbol: $1, near: $2, for: $0.isFailure ? 8 : 2.5) }
        screenshots.onSave = { [weak self] work, spot in self?.carry("Saving the screenshot…", near: spot, work: work) }
        screenshots.onDone = { [weak self] in self?.spareMemory.handBack() }
        screenshots.begin()
    }

    private func open(_ folder: URL, near place: NSPoint) {
        FolderWindow.open(folder, at: place) { [weak self] in
            self?.message.show(Feedback(title: "Couldn't open \(folder.lastPathComponent)", details: ["It was moved, renamed or can't be read. Choose it again in Settings, under Folders."], isFailure: true),
                               symbol: "folder.badge.questionmark", near: place, for: 8)
        }
    }

    /// A recent file on the folder wheel was clicked: the same as a double click in Finder.
    private func open(_ file: URL) {
        let place = NSEvent.mouseLocation
        NSWorkspace.shared.open(file, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            guard error != nil else { return }
            DispatchQueue.main.async { [weak self] in
                self?.message.show(Feedback(title: "Couldn't open \(file.lastPathComponent)", details: ["It was moved or deleted, or no app on this Mac opens it."], isFailure: true), symbol: "questionmark.folder", near: place, for: 5)
            }
        }
    }

    private func openBin(near place: NSPoint) {
        guard let bin = FileManager.default.urls(for: .trashDirectory, in: .userDomainMask).first else { return }
        FolderWindow.open(bin, at: place) { [weak self] in
            self?.message.show(Feedback(title: "Couldn't open the Bin", details: ["Open it from the Dock instead."], isFailure: true), symbol: "trash", near: place, for: 5)
        }
    }

    /// The first time, it says that files are moved and not copied. If the answer is Cancel, it asks again the next time.
    private func move(_ files: [URL], to folder: URL, keepsOriginals: Bool, near place: NSPoint) {
        guard keepsOriginals || settings.knowsAboutMoving else {
            return ask(.moving(files, to: folder), near: place) { [weak self] answer in
                guard let self, answer != nil else { return }
                self.settings.knowsAboutMoving = true
                self.move(files, to: folder, keepsOriginals: false, near: place)
            }
        }
        carry("\(keepsOriginals ? "Copying" : "Moving") to \(folder.lastPathComponent)…", near: place) { FolderMove(to: folder, keepsOriginal: keepsOriginals).run(files, job: $0) }
    }

    /// Asks nothing first, because Undo puts everything back.
    private func putInBin(_ files: [URL], near place: NSPoint) { carry("Moving to the Bin…", near: place) { FileBin().run(files, job: $0) } }

    /// Shows the new names first. Nothing happens until the person presses Rename.
    private func rename(_ files: [URL], near place: NSPoint) {
        DispatchQueue.global(qos: .userInitiated).async {
            let batch = RenameBatch(files)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                let window = RenameWindow(batch) { [weak self] window, rows in
                    self?.questions.removeAll { $0 === window }
                    if let rows { self?.carry("Renaming…", near: place) { Renaming().run(rows, job: $0) } }
                }
                self.questions.append(window)
                window.ask(near: place)
            }
        }
    }

    /// Runs `work` off the main thread, one after another, and says how it went.
    private func carry(_ words: String, near place: NSPoint, work: @escaping (Job) -> (feedback: Feedback, record: Undoable?)) {
        let job = Job(), entry = RunningJob(job)
        running.append(entry)
        showActivity()
        // Nearly always done at once. Only a copy to another disk takes long enough for a message.
        let patience = DispatchWorkItem { [weak self] in
            guard let self else { return }
            entry.message.showWorking(words, near: self.freePlace(place)) { job.cancel() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: patience)
        let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Moving files")
        moves.async {
            let (feedback, record) = work(job)
            DispatchQueue.main.async { [weak self] in
                ProcessInfo.processInfo.endActivity(activity)
                patience.cancel()
                guard let self else { return }
                let frame = entry.message.frame, spot = entry.message.working == nil ? place : NSPoint(x: frame.midX, y: frame.midY)
                entry.message.show(feedback, symbol: feedback.isFailure ? "exclamationmark.triangle.fill" : job.isCancelled ? "xmark.circle.fill" : "checkmark.circle.fill",
                                   near: spot, for: feedback.isFailure ? 8 : feedback.details.isEmpty ? 2.5 : 5)
                self.running.removeAll { $0 === entry }
                if let record { self.lastDrop = record }
                self.showActivity()
                if self.isQuitting, self.running.isEmpty { return NSApp.reply(toApplicationShouldTerminate: true) }
                self.convertNextWatched()
            }
        }
    }

    /// `agreed`: programs that the owner said may be downloaded for this.
    /// `copied` if the file is only what the owner copied, and there is no original.
    func convert(_ files: [URL], with option: WheelOption, near place: NSPoint, agreed: [Download] = [], copied: CopiedItem? = nil) {
        if let copied, let folder = FavouriteFolders.folder(option) { return save(copied, in: folder, near: place) }
        if let folder = FavouriteFolders.folder(option) { return move(files, to: folder, keepsOriginals: FavouriteFolders.copies(option), near: place) }
        if option.isBin { return putInBin(files, near: place) }
        if option == .rename {
            settings.countUse(of: option)
            return rename(files, near: place)
        }
        if option == .share {
            settings.countUse(of: option)
            if let copied { lastCopied = copied }  // Until the next one, because nobody says when sharing is done.
            return share(files, near: place)
        }
        // A converter may look into the files to decide what to ask, so not on the main thread.
        DispatchQueue.global(qos: .userInitiated).async { [catalog] in
            let missing = catalog.missing(for: option, files: files)
            // Nobody is asked twice about a download that is already running.
            let unasked = missing.filter { program in !agreed.contains(program) && !Installer.shared.isInstalling(program) }
            guard unasked.isEmpty else {
                return DispatchQueue.main.async { [weak self] in
                    self?.ask(.downloads(unasked), near: place) { answer in
                        if answer != nil { self?.convert(files, with: option, near: place, agreed: agreed + unasked, copied: copied) }
                    }
                }
            }
            let question = Result { try catalog.input(for: option, files: files) }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                switch question {
                case .success(nil): self.start(option, on: files, job: Job(), near: place, downloading: missing, copied: copied)
                case .success(let request?):
                    self.ask(request, near: place) { [weak self] answer in
                        // No answer means Cancel: nothing starts and nothing is saved.
                        if let answer { self?.start(option, on: files, job: Job(answer: answer), near: place, downloading: missing, copied: copied) }
                    }
                case .failure(let error):
                    let refused = Feedback(option, files: files.count, refused: error as? ConversionError ?? .unreadable(error.localizedDescription))
                    self.message.show(refused, symbol: "exclamationmark.triangle.fill", near: place, for: 8)
                }
            }
        }
    }

    /// Opens macOS's list of ways to share. Whatever happens there, the files stay as they are, and Undo has nothing to do with it.
    /// A warning is read first; then the person presses Share.
    private func share(_ files: [URL], warnings: [String] = [], near place: NSPoint) {
        let offer = ShareOffer(files: files, sheet: shareSheet)
        message.show(Feedback(title: "Share \(ShareOffer.name(files))", warnings: warnings), symbol: "square.and.arrow.up", near: place, for: nil, share: offer)
        if warnings.isEmpty { message.sharePressed() }
    }

    private func ask(_ request: InputRequest, near place: NSPoint, then use: @escaping (InputAnswer?) -> Void) {
        let finish = { [weak self] (window: AnyObject, answer: InputAnswer?) in
            self?.questions.removeAll { $0 === window }
            use(answer)
        }
        if let pages = request.pages {
            let window = PagesWindow(request, pages, finish: finish)
            questions.append(window)
            window.ask(near: place)
        } else if let areas = request.areas {
            let window = AreasWindow(request, areas, finish: finish)
            questions.append(window)
            window.ask(near: place)
        } else if let signature = request.signature {
            let window = SignatureWindow(request, signature, store: .own, finish: finish)
            questions.append(window)
            window.ask(near: place)
        } else if let filling = request.filling {
            let window = FillWindow(request, filling, finish: finish)
            questions.append(window)
            window.ask(near: place)
        } else if let crop = request.crop {
            let window = CropWindow(request, crop, finish: finish)
            questions.append(window)
            window.ask(near: place)
        } else {
            let window = InputWindow(request, finish: finish)
            questions.append(window)
            window.ask(near: place)
        }
    }

    // MARK: Watched folder

    /// Starts, or starts again after a change in Settings.
    private func watchFolder() {
        folderWatcher?.stop()
        folderWatcher = nil
        watched = WatchedQueue()
        guard let folder = settings.watchedFolder, !settings.watchedOptions.isEmpty else { return }
        folderWatcher = FolderWatcher(folder, onFiles: { [weak self] files in
            self?.watched.add(files)
            self?.convertNextWatched()
        }, onMissing: { [weak self] in
            self?.message.show(Feedback(title: "The watched folder is missing", details: ["“\(folder.lastPathComponent)” was moved, renamed or can't be read. Nothing is converted until it's back, or you choose another in Settings."], isFailure: true),
                               symbol: "folder.badge.questionmark", near: Self.corner, for: 8)
        })
    }

    /// Where messages go that nobody is waiting for.
    private static var corner: NSPoint { NSScreen.main.map { NSPoint(x: $0.visibleFrame.maxX, y: $0.visibleFrame.maxY) } ?? .zero }

    private func convertNextWatched() {
        guard running.isEmpty, !isQuitting, !isUndoing, !isAskingAboutWatched, let (file, option) = watched.next(settings.watchedOptions, catalog) else { return }
        isAskingAboutWatched = true
        DispatchQueue.global(qos: .utility).async { [catalog] in
            let missing = catalog.missing(for: option, files: [file]), question = Result { try catalog.input(for: option, files: [file]) }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.isAskingAboutWatched = false
                if missing.isEmpty, case .success(nil) = question { return self.start(option, on: [file], job: Job(), near: Self.corner, isWatched: true) }
                // Such as a password: nobody may be there to answer.
                self.message.show(Feedback(title: "Couldn't convert “\(file.lastPathComponent)” by itself", details: [missing.first.map { "It needs \($0.name), which isn't on this Mac. Drag the file onto the wheel once to download it." } ?? "It needs an answer from you. Drag it onto the wheel instead."], isFailure: true),
                                  symbol: "questionmark.folder", near: Self.corner, for: 8)
                self.convertNextWatched()
            }
        }
    }

    private func start(_ option: WheelOption, on files: [URL], job: Job, near place: NSPoint, isWatched: Bool = false, downloading programs: [Download] = [], copied: CopiedItem? = nil) {
        // Nothing is ever saved next to a copied thing: its folder goes when the work is done.
        let folder = copied == nil ? settings.saveFolder : settings.copiedResult == .paste ? nil : CopiedItem.place(settings.saveFolder)
        job.destination = folder ?? copied?.results
        job.settings = settings.converterSettings
        if !isWatched { settings.countUse(of: option) }
        let entry = RunningJob(job)
        entry.message.showWorking("Working on \(files.count == 1 ? "1 file" : "\(files.count) files")…", near: freePlace(place)) { job.cancel() }
        job.onProgress { [weak entry] progress in DispatchQueue.main.async { entry?.message.working?.show(progress) } }
        running.append(entry)
        showActivity()
        // Keeps macOS from slowing the app down while no window is open.
        let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Converting files")
        let suggestsSharing = catalog.suggestsSharing(option)
        let work = { [catalog] (problem: ConversionError?) -> Void in
            // A failed download is one message, however many files wait for it.
            let results = problem.map { error in files.map { ConversionResult(source: $0, outcome: .failure(error)) } } ?? catalog.run(option, on: files, job: job)
            let feedback: Feedback
            if let problem, problem != .cancelled { feedback = Feedback(option, files: files.count, refused: problem) } else {
                feedback = Feedback(option, combines: catalog.combines(option), files: files.count, results: results, place: job.place)
            }
            DispatchQueue.main.async { [weak self] in
                ProcessInfo.processInfo.endActivity(activity)
                guard let self else { return }
                let frame = entry.message.frame  // It may have been moved.
                let made = job.results
                // Combined steps can end in a folder of the owner's, also when the rest is only pasted.
                let kept = job.saved.filter { copied?.holds($0.url) != true }, isReady = copied.map { item in !made.isEmpty && made.allSatisfy(item.holds) } ?? false
                if isReady { self.makeReadyToPaste(made, of: copied) }
                let shown = isReady ? Self.readyToPaste(made, Feedback(option, combines: catalog.combines(option), files: files.count, results: results), isSaved: !kept.isEmpty) : feedback
                entry.message.show(
                    shown,
                    symbol: feedback.isFailure ? "exclamationmark.triangle.fill" : job.isCancelled ? "xmark.circle.fill" : "checkmark.circle.fill",
                    near: NSPoint(x: frame.midX, y: frame.midY), for: !feedback.warnings.isEmpty ? (isWatched ? 20 : nil) : feedback.isFailure || job.missedFolder ? 8 : (copied != nil && !isReady && !made.isEmpty ? 8 : feedback.details.isEmpty ? 2.5 : 4),
                    share: copied != nil || isWatched || job.isCancelled || job.saved.isEmpty ? nil : ShareOffer(files: made, isSuggested: suggestsSharing, sheet: self.shareSheet),
                    copy: copied == nil || isReady || made.isEmpty ? nil : { [weak self, weak panel = entry.message] in
                        guard let self, let panel else { return }
                        let present = made.filter { FileManager.default.fileExists(atPath: $0.path) }, middle = NSPoint(x: panel.frame.midX, y: panel.frame.midY)
                        guard !present.isEmpty else { return panel.show(Feedback(title: "Nothing to copy", details: ["\(ShareOffer.name(made)) isn't there any more."], isFailure: true), symbol: "questionmark", near: middle, for: 5) }
                        self.makeReadyToPaste(present, of: nil)
                        panel.show(Self.readyToPaste(present, nil, isSaved: true), symbol: "checkmark.circle.fill", near: middle, for: 2.5)
                    })
                if !isWatched, !isReady, !job.saved.isEmpty { (self.lastResult, self.lastWarnings) = (made, feedback.warnings) }
                self.running.removeAll { $0 === entry }
                if self.folderWatcher != nil { self.watched.made(job.saved) }
                if isWatched, !job.isCancelled { results.filter { (try? $0.outcome.get()) == nil }.forEach { self.folderWatcher?.couldNotUse($0.source) } }
                if let record = UndoRecord(kept) { self.lastDrop = record }
                self.showActivity()
                self.textReader.workEnded()
                if self.running.isEmpty { self.spareMemory.handBack() }
                if self.isQuitting, self.running.isEmpty { return NSApp.reply(toApplicationShouldTerminate: true) }
                self.convertNextWatched()
            }
        }
        let workers = catalog.workers(for: option, files: files)
        let begin = { [line, conversions] in
            line.enter(workers) {
                conversions.async {
                    work(nil)
                    DispatchQueue.main.async { line.leave(workers) }
                }
            }
        }
        guard !programs.isEmpty else { return begin() }
        // Not in the line yet: a long download doesn't hold up files that need nothing.
        DispatchQueue.global(qos: .userInitiated).async {
            switch ConversionError.catching({ try programs.forEach { try Installer.shared.install($0, job: job) } }) {
            case .success: DispatchQueue.main.async(execute: begin)
            case .failure(let error): work(error)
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

    private func showRunning() { running.forEach { $0.message.orderFrontRegardless() } }

    // MARK: Menu bar

    /// The icon is filled while something is being converted, also if the message was dismissed.
    private func showActivity() {
        statusItem?.button?.image = MenuBarIcon.image(isWorking: !running.isEmpty)
    }

    private func showWelcome() {
        guard let area = NSScreen.main?.visibleFrame else { return }
        message.show(
            Feedback(title: "\(Build.name) is running", details: [
                "Drag a file, hold \(Build.key), and drop it on what you want. To quit, use the icon in the menu bar.",
            ]),
            symbol: Badge.logo, near: NSPoint(x: area.maxX, y: area.maxY), for: 6)
    }

    private func makeMenu() {
        menu.contents = { [weak self] in
            guard let self else { return StatusMenu.Contents() }
            let result = self.lastResult.filter { FileManager.default.fileExists(atPath: $0.path) }
            return StatusMenu.Contents(undo: self.isUndoing ? nil : self.lastDrop?.name, undoWords: self.lastDrop?.explanation, isWorking: !self.running.isEmpty, share: result.isEmpty ? nil : ShareOffer.name(result), shortcut: self.settings.fileCombination?.words ?? FinderShortcut.current, folderShortcut: self.shortcuts.folderKey.combination?.words)
        }
        menu.onUndo = { [weak self] in self?.undo() }
        menu.onShare = { [weak self] in
            guard let self else { return }
            self.share(self.lastResult.filter { FileManager.default.fileExists(atPath: $0.path) }, warnings: self.lastWarnings, near: Self.corner)
        }
        menu.onScreenshot = { [weak self] in self?.takeScreenshot(near: Self.corner) }
        menu.onShowRunning = { [weak self] in self?.showRunning() }
        if let updates { menu.onUpdate = { updates.check() } }
        menu.onSettings = { [weak self] in self?.openSettings() }
        menu.rebuild()
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.menu = menu
        statusItem = item
        showActivity()
    }

    private func openSettings(_ tab: SettingsView.Tab? = nil) {
        if let tab, settingsWindow == nil { SettingsWindow.start(at: tab) }
        let window = settingsWindow ?? makeSettingsWindow()
        settingsWindow = window
        shortcuts.apply()  // Keys that another app had may be free now.
        window.open()
    }

    private func makeSettingsWindow() -> SettingsWindow {
        let model = SettingsModel(catalog: catalog, settings: settings, login: login, signatures: .own, updates: updates)
        model.isWorking = { [weak self] in self?.running.isEmpty == false }
        model.onFavouritesChange = { [weak self] in self?.shortcuts.apply() }
        model.tryKeys = { [weak self] in self?.shortcuts.try($0) ?? false }
        model.isFolderKeyTaken = { [weak self] in self?.shortcuts.isFolderKeyTaken ?? false }
        model.onWatchChange = { [weak self] in self?.watchFolder() }
        model.onStepsChange = { [weak self] in self?.catalog = $0 }
        let window = SettingsWindow(model: model)
        window.onClose = { [weak self] in
            self?.settingsWindow = nil
            self?.spareMemory.handBack()
        }
        return window
    }

    private func undo() {
        guard let record = lastDrop, running.isEmpty, !isUndoing else { return }
        isUndoing = true
        lastDrop = nil
        // The Trash can be slow on other disks.
        DispatchQueue.global(qos: .userInitiated).async {
            let (feedback, rest) = record.takeBack()
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.isUndoing = false
                defer { self.convertNextWatched() }
                if self.lastDrop == nil { self.lastDrop = rest }
                guard let area = NSScreen.main?.visibleFrame else { return }
                self.message.show(feedback, symbol: feedback.isFailure ? "exclamationmark.triangle.fill" : "arrow.uturn.backward.circle.fill",
                                  near: NSPoint(x: area.maxX, y: area.maxY), for: feedback.isFailure ? 8 : 3)
            }
        }
    }
}

private final class RunningJob {
    let job: Job
    let message = MessagePanel()
    init(_ job: Job) { self.job = job }
}
