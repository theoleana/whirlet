import AppKit

/// Asks Finder things and tells it what to do. macOS lets the owner decide whether Whirlet may, and asks the first time.
enum Finder {
    static let id = "com.apple.finder"

    /// With `asking`, it waits while macOS asks, so not on the main thread.
    static func mayControl(asking: Bool = true) -> Bool {
        AEDeterminePermissionToAutomateTarget(NSAppleEventDescriptor(bundleIdentifier: id).aeDesc, typeWildCard, typeWildCard, asking) == noErr
    }

    static var isInFront: Bool { NSWorkspace.shared.frontmostApplication?.bundleIdentifier == id }

    private static let questions = DispatchQueue(label: "finder selection", qos: .userInteractive)

    enum Selection: Equatable { case files([URL]), notAllowed, noAnswer }

    /// What is selected in Finder. Answers on the main thread, once, and after `limit` at the latest, unless macOS is asking for the permission.
    static func selection(asking: Bool, within limit: TimeInterval, then use: @escaping (Selection) -> Void) {
        var isAnswered = false
        func answer(_ selection: Selection) {
            guard !isAnswered else { return }
            isAnswered = true
            use(selection)
        }
        questions.async {
            guard mayControl(asking: asking) else { return DispatchQueue.main.async { answer(.notAllowed) } }
            let reply = send("getd", [("----", property("sele", of: .null())), ("rtyp", NSAppleEventDescriptor(typeCode: code("alst")))], timeout: limit)
            let found = reply.map { files($0.paramDescriptor(forKeyword: code("----"))) }
            DispatchQueue.main.async { answer(found.map(Selection.files) ?? .noAnswer) }
        }
        if !asking { DispatchQueue.main.asyncAfter(deadline: .now() + limit) { answer(.noAnswer) } }
    }

    /// From a list of files, or a single one.
    static func files(_ list: NSAppleEventDescriptor?) -> [URL] {
        guard let list else { return [] }
        let items = list.descriptorType == typeAEList ? (0..<list.numberOfItems).compactMap { list.atIndex($0 + 1) } : [list]
        return items.compactMap { $0.coerce(toDescriptorType: typeFileURL)?.data }.compactMap { URL(dataRepresentation: $0, relativeTo: nil)?.standardizedFileURL }.filter(\.isFileURL)
    }

    static func code(_ text: String) -> FourCharCode { text.utf8.reduce(0) { $0 << 8 | FourCharCode($1) } }
    static func list(_ numbers: [Int]) -> NSAppleEventDescriptor {
        let list = NSAppleEventDescriptor.list()
        for (index, number) in numbers.enumerated() { list.insert(NSAppleEventDescriptor(int32: Int32(number)), at: index + 1) }
        return list
    }

    /// Left, top, right, bottom, from a list or the old type for rectangles, which starts with the top.
    static func rectangle(_ answer: NSAppleEventDescriptor) -> [Int]? {
        if answer.descriptorType == code("qdrt"), answer.data.count == 8 {
            let edges = answer.data.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }.map { Int($0) }
            return [edges[1], edges[0], edges[3], edges[2]]
        }
        return answer.numberOfItems == 4 ? (1...4).compactMap { answer.atIndex($0).map { Int($0.int32Value) } } : nil
    }

    static func specifier(_ want: String, form: String, _ which: NSAppleEventDescriptor, of container: NSAppleEventDescriptor) -> NSAppleEventDescriptor {
        let record = NSAppleEventDescriptor.record()
        for (key, value) in [("want", NSAppleEventDescriptor(typeCode: code(want))), ("form", NSAppleEventDescriptor(enumCode: code(form))), ("seld", which), ("from", container)] { record.setDescriptor(value, forKeyword: code(key)) }
        return record.coerce(toDescriptorType: code("obj ")) ?? record
    }
    static func property(_ name: String, of item: NSAppleEventDescriptor) -> NSAppleEventDescriptor { specifier("prop", form: "prop", NSAppleEventDescriptor(typeCode: code(name)), of: item) }
    static var everyWindow: NSAppleEventDescriptor {
        var all = code("all ")
        return specifier("brow", form: "indx", NSAppleEventDescriptor(descriptorType: code("abso"), bytes: &all, length: 4) ?? .null(), of: .null())
    }

    static func get(_ name: String, of item: NSAppleEventDescriptor) -> NSAppleEventDescriptor? { send("getd", [("----", property(name, of: item))])?.paramDescriptor(forKeyword: code("----")) }
    static func set(_ name: String, of item: NSAppleEventDescriptor, to value: NSAppleEventDescriptor) -> Bool { send("setd", [("----", property(name, of: item)), ("data", value)]) != nil }

    /// Nil if Finder refuses or is stuck.
    static func send(_ what: String, _ parameters: [(String, NSAppleEventDescriptor)], isWaiting: Bool = true, timeout: TimeInterval = 3) -> NSAppleEventDescriptor? {
        let event = NSAppleEventDescriptor(eventClass: code("core"), eventID: code(what), targetDescriptor: NSAppleEventDescriptor(bundleIdentifier: id), returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        for (key, value) in parameters { event.setParam(value, forKeyword: code(key)) }
        guard let reply = try? event.sendEvent(options: [isWaiting ? .waitForReply : .noReply, .neverInteract], timeout: timeout), (reply.paramDescriptor(forKeyword: code("errn"))?.int32Value ?? 0) == 0 else { return nil }
        return reply
    }
}
