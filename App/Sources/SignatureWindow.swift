import AppKit
import ConverterCore

/// Asks for a signature, drawn or from a photo, and where on the pages it goes.
final class SignatureWindow: MarkWindow {
    let pad = SignaturePad()
    let remember = NSButton(checkboxWithTitle: "Remember my signature on this Mac", target: nil, action: nil)
    let replace = NSButton(title: "Replace…", target: nil, action: nil)
    let forget = NSButton(title: "Delete Saved Signature", target: nil, action: nil)
    private(set) var picture: Data?
    private let store: SignatureStore
    /// The remembered one, so that the disk isn't read again and again.
    private var saved: Data?
    private var tools = NSStackView()
    private let help = MarkWindow.words("")

    init(_ request: InputRequest, _ question: SignatureQuestion, store: SignatureStore, finish: @escaping (AnyObject, InputAnswer?) -> Void) {
        self.store = store
        super.init(request, file: question.file, finish: finish)
        canvas.markName = "Signature"
        pad.onPicture = { [weak self] in self?.use($0) }
        saved = store.picture
        if let saved { use(saved) } else { showPad(true) }
    }

    override var rowsAbove: [NSView] {
        for (button, action) in [(replace, #selector(replaceChosen)), (forget, #selector(forgetChosen))] {
            button.target = self
            button.action = action
        }
        tools = NSStackView(views: [group([.add, .remove]), replace, Self.space(), group([.undo, .redo]), group([.smaller, .larger])])
        tools.spacing = 12
        return [help, pad, tools]
    }

    override var rowsBelow: [NSView] { [NSStackView(views: [remember, Self.space(), forget])] }

    override var answer: InputAnswer? {
        guard let picture, pad.isHidden, !canvas.list.marks.isEmpty else { return nil }
        return .signature(Signature(picture: picture, places: canvas.list.areas))
    }

    override var summary: String {
        let count = canvas.list.marks.count
        return picture == nil ? "" : count == 0 ? "Not placed yet" : count == 1 ? "1 signature" : "\(count) signatures"
    }

    override func isAvailable(_ command: Command) -> Bool { command == .add ? picture != nil && pad.isHidden && super.isAvailable(command) : super.isAvailable(command) }

    private func showPad(_ isShown: Bool) {
        pad.isHidden = !isShown
        help.stringValue = isShown ? "First, sign below or choose a photo of your signature." : "Click where the signature goes. Drag it to move it, or a corner to resize it."
        refresh()
    }

    private func use(_ picture: Data) {
        guard let image = NSImage(data: picture) else { return }
        self.picture = picture
        // Boxes made for the old picture would squash a new one, so they get its shape.
        canvas.setStamp(image)
        showPad(false)
        window.makeFirstResponder(canvas)
    }

    override func refresh() {
        super.refresh()
        forget.isHidden = saved == nil
        // Already remembered: then the button beside it is how to stop that.
        remember.isHidden = saved != nil && saved == picture
        replace.isHidden = picture == nil || !pad.isHidden
    }

    @objc private func replaceChosen() { showPad(true) }

    @objc private func forgetChosen() {
        do {
            try store.delete()
            saved = nil
            remember.state = .off
        } catch { problem.stringValue = "The saved signature couldn't be deleted." }
        refresh()
    }

    override func willFinish() -> Bool {
        guard remember.state == .on, !remember.isHidden, let picture else { return true }
        do { try store.save(picture) } catch {
            remember.state = .off
            problem.stringValue = "Your signature couldn't be remembered. Click again to go on without that."
            return false
        }
        return true
    }
}
