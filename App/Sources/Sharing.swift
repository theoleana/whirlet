import AppKit
import ConverterCore

/// macOS's own list of ways to share: AirDrop, Mail, Messages and whatever else is installed. This app only hands over the files, where
/// they are and without copies. macOS then asks where they should go, and nothing leaves the Mac before the person confirms it there.
protocol ShareSheet: AnyObject {
    /// Calls back once, when the list closes: true if a way to share was chosen, which then has a window of its own.
    func show(_ files: [URL], from view: NSView, then done: @escaping (Bool) -> Void)
}

final class SystemShareSheet: NSObject, ShareSheet, NSSharingServicePickerDelegate, NSSharingServiceDelegate {
    private var picker: NSSharingServicePicker?
    private var service: NSSharingService?
    private var done: ((Bool) -> Void)?

    func show(_ files: [URL], from view: NSView, then done: @escaping (Bool) -> Void) {
        finish(false)
        self.done = done
        let picker = NSSharingServicePicker(items: files)
        picker.delegate = self
        self.picker = picker
        picker.show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
    }

    private func finish(_ isChosen: Bool) {
        let use = done
        (done, picker) = (nil, nil)
        use?(isChosen)
    }

    func sharingServicePicker(_ picker: NSSharingServicePicker, didChoose service: NSSharingService?) {
        guard picker === self.picker else { return }
        guard let service else { return finish(false) }
        self.service = service  // Kept until it reports back.
        NSApp.activate(ignoringOtherApps: true)  // Its window belongs in front.
        finish(true)
    }

    func sharingServicePicker(_ picker: NSSharingServicePicker, delegateFor service: NSSharingService) -> NSSharingServiceDelegate? { self }
    func sharingService(_ service: NSSharingService, didShareItems items: [Any]) { self.service = nil }
    func sharingService(_ service: NSSharingService, didFailToShareItems items: [Any], error: Error) { self.service = nil }  // Also when cancelled. macOS says what went wrong.
}

/// What a message offers to share.
struct ShareOffer {
    let files: [URL]
    /// The result was made to be passed on: the button has words, and the message waits longer.
    var isSuggested = false
    let sheet: ShareSheet

    /// Those that are still there: a result may have been moved or undone meanwhile.
    var present: [URL] { files.filter { FileManager.default.fileExists(atPath: $0.path) } }

    /// "photo.jpg" or "3 items".
    static func name(_ files: [URL]) -> String { files.count == 1 ? files[0].lastPathComponent : "\(files.count) items" }
}
