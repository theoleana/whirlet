import AppKit
import ConverterCore

/// The menu behind the icon. Built afresh each time it opens, so it always tells the truth.
final class StatusMenu: NSMenu, NSMenuDelegate {
    struct Contents {
        var saveFolder: String?
        var summary: [String]
        /// What Undo would take back, such as "photo.pdf".
        var undo: String?
        var isWorking = false
    }

    var contents: () -> Contents = { Contents(summary: []) }
    var onUndo = {}, onSettings = {}, onShowRunning = {}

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
        undo.toolTip = now.isWorking ? "Available when nothing is being converted." : now.undo == nil ? "Nothing to undo." : "Moves what the last drop made to the Trash. Your originals stay."
        add("Show Running Conversions", #selector(showChosen), "", enabled: now.isWorking)
        addItem(.separator())
        let help = ["How to convert files", "1. Start dragging one or more files", "2. Hold \(Build.key) to open the wheel", "3. Drop on what you want",
                    now.saveFolder.map { "Results go in the folder “\(Self.short($0))”." } ?? "Results appear next to the originals.", "",
                    "The wheel shows what fits your files.", "With many choices, point at a group to open it.", ""]
        for line in help + now.summary + ["Merging follows the order of the file names."] {
            if line.isEmpty { addItem(.separator()) } else { addItem(withTitle: line, action: nil, keyEquivalent: "").isEnabled = false }
        }
        addItem(.separator())
        add("Settings…", #selector(settingsChosen), ",")
        addItem(withTitle: "Quit \(Build.name)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }

    @discardableResult private func add(_ title: String, _ action: Selector, _ key: String, enabled: Bool = true) -> NSMenuItem {
        let item = addItem(withTitle: title, action: action, keyEquivalent: key)
        item.target = self
        item.isEnabled = enabled
        return item
    }

    /// Long names would make the menu very wide.
    private static func short(_ name: String) -> String { name.count <= 44 ? name : "\(name.prefix(22))…\(name.suffix(20))" }

    @objc private func undoChosen() { onUndo() }
    @objc private func showChosen() { onShowRunning() }
    @objc private func settingsChosen() { onSettings() }
}
