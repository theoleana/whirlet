import AppKit
import ConverterCore

/// "Convert with Whirlet…" for the files selected in Finder: by right-clicking, or with a keyboard shortcut. It is a macOS Service,
/// declared in Info.plist. macOS starts the app if needed and hands over the files, so nothing runs while it waits, and no
/// permission is needed. (Asking Finder what is selected would need one, and again after every update.)
final class FinderService: NSObject {
    /// Empty if nothing was selected.
    var onFiles: ([URL]) -> Void = { _ in }

    /// The name is in Info.plist.
    @objc func convertFiles(_ pasteboard: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        let files = WheelView.files(on: pasteboard)
        // Finder waits until this returns.
        DispatchQueue.main.async { [onFiles] in onFiles(files) }
    }
}

/// The keyboard shortcut of the Service. Only macOS can change it, in System Settings; this reads what is set there.
enum FinderShortcut {
    /// Such as "⌃⌘W"; nil if it was switched off.
    static var current: String? {
        guard let service = (Bundle.main.object(forInfoDictionaryKey: "NSServices") as? [[String: Any]])?.first else { return nil }
        let all = CFPreferencesCopyAppValue("NSServicesStatus" as CFString, "pbs" as CFString) as? [String: Any] ?? [:]
        return words(service, status: all["\(Bundle.main.bundleIdentifier ?? "") - \(title(service)) - \(service["NSMessage"] as? String ?? "")"] as? [String: Any])
    }

    private static func title(_ service: [String: Any]) -> String { (service["NSMenuItem"] as? [String: String])?["default"] ?? "" }

    /// `status` is what System Settings stored about the Service, if anything was changed.
    static func words(_ service: [String: Any], status: [String: Any]?) -> String? {
        let modes = status?["presentation_modes"] as? [String: Any]
        if [status?["enabled_services_menu"], modes?["ServicesMenu"]].contains(where: { ($0 as? NSNumber)?.boolValue == false }) { return nil }
        return symbols(status?["key_equivalent"] as? String ?? (service["NSKeyEquivalent"] as? [String: String])?["default"] ?? "")
    }

    /// "^@w", as macOS writes it, is Control-Command-W. Some keys have names, such as "~Space".
    static func symbols(_ keys: String) -> String? {
        let marks: [(Character, String)] = [("^", "⌃"), ("~", "⌥"), ("$", "⇧"), ("@", "⌘")]
        let held = keys.dropLast().prefix { mark in marks.contains { $0.0 == mark } }, key = keys.dropFirst(held.count)
        guard !key.isEmpty else { return nil }
        let isShifted = held.contains("$") || (key.count == 1 && key != key.lowercased())
        return marks.filter { held.contains($0.0) || ($0.0 == "$" && isShifted) }.map(\.1).joined() + (key == " " ? "Space" : key.count == 1 ? key.uppercased() : String(key))
    }

    static func openSystemSettings() {
        if let pane = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension?Shortcuts") { NSWorkspace.shared.open(pane) }
    }
}
