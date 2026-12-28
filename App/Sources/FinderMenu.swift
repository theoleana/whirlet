import AppKit
import ConverterCore

/// "Convert with Whirlet…" when right-clicking files in Finder: a macOS Service, declared in Info.plist. macOS starts the app if
/// needed and calls it; nothing runs while it waits. The choices are the wheel's, in an ordinary menu, so that the mouse, the
/// keyboard and VoiceOver all work.
final class FinderService: NSObject {
    var onFiles: ([URL]) -> Void = { _ in }

    /// The name is in Info.plist.
    @objc func convertFiles(_ pasteboard: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        let files = WheelView.files(on: pasteboard)
        guard !files.isEmpty else { return error.pointee = "There were no files to convert." }
        // Finder waits until this returns.
        DispatchQueue.main.async { [onFiles] in onFiles(files) }
    }
}

/// The wheel's options as a menu, with the same groups.
final class ChoiceMenu: NSMenu {
    private(set) var chosen: WheelOption?

    init(_ options: [WheelOption], favourites: Set<String>) {
        super.init(title: "")
        autoenablesItems = false
        for slice in WheelMenu(options, favourites: favourites, limit: .max).slices {
            switch slice {
            case .option(let option): addItem(item(option))
            case .group(let title, let symbol, let options):
                let group = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                group.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
                let inside = NSMenu(title: title)
                inside.autoenablesItems = false
                options.forEach { inside.addItem(item($0)) }
                group.submenu = inside
                addItem(group)
            }
        }
    }

    required init(coder: NSCoder) { fatalError("not used") }

    private func item(_ option: WheelOption) -> NSMenuItem {
        let item = NSMenuItem(title: option.title, action: #selector(choose), keyEquivalent: "")
        item.target = self
        item.representedObject = option
        item.image = NSImage(systemSymbolName: option.symbol, accessibilityDescription: nil)
        return item
    }

    @objc private func choose(_ sender: NSMenuItem) { chosen = sender.representedObject as? WheelOption }

    /// Waits until something is chosen; nil if the menu was dismissed.
    func ask(at point: NSPoint) -> WheelOption? {
        chosen = nil
        popUp(positioning: nil, at: point, in: nil)
        return chosen
    }
}
