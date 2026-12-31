import AppKit
import ConverterCore
import ImageIO
import TextReading

/// Select part of the screen, then copy its text, save it or drag it out. macOS's own tool does the selecting. The picture is only in
/// memory until then: the file that the tool writes is read and removed at once, and another one is made only while it is dragged out.
final class Screenshots {
    var onAsk: (InputRequest, @escaping (InputAnswer?) -> Void) -> Void = { _, _ in }
    var onMessage: (Feedback, _ symbol: String, NSPoint) -> Void = { _, _, _ in }
    /// Runs this off the main thread and says how it went.
    var onSave: (@escaping (Job) -> (feedback: Feedback, record: Undoable?), NSPoint) -> Void = { _, _ in }
    /// The picture is gone.
    var onDone = {}

    /// Replaced in tests. macOS checks the permission of the app that starts its tool, so there is no way around it.
    var isAllowed = { CGPreflightScreenCaptureAccess() }
    var askMacOS = { _ = CGRequestScreenCaptureAccess() }
    var openSystemSettings = {
        if let page = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") { NSWorkspace.shared.open(page) }
    }
    /// Writes a picture to this address, or nothing if the person pressed Escape. Calls back on any thread.
    var select: (URL, @escaping () -> Void) -> Void = Screenshots.selectWithMacOS
    var read: (CGImage, @escaping (Bool) -> Void) throws -> [TextLine] = { try TextReader.read($0, onWait: $1) }
    var clipboard = NSPasteboard.general
    var now = { Date() }
    /// The wheel must be gone before the screen is pictured.
    static let pause: TimeInterval = 0.35

    private let settings: AppSettings
    private(set) var panel: ScreenshotPanel?
    private var isSelecting = false

    init(_ settings: AppSettings) { self.settings = settings }

    func begin() {
        guard !isSelecting else { return }
        guard isAllowed() else {
            let wasAsked = settings.askedForScreen
            return onAsk(.screenAccess(for: Build.name, wasAsked: wasAsked)) { [weak self] answer in
                guard let self, answer != nil else { return }
                self.settings.askedForScreen = true
                if wasAsked { self.openSystemSettings() } else { self.askMacOS() }
            }
        }
        isSelecting = true
        discard()
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.pause) { [self] in
            let folder = TemporaryFolder.new(), file = folder.appendingPathComponent("screenshot.png")
            do { try Self.makePrivate(folder) } catch {
                isSelecting = false
                return onMessage(Self.failed, "exclamationmark.triangle.fill", NSEvent.mouseLocation)
            }
            select(file) {
                let picture = try? Data(contentsOf: file)
                try? FileManager.default.removeItem(at: folder)
                DispatchQueue.main.async {
                    self.isSelecting = false
                    if let picture { self.show(picture, near: NSEvent.mouseLocation) }  // Otherwise Escape was pressed.
                }
            }
        }
    }

    static func makePrivate(_ folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }

    private static let failed = Feedback(title: "Couldn't take the screenshot", details: ["Try again in a moment."], isFailure: true)

    private static func selectWithMacOS(_ file: URL, _ done: @escaping () -> Void) {
        let tool = Process()
        tool.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        tool.arguments = ["-i", "-x", "-t", "png", file.path]  // Selecting, without a sound.
        (tool.standardOutput, tool.standardError) = (FileHandle.nullDevice, FileHandle.nullDevice)
        tool.terminationHandler = { _ in done() }
        do { try tool.run() } catch { done() }
    }

    // MARK: What to do with it

    func show(_ picture: Data, near place: NSPoint) {
        discard()
        guard let panel = ScreenshotPanel(picture, name: Self.name(now())) else { return onMessage(Self.failed, "exclamationmark.triangle.fill", place) }
        self.panel = panel
        panel.onCopyText = { [weak self] in self?.copyText() }
        panel.onSave = { [weak self] in self?.save() }
        panel.onClose = { [weak self] in self?.discard() }
        panel.show(near: place)
        panel.fadeIn()
    }

    static func name(_ date: Date) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "'Screenshot' yyyy-MM-dd 'at' HH.mm.ss"
        return format.string(from: date)
    }

    private func discard() {
        guard let panel else { return }
        self.panel = nil
        panel.forget()
        onDone()
    }

    private func copyText() {
        guard let panel, !panel.isReading, let image = panel.image() else { return }
        panel.isReading = true
        panel.say("Reading the text…")
        DispatchQueue.global(qos: .userInitiated).async { [read] in
            let found = Result { try read(image) { waits in DispatchQueue.main.async { if panel.isReading { panel.say(waits ? TextReader.patience : "Reading the text…") } } } }
            DispatchQueue.main.async { [weak self] in
                panel.isReading = false
                guard let self, self.panel === panel else { return }  // Closed meanwhile: then nothing is copied.
                switch found.map({ TextLayout.pieces($0).dropLast().joined() }) {
                case .success(let text) where !text.isEmpty:
                    self.clipboard.clearContents()
                    self.clipboard.setString(text, forType: .string)
                    let place = panel.middle
                    self.discard()
                    self.onMessage(Feedback(title: "Copied the text"), "checkmark.circle.fill", place)
                case .success: panel.say("No text was found in it.")
                case .failure: panel.say("The text couldn't be read. Try again in a minute.")
                }
            }
        }
    }

    private func save() {
        guard let panel, let picture = panel.picture else { return }
        let name = panel.name, chosen = settings.saveFolder, place = panel.middle
        let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
        onSave({ [weak self] job in
            job.destination = chosen
            let saved = Result { try job.save(picture, in: desktop, name: name, type: "png") }
            // It stays open if it couldn't be saved, so that nothing is lost.
            DispatchQueue.main.async { if case .success = saved, let self, self.panel === panel { self.discard() } }
            switch saved {
            case .success(let file):
                return (Feedback(title: "Saved the screenshot", details: ["In “\(file.deletingLastPathComponent().lastPathComponent)”."]), UndoRecord(job.saved))
            case .failure(let error):
                return (Feedback(title: "Couldn't save the screenshot", details: [(error as? ConversionError)?.message ?? error.localizedDescription], isFailure: true), nil)
            }
        }, place)
    }
}

/// The picture with its buttons. Stays until something was done with it or it is closed.
final class ScreenshotPanel: FloatingPanel {
    var onCopyText = {}, onSave = {}, onClose = {}
    let name: String
    private(set) var picture: Data?
    var isReading = false { didSet { textButton.isEnabled = !isReading } }
    var middle: NSPoint { NSPoint(x: frame.midX, y: frame.midY) }

    let view: ScreenshotPicture
    private(set) var textButton: NSButton!, saveButton: NSButton!, closeButton: NSButton!
    private let words = NSTextField(wrappingLabelWithString: ScreenshotPanel.hint)
    private static let hint = "Drag the picture into any app or folder."
    static let largest = NSSize(width: 260, height: 170)

    /// Nil if it isn't a picture.
    init?(_ picture: Data, name: String) {
        // Only a small copy is drawn.
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 2 * Self.largest.width] as CFDictionary
        guard let source = CGImageSourceCreateWithData(picture as CFData, nil), let small = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
        (self.picture, self.name) = (picture, name)
        view = ScreenshotPicture(NSImage(cgImage: small, size: NSSize(width: small.width, height: small.height)))
        super.init(size: NSSize(width: 100, height: 100))
        view.onDrag = { [weak self] in self?.dragOut($0) }
        textButton = PanelButton("Copy Text", .main, target: self, action: #selector(textPressed))
        saveButton = PanelButton("Save", target: self, action: #selector(savePressed))
        closeButton = PanelButton(symbol: "xmark", "Close without saving", target: self, action: #selector(closePressed))
        closeButton.toolTip = "Close without saving"
        words.font = .systemFont(ofSize: 12)
        words.alignment = .center
        words.isSelectable = false
        words.preferredMaxLayoutWidth = Self.largest.width
        words.widthAnchor.constraint(equalToConstant: Self.largest.width).isActive = true
        for button in [textButton!, saveButton!, closeButton!] {
            button.translatesAutoresizingMaskIntoConstraints = false
            button.widthAnchor.constraint(equalToConstant: button.intrinsicContentSize.width).isActive = true
            button.heightAnchor.constraint(equalToConstant: button.intrinsicContentSize.height).isActive = true
        }
        let row = NSStackView(views: [textButton, saveButton, closeButton])
        row.spacing = 6
        let all = NSStackView(views: [view, words, row]), background = WashView()
        all.orientation = .vertical
        all.spacing = 10
        all.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(all)
        NSLayoutConstraint.activate([
            all.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 16), all.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -16),
            all.topAnchor.constraint(equalTo: background.topAnchor, constant: 16), all.bottomAnchor.constraint(equalTo: background.bottomAnchor, constant: -14),
        ])
        background.setFrameSize(background.fittingSize)
        content = background
        contentView = GlassBackground.wrap(background, cornerRadius: WashView.radius)
        setContentSize(background.frame.size)
        ending = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { [weak self] _ in self?.removeFile() }
    }

    private var content: NSView!
    private var ending: NSObjectProtocol?

    @objc private func textPressed() { onCopyText() }
    @objc private func savePressed() { onSave() }
    @objc private func closePressed() { onClose() }

    /// Longer words make it taller, upwards.
    func say(_ text: String) {
        words.stringValue = text
        content.layoutSubtreeIfNeeded()
        setContentSize(content.fittingSize)
        if let app = NSApp { NSAccessibility.post(element: app, notification: .announcementRequested, userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.medium.rawValue]) }
    }

    func image() -> CGImage? { picture.flatMap { CGImageSourceCreateWithData($0 as CFData, nil) }.flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) } }

    /// Closes it and lets go of the picture. A file that was just dropped somewhere stays a little longer: the other app may still be reading it.
    func forget() {
        orderOut(nil)
        contentView = nil
        picture?.wipe()
        picture = nil
        view.image = NSImage()
        if !isDropped { removeFile() }
    }

    deinit { if let ending { NotificationCenter.default.removeObserver(ending) } }

    // MARK: Dragging it out

    /// How long another app has to read the file.
    static var grace: TimeInterval = 60
    private(set) var file: URL?
    private var isDropped = false

    /// Most apps want a file, so there is one from here until the drop. Nil if it can't be made.
    func makeFile() -> URL? {
        guard file == nil, let picture else { return file }
        let folder = TemporaryFolder.new(), new = folder.appendingPathComponent("\(name).png")
        do {
            try Screenshots.makePrivate(folder)
            try picture.write(to: new)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            return nil
        }
        file = new
        return new
    }

    private func removeFile() {
        if let file { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        file = nil
    }

    private func dragOut(_ event: NSEvent) {
        guard let file = makeFile() else { return say("It couldn't be dragged out. Try Save instead.") }
        view.beginDrag(file, event) { [weak self] in self?.dragEnded($0) }
    }

    func dragEnded(_ wasTaken: Bool) {
        guard wasTaken else { return removeFile() }  // Still open for another try.
        isDropped = true
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.grace) { self.removeFile() }
        onClose()
    }
}

/// The picture itself, which can be dragged.
final class ScreenshotPicture: NSView, NSDraggingSource {
    var image: NSImage { didSet { needsDisplay = true } }
    var onDrag: (NSEvent) -> Void = { _ in }
    private var onEnd: (Bool) -> Void = { _ in }
    private var pressed: NSPoint?

    init(_ image: NSImage) {
        self.image = image
        let most = ScreenshotPanel.largest, scale = min(most.width / image.size.width, most.height / image.size.height, 1)
        // Something very small or thin can still be got hold of.
        let size = NSSize(width: max(44, image.size.width * scale), height: max(44, image.size.height * scale))
        super.init(frame: NSRect(origin: .zero, size: size))
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: size.width).isActive = true
        heightAnchor.constraint(equalToConstant: size.height).isActive = true
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("The screenshot")
        toolTip = "Drag it into any app or folder"
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func draw(_ dirtyRect: NSRect) { if image.isValid, image.size.width > 0 { Look.drawPicture(image, in: bounds, alpha: 1) } }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { pressed = event.locationInWindow }
    override func mouseUp(with event: NSEvent) { pressed = nil }
    override func mouseDragged(with event: NSEvent) {
        guard let start = pressed, hypot(event.locationInWindow.x - start.x, event.locationInWindow.y - start.y) > WheelView.dragStart else { return }
        pressed = nil
        onDrag(event)
    }

    func beginDrag(_ file: URL, _ event: NSEvent, then done: @escaping (Bool) -> Void) {
        onEnd = done
        let item = NSDraggingItem(pasteboardWriter: file as NSURL)
        item.setDraggingFrame(Look.fitted(image, in: bounds), contents: image)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    /// Only ever a copy, because the file is removed afterwards.
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }
    func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { true }
    func draggingSession(_ session: NSDraggingSession, endedAt point: NSPoint, operation: NSDragOperation) {
        let use = onEnd
        onEnd = { _ in }
        use(operation != [])
    }
}
