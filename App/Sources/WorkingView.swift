import AppKit
import ConverterCore

/// "Working on…" with a ring, a few words from the converter, and buttons to stop it or to hide this message.
final class WorkingView: WashView {
    static let size = NSSize(width: 380, height: 108)

    var onStop: () -> Void = {}
    var onHide: () -> Void = {}
    let title: NSTextField
    let detail = NSTextField(labelWithString: "")
    let bar = ProgressRing(frame: NSRect(x: 18, y: 20, width: 68, height: 68))
    let stop = PanelButton("Cancel")
    let hide = PanelButton("Hide")
    private var hasWords = false

    init(title text: String) {
        title = NSTextField(labelWithString: text)
        super.init(frame: NSRect(origin: .zero, size: Self.size))
        title.font = .systemFont(ofSize: 14, weight: .semibold)
        title.lineBreakMode = .byTruncatingTail
        title.frame = NSRect(x: 102, y: 76, width: 262, height: 19)
        detail.font = .systemFont(ofSize: 11)
        detail.textColor = .labelColor
        detail.maximumNumberOfLines = 2
        detail.lineBreakMode = .byWordWrapping
        detail.cell?.truncatesLastVisibleLine = true
        detail.frame = NSRect(x: 102, y: 45, width: 262, height: 30)
        for (button, x) in [(hide, 206.0), (stop, 288.0)] {
            button.target = self
            button.frame = NSRect(x: x, y: 11, width: 76, height: 30)
        }
        stop.action = #selector(stopPressed)
        hide.action = #selector(hidePressed)
        [title, bar, detail, hide, stop].forEach(addSubview)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func show(_ progress: JobProgress) {
        guard stop.isEnabled else { return }  // It is stopping.
        let words = progress.files > 1 ? "Working on file \(progress.file) of \(progress.files)…" : "Working on 1 file…"
        if let fraction = progress.fraction {
            bar.isIndeterminate = false
            bar.doubleValue = fraction
        } else {
            bar.isIndeterminate = true
        }
        title.stringValue = words
        if let text = progress.text {
            detail.stringValue = text
            hasWords = true
        }
    }

    func becomePatient() {
        if !hasWords, stop.isEnabled { detail.stringValue = "Still working. This can take a minute or more." }
    }

    @objc private func hidePressed() { onHide() }

    @objc private func stopPressed() {
        stop.isEnabled = false
        title.stringValue = "Stopping…"
        detail.stringValue = ""
        bar.isIndeterminate = true
        onStop()
    }
}

/// Works with one click although this app is never the active one.
final class PanelButton: LookButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
