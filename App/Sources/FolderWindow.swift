import AppKit
import ConverterCore

/// Opens a folder in Finder with only that window in front, and where the pointer is.
///
/// Placing the window needs macOS's permission to control Finder, which it asks for the first time. Without it, the folder
/// opens where Finder puts it.
enum FolderWindow {
    /// Everything that waits for Finder happens here, so the closing wheel never stutters.
    private static let queue = DispatchQueue(label: "folder window", qos: .userInteractive)

    /// `failed` is called on the main thread if the folder can't be opened.
    static func open(_ folder: URL, at pointer: NSPoint, failed: @escaping () -> Void) {
        let place = Place(folder, at: pointer)
        queue.async {
            var isFolder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isFolder), isFolder.boolValue else { return DispatchQueue.main.async(execute: failed) }
            // Waits while macOS asks for the permission.
            let isPlaced = place.map { mayControlFinder() && show($0) } ?? false
            if !isPlaced { DispatchQueue.main.async { openAnywhere(folder, failed: failed) } }
        }
    }

    private static let finder = "com.apple.finder"

    private static func mayControlFinder(asking: Bool = true) -> Bool {
        AEDeterminePermissionToAutomateTarget(NSAppleEventDescriptor(bundleIdentifier: finder).aeDesc, typeWildCard, typeWildCard, asking) == noErr
    }

    /// If the system brought Finder forward, all of its windows would come along. This way it is only the one used last.
    private static func bringForward(_ app: NSRunningApplication?) { app?.activate(options: []) }
    private static func bringForward() {
        DispatchQueue.main.async { bringForward(NSRunningApplication.runningApplications(withBundleIdentifier: finder).first) }
    }

    private static func openAnywhere(_ folder: URL, failed: @escaping () -> Void) {
        let quietly = NSWorkspace.OpenConfiguration()
        quietly.activates = false
        NSWorkspace.shared.open(folder, configuration: quietly) { app, error in
            // A moment for Finder to show the window.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { if error == nil { bringForward(app) } else { failed() } }
        }
    }

    // MARK: Where it goes

    struct Place {
        let folder: URL, pointer: NSPoint, area: NSRect, top: CGFloat, size: NSSize

        /// On the main thread. Nil without a screen.
        init?(_ folder: URL, at pointer: NSPoint) {
            guard let screen = NSScreen.screens.first(where: { NSMouseInRect(pointer, $0.frame, false) }) ?? NSScreen.main, let main = NSScreen.screens.first else { return nil }
            (self.folder, self.pointer, area, top, size) = (folder, pointer, screen.visibleFrame, main.frame.maxY, FolderWindow.usualSize())
        }
    }

    /// As big as the Finder window in use, like a new window that Finder opens itself. Asks the system and not Finder, which is much quicker.
    private static func usualSize() -> NSSize {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let owner = NSRunningApplication.runningApplications(withBundleIdentifier: finder).first?.processIdentifier
        let sizes = windows.filter { $0[kCGWindowOwnerPID as String] as? pid_t == owner && $0[kCGWindowLayer as String] as? Int == 0 }
            .compactMap { ($0[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0)?.size } }
        return sizes.first { $0.width >= 500 && $0.height >= 300 } ?? NSSize(width: 920, height: 464)  // Not an Info window.
    }

    /// Left, top, right and bottom as Finder counts them: from the top left corner of the main screen, downwards.
    /// The pointer ends up in the middle of the window, unless that would push a part of it off the screen.
    static func bounds(_ size: NSSize, at pointer: NSPoint, inside area: NSRect, top: CGFloat) -> [Int] {
        let fitting = NSSize(width: min(size.width, area.width), height: min(size.height, area.height))
        let frame = WheelGeometry.frame(size: fitting, near: pointer, inside: area)
        return [frame.minX, top - frame.maxY, frame.maxX, top - frame.minY].map { Int($0.rounded()) }
    }

    // MARK: Asking Finder

    /// The folders that Finder shows already, with the numbers of their windows. Only used on `queue`.
    private static var known: [String: Int32]?

    /// Looks while the wheel is open, which saves that time after the click. Never makes macOS ask.
    static func prepare() { queue.async { known = mayControlFinder(asking: false) ? openFolders() : nil } }

    private static func openFolders() -> [String: Int32] {
        guard let folders = get("pURL", of: property("fvtg", of: everyWindow)), let ids = get("ID  ", of: everyWindow), folders.numberOfItems == ids.numberOfItems, ids.numberOfItems > 0 else { return [:] }
        let all = (1...ids.numberOfItems).compactMap { index in shown(folders.atIndex(index)).flatMap { path in ids.atIndex(index).map { (path, $0.int32Value) } } }
        return Dictionary(all, uniquingKeysWith: { first, _ in first })
    }

    /// Puts the window in place and brings it forward. False if Finder didn't do it.
    static func show(_ place: Place) -> Bool {
        let path = place.folder.resolvingSymlinksInPath().path, open = known ?? openFolders()
        known = nil
        if let id = open[path], move(specifier("brow", form: "ID  ", NSAppleEventDescriptor(int32: id), of: .null()), place) { return true }
        // Finder can't be told where to put a new window, only where to move it. Both requests are sent at once, without waiting for
        // an answer in between: Finder then does both before it draws anything, so the window is never seen anywhere else.
        guard send("crel", [("kocl", NSAppleEventDescriptor(typeCode: code("brow"))), ("to  ", NSAppleEventDescriptor(fileURL: place.folder))], isWaiting: false) != nil else { return false }
        // A new window is the front one of Finder's. By number and not by name, because other folders can have the same name.
        let newest = specifier("brow", form: "indx", NSAppleEventDescriptor(int32: 1), of: .null())
        let isMoved = set("pbnd", of: newest, to: list(bounds(place.size, at: place.pointer, inside: place.area, top: place.top)))
        if isMoved { bringForward() }  // Before making sure, which takes Finder a moment.
        if isMoved, shown(get("pURL", of: property("fvtg", of: newest))) == path { return true }
        return openFolders()[path].map { move(specifier("brow", form: "ID  ", NSAppleEventDescriptor(int32: $0), of: .null()), place) } ?? false
    }

    /// Keeps the size of a window that was open already.
    private static func move(_ window: NSAppleEventDescriptor, _ place: Place) -> Bool {
        guard let now = get("pbnd", of: window), let edges = rectangle(now), edges.count == 4 else { return false }
        let size = NSSize(width: edges[2] - edges[0], height: edges[3] - edges[1])
        guard set("pbnd", of: window, to: list(bounds(size, at: place.pointer, inside: place.area, top: place.top))), set("pidx", of: window, to: NSAppleEventDescriptor(int32: 1)) else { return false }
        bringForward()
        return true
    }

    /// The path of a folder that a window shows.
    private static func shown(_ address: NSAppleEventDescriptor?) -> String? {
        guard let text = address?.stringValue, let url = URL(string: text) else { return nil }
        return url.resolvingSymlinksInPath().path
    }

    private static func code(_ text: String) -> FourCharCode { text.utf8.reduce(0) { $0 << 8 | FourCharCode($1) } }
    private static func list(_ numbers: [Int]) -> NSAppleEventDescriptor {
        let list = NSAppleEventDescriptor.list()
        for (index, number) in numbers.enumerated() { list.insert(NSAppleEventDescriptor(int32: Int32(number)), at: index + 1) }
        return list
    }

    /// Left, top, right, bottom, from a list or the old type for rectangles, which starts with the top.
    private static func rectangle(_ answer: NSAppleEventDescriptor) -> [Int]? {
        if answer.descriptorType == code("qdrt"), answer.data.count == 8 {
            let edges = answer.data.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }.map { Int($0) }
            return [edges[1], edges[0], edges[3], edges[2]]
        }
        return answer.numberOfItems == 4 ? (1...4).compactMap { answer.atIndex($0).map { Int($0.int32Value) } } : nil
    }

    private static func specifier(_ want: String, form: String, _ which: NSAppleEventDescriptor, of container: NSAppleEventDescriptor) -> NSAppleEventDescriptor {
        let record = NSAppleEventDescriptor.record()
        for (key, value) in [("want", NSAppleEventDescriptor(typeCode: code(want))), ("form", NSAppleEventDescriptor(enumCode: code(form))), ("seld", which), ("from", container)] { record.setDescriptor(value, forKeyword: code(key)) }
        return record.coerce(toDescriptorType: code("obj ")) ?? record
    }
    private static func property(_ name: String, of item: NSAppleEventDescriptor) -> NSAppleEventDescriptor { specifier("prop", form: "prop", NSAppleEventDescriptor(typeCode: code(name)), of: item) }
    private static var everyWindow: NSAppleEventDescriptor {
        var all = code("all ")
        return specifier("brow", form: "indx", NSAppleEventDescriptor(descriptorType: code("abso"), bytes: &all, length: 4) ?? .null(), of: .null())
    }

    private static func get(_ name: String, of item: NSAppleEventDescriptor) -> NSAppleEventDescriptor? { send("getd", [("----", property(name, of: item))])?.paramDescriptor(forKeyword: code("----")) }
    private static func set(_ name: String, of item: NSAppleEventDescriptor, to value: NSAppleEventDescriptor) -> Bool { send("setd", [("----", property(name, of: item)), ("data", value)]) != nil }

    /// Nil if Finder refuses or is stuck.
    private static func send(_ what: String, _ parameters: [(String, NSAppleEventDescriptor)], isWaiting: Bool = true) -> NSAppleEventDescriptor? {
        let event = NSAppleEventDescriptor(eventClass: code("core"), eventID: code(what), targetDescriptor: NSAppleEventDescriptor(bundleIdentifier: finder), returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        for (key, value) in parameters { event.setParam(value, forKeyword: code(key)) }
        guard let reply = try? event.sendEvent(options: [isWaiting ? .waitForReply : .noReply, .neverInteract], timeout: 3), (reply.paramDescriptor(forKeyword: code("errn"))?.int32Value ?? 0) == 0 else { return nil }
        return reply
    }
}
