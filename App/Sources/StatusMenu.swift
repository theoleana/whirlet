import AppKit
import ConverterCore

/// The menu behind the icon. Built afresh each time it opens, so it always tells the truth.
final class StatusMenu: NSMenu, NSMenuDelegate {
    struct Contents {
        /// What Undo would take back, such as "photo.pdf".
        var undo: String?
        /// What it would do, in a sentence.
        var undoWords: String?
        var isWorking = false
        /// What the last drop made, if it is still there, such as "photo.pdf".
        var share: String?
        /// Opens the wheel for files selected in Finder.
        var shortcut: String?
        /// Opens the favourite folders; nil if there are none.
        var folderShortcut: String?
    }

    var contents: () -> Contents = { Contents() }
    /// Nil if this copy can't be updated.
    var onUpdate: (() -> Void)?
    var onUndo = {}, onShare = {}, onSettings = {}, onShowRunning = {}, onScreenshot = {}

    init() {
        super.init(title: "")
        autoenablesItems = false
        delegate = self
    }

    required init(coder: NSCoder) { fatalError("not used") }

    func menuNeedsUpdate(_ menu: NSMenu) { rebuild() }

    func rebuild() {
        let now = contents()
        removeAllItems()
        let undo = add(now.undo.map { "Undo: \(Self.short($0))" } ?? "Undo", #selector(undoChosen), "z", enabled: now.undo != nil && !now.isWorking)
        undo.toolTip = now.isWorking ? "Available when nothing is being converted." : now.undo == nil ? "Nothing to undo." : now.undoWords
        add("Share Last Result…", #selector(shareChosen), "", enabled: now.share != nil).toolTip = now.share.map { "Share \($0)" } ?? "Nothing to share yet."
        add("Show Running Conversions", #selector(showChosen), "", enabled: now.isWorking)
        add("Take a Screenshot…", #selector(screenshotChosen), "").toolTip = "Select part of the screen, then copy its text, save it or drag it out."
        addItem(.separator())
        addItem(withTitle: "Drag a file and hold \(Build.key)", action: nil, keyEquivalent: "").isEnabled = false
        if let shortcut = now.shortcut { addItem(withTitle: "Or select files and press \(shortcut)", action: nil, keyEquivalent: "").isEnabled = false }
        if let shortcut = now.folderShortcut { addItem(withTitle: "Press \(shortcut) for your folders", action: nil, keyEquivalent: "").isEnabled = false }
        addItem(.separator())
        add("Settings…", #selector(settingsChosen), ",")
        if onUpdate != nil { add("Check for Updates…", #selector(updateChosen), "") }
        addItem(withTitle: "Quit \(Build.name)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }

    @discardableResult private func add(_ title: String, _ action: Selector, _ key: String, enabled: Bool = true) -> NSMenuItem {
        let item = addItem(withTitle: title, action: action, keyEquivalent: key)
        item.target = self
        item.isEnabled = enabled
        return item
    }

    /// Long names would make the menu very wide.
    private static func short(_ name: String) -> String { name.count <= 28 ? name : "\(name.prefix(14))…\(name.suffix(13))" }

    @objc private func undoChosen() { onUndo() }
    @objc private func shareChosen() { onShare() }
    @objc private func showChosen() { onShowRunning() }
    @objc private func screenshotChosen() { onScreenshot() }
    @objc private func updateChosen() { onUpdate?() }
    @objc private func settingsChosen() { onSettings() }
}
