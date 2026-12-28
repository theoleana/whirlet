import AppKit
import ConverterCore

/// "Working on…" with a bar, a few words from the converter, and buttons to stop it or to hide this message.
final class WorkingView: WashView {
    static let size = NSSize(width: 320, height: 104)

    var onStop: () -> Void = {}
    var onHide: () -> Void = {}
    let title: NSTextField
    let detail = NSTextField(labelWithString: "")
    let bar = NSProgressIndicator()
    let stop = PanelButton(title: "Cancel", target: nil, action: nil)
    let hide = PanelButton(title: "Hide", target: nil, action: nil)
    private var hasWords = false

    init(title text: String) {
        title = NSTextField(labelWithString: text)
        super.init(frame: NSRect(origin: .zero, size: Self.size))
        title.font = .systemFont(ofSize: 14, weight: .semibold)
        title.lineBreakMode = .byTruncatingTail
        title.frame = NSRect(x: 18, y: 74, width: 284, height: 19)
        bar.style = .bar
        bar.minValue = 0
        bar.maxValue = 1
        bar.isIndeterminate = true
        bar.frame = NSRect(x: 18, y: 54, width: 284, height: 16)
        bar.startAnimation(nil)
        detail.font = .systemFont(ofSize: 11)
        detail.textColor = .labelColor
        detail.maximumNumberOfLines = 2
        detail.lineBreakMode = .byWordWrapping
        detail.cell?.truncatesLastVisibleLine = true
        detail.frame = NSRect(x: 18, y: 14, width: 142, height: 30)
        for (button, x) in [(hide, 162.0), (stop, 230.0)] {
            button.controlSize = .regular
            button.bezelStyle = .rounded
            button.target = self
            button.frame = NSRect(x: x, y: 12, width: x == 162 ? 64 : 78, height: 30)
        }
        stop.action = #selector(stopPressed)
        hide.action = #selector(hidePressed)
        [title, bar, detail, hide, stop].forEach(addSubview)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func show(_ progress: JobProgress) {
        guard stop.isEnabled else { return }  // It is stopping.
        var words = progress.files > 1 ? "Working on file \(progress.file) of \(progress.files)…" : "Working on 1 file…"
        if let fraction = progress.fraction {
            words += " \(Int(fraction * 100))%"
            bar.isIndeterminate = false
            bar.doubleValue = fraction
        } else if !bar.isIndeterminate {
            bar.isIndeterminate = true
            bar.startAnimation(nil)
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
        bar.startAnimation(nil)
        onStop()
    }
}

/// Works with one click although this app is never the active one.
final class PanelButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
