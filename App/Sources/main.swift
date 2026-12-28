import AppKit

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
