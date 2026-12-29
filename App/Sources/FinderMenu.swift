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

/// Asks macOS to read the Service again, once for each new version. Without this, macOS can keep the entry of the version before.
enum ServiceRefresh {
    static let key = "servicesRefreshedForVersion"

    static func afterUpdate(to version: String?, settings: UserDefaults, refresh: () -> Void = NSUpdateDynamicServices) {
        guard let version, settings.string(forKey: key) != version else { return }
        settings.set(version, forKey: key)
        refresh()
    }
}

/// The keyboard shortcut of the Service. Only macOS can change it, in System Settings; this reads what is set there.
enum FinderShortcut {
    /// Such as "⌃⌘W"; nil if it was switched off, or if macOS doesn't know it (see `isMissing`).
    static var current: String? {
        guard var service = declared else { return nil }
        if isMissing { service["NSKeyEquivalent"] = nil }  // One that was set in System Settings works all the same.
        let all = CFPreferencesCopyAppValue("NSServicesStatus" as CFString, "pbs" as CFString) as? [String: Any] ?? [:]
        return words(service, status: all["\(Bundle.main.bundleIdentifier ?? "") - \(title(service)) - \(service["NSMessage"] as? String ?? "")"] as? [String: Any])
    }

    private static var declared: [String: Any]? { (Bundle.main.object(forInfoDictionaryKey: "NSServices") as? [[String: Any]])?.first }

    /// When an app is updated in place, macOS can keep its old entry for it. Whirlet 1.4 had no shortcut, so 1.5's never worked after that update.
    static var isMissing: Bool {
        guard let declared, let file = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?.appendingPathComponent("com.apple.nsservicescache.plist"),
              let list = (try? Data(contentsOf: file)).flatMap({ try? PropertyListSerialization.propertyList(from: $0, format: nil) }) as? [String: Any] else { return false }
        return isMissing(declared, in: list, app: Bundle.main.bundlePath)
    }

    /// `list` is macOS's own list of Services. If it looks different one day, nothing is claimed to be missing.
    static func isMissing(_ service: [String: Any], in list: [String: Any], app: String) -> Bool {
        func key(_ service: [String: Any]) -> String { (service["NSKeyEquivalent"] as? [String: String])?["default"] ?? "" }
        guard let entry = (list["ServicesCache"] as? [String: Any])?[app] as? [String: Any], let known = entry["service_dicts"] as? [[String: Any]],
              let same = known.first(where: { $0["NSMessage"] as? String == service["NSMessage"] as? String }) else { return false }
        return key(same) != key(service)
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
