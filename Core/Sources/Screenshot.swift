import Foundation

extension WheelOption {
    /// On the folder wheel, after the folders. It needs no file: the person selects part of the screen.
    public static let screenshot = WheelOption(id: "screenshot", title: "Screenshot", symbol: "camera.viewfinder", order: 8800, group: .folders)
}

extension AppSettings {
    /// Whether the folder wheel has Screenshot on it.
    public var offersScreenshot: Bool {
        get { strings("Screenshot").first != "off" }
        set { store([newValue ? "on" : "off"], "Screenshot") }
    }

    /// True once macOS was asked for the permission. It shows its own question only the first time.
    public var askedForScreen: Bool {
        get { strings("AskedForScreen").first == "yes" }
        set { store([newValue ? "yes" : "no"], "AskedForScreen") }
    }
}

extension InputRequest {
    /// Before macOS is asked for the permission, or again while it is still missing.
    public static func screenAccess(for app: String, wasAsked: Bool) -> InputRequest {
        let steps = "\(wasAsked ? "Turn on" : "macOS asks next. Turn on") \(app) in System Settings, under Privacy & Security, Screen & System Audio Recording. macOS may then ask to quit and reopen \(app)."
        return InputRequest(title: "Allow screenshots?",
                            hint: "macOS needs your permission before \(app) can take a picture of the screen. It takes one only when you choose Screenshot, and keeps it only if you save it.\n\n\(steps)\n\nEverything else works without this.",
                            confirm: false, button: wasAsked ? "Open System Settings" : "Continue", check: { _ in nil }, isAgreement: true)
    }
}
