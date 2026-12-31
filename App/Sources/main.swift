import AppKit
import TextReading

// The helper that reads text for the app is this same program. macOS then needs to prepare its models only once for both.
TextReader.serveIfAsked()

// For checks after a release: what macOS says about opening at login, and which build this is. Changes nothing.
if CommandLine.arguments.contains("--status") {
    print("build \(Build.commit), opens at login: \(LoginItem(defaults: .standard).state)")
    exit(0)
}
let app = NSApplication.shared
// Two copies would both answer the same drag. The one that is already running stays.
if let id = Bundle.main.bundleIdentifier,
   let other = NSRunningApplication.runningApplications(withBundleIdentifier: id).first(where: { $0.processIdentifier != getpid() && !$0.isTerminated }) {
    print("Already running (\(other.processIdentifier)).")
    exit(0)
}
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
