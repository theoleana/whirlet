import AppKit
import ConverterCore

/// Opens a folder in Finder with only that window in front, and where the pointer is.
///
/// Placing the window needs macOS's permission to control Finder, which it asks for the first time. Without it, the folder
/// opens where Finder puts it.
enum FolderWindow {
    /// `failed` is called on the main thread if the folder can't be opened.
    static func open(_ folder: URL, at pointer: NSPoint, failed: @escaping () -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            var isFolder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isFolder), isFolder.boolValue else { return DispatchQueue.main.async(execute: failed) }
            let isAllowed = mayControlFinder()  // Waits while macOS asks.
            DispatchQueue.main.async {
                if isAllowed, place(folder, at: pointer) { bringForward(NSRunningApplication.runningApplications(withBundleIdentifier: finder).first) } else { openAnywhere(folder, failed: failed) }
            }
        }
    }

    private static let finder = "com.apple.finder"

    private static func mayControlFinder() -> Bool {
        let target = NSAppleEventDescriptor(bundleIdentifier: finder)
        return AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, true) == noErr
    }

    /// If the system brought Finder forward, all of its windows would come along. This way it is only the one used last.
    private static func bringForward(_ app: NSRunningApplication?) { app?.activate(options: []) }

    private static func openAnywhere(_ folder: URL, failed: @escaping () -> Void) {
        let quietly = NSWorkspace.OpenConfiguration()
        quietly.activates = false
        NSWorkspace.shared.open(folder, configuration: quietly) { app, error in
            // A moment for Finder to show the window.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { if error == nil { bringForward(app) } else { failed() } }
        }
    }

    /// False if Finder didn't do it.
    static func place(_ folder: URL, at pointer: NSPoint) -> Bool {
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(pointer, $0.frame, false) }) ?? NSScreen.main, let main = NSScreen.screens.first else { return false }
        guard let answer = run(find(folder)), answer.numberOfItems == 3 else { return false }
        let id = answer.atIndex(1)?.int32Value ?? 0, size = NSSize(width: Int(answer.atIndex(2)?.int32Value ?? 0), height: Int(answer.atIndex(3)?.int32Value ?? 0))
        let edges = bounds(size, at: pointer, inside: screen.visibleFrame, top: main.frame.maxY)
        return run("tell application \"Finder\"\nset bounds of Finder window id \(id) to {\(edges.map(String.init).joined(separator: ", "))}\nset index of Finder window id \(id) to 1\nend tell") != nil
    }

    /// Left, top, right and bottom as Finder counts them: from the top left corner of the main screen, downwards.
    /// The pointer ends up in the middle of the window, unless that would push a part of it off the screen.
    static func bounds(_ size: NSSize, at pointer: NSPoint, inside area: NSRect, top: CGFloat) -> [Int] {
        let fitting = NSSize(width: min(size.width, area.width), height: min(size.height, area.height))
        let frame = WheelGeometry.frame(size: fitting, near: pointer, inside: area)
        return [frame.minX, top - frame.maxY, frame.maxX, top - frame.minY].map { Int($0.rounded()) }
    }

    /// Uses the window that already shows this folder, or makes one.
    private static func find(_ folder: URL) -> String {
        """
        set wanted to POSIX file \(quoted(folder.path)) as alias
        tell application "Finder"
            set found to missing value
            repeat with one in (get every Finder window)
                try
                    if (target of one as alias) is wanted then
                        set found to id of one
                        exit repeat
                    end if
                end try
            end repeat
            if found is missing value then set found to id of (make new Finder window to wanted)
            if collapsed of Finder window id found then set collapsed of Finder window id found to false
            set {l, t, r, b} to bounds of Finder window id found
            return {found, r - l, b - t}
        end tell
        """
    }

    static func quoted(_ text: String) -> String { "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\"" }

    private static func run(_ script: String) -> NSAppleEventDescriptor? {
        var problem: NSDictionary?
        // Finder normally answers at once. If it is stuck, don't wait for long.
        let answer = NSAppleScript(source: "with timeout of 3 seconds\n\(script)\nend timeout")?.executeAndReturnError(&problem)
        return problem == nil ? answer : nil
    }
}
