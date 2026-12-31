import AppKit
import Carbon.HIToolbox
import ConverterCore

/// A key combination that works in every app. The system watches for it and wakes the app only when it is pressed, so waiting
/// costs nothing, and no permission is needed.
struct KeyCombination: Equatable {
    let code: Int
    /// Only Control, Option, Shift and Command.
    let held: NSEvent.ModifierFlags

    static let usual = KeyCombination(code: kVK_ANSI_W, held: [.control, .option])

    init(code: Int, held: NSEvent.ModifierFlags) { (self.code, self.held) = (code, held.intersection([.control, .option, .shift, .command])) }

    private static let marks: [(NSEvent.ModifierFlags, Int, String)] = [(.control, controlKey, "⌃"), (.option, optionKey, "⌥"), (.shift, shiftKey, "⇧"), (.command, cmdKey, "⌘")]
    var carbon: Int { Self.marks.reduce(0) { held.contains($1.0) ? $0 | $1.1 : $0 } }

    /// As stored: the key code, then the held keys. Nil if it is damaged.
    init?(stored: [Int]) {
        guard stored.count == 2, (0..<128).contains(stored[0]) else { return nil }
        self.init(code: stored[0], held: Self.marks.reduce(into: NSEvent.ModifierFlags()) { if stored[1] & $1.1 != 0 { $0.insert($1.0) } })
        guard isUsable else { return nil }
    }
    var stored: [Int] { [code, carbon] }

    /// Without Control, Option or Command, it would take away a key that people type with.
    var isUsable: Bool { !held.isDisjoint(with: [.control, .option, .command]) }

    /// Such as "⌃⌥W", as on the keyboard in use.
    var words: String { Self.marks.filter { held.contains($0.0) }.map(\.2).joined() + Self.name(code) }

    private static func name(_ code: Int) -> String {
        let named = [kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓", kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
                     kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12"]
        if let name = named[code] { return name }
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(), let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return "Key \(code)" }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        var dead: UInt32 = 0, length = 0, letters = [UniChar](repeating: 0, count: 4)
        let status = data.withUnsafeBytes { bytes in
            UCKeyTranslate(bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress, UInt16(code), UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, 4, &length, &letters)
        }
        let text = String(utf16CodeUnits: letters, count: length).trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
        return status == noErr && !text.isEmpty ? text.uppercased() : "Key \(code)"
    }

    /// True if macOS itself uses these keys at the moment.
    var isTakenByMacOS: Bool {
        var list: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&list) == noErr, let all = list?.takeRetainedValue() as? [[String: Any]] else { return false }
        return all.contains { key in
            (key[kHISymbolicHotKeyEnabled as String] as? Bool) == true && (key[kHISymbolicHotKeyCode as String] as? Int) == code
                && ((key[kHISymbolicHotKeyModifiers as String] as? Int) ?? 0) & (controlKey | optionKey | shiftKey | cmdKey) == carbon
        }
    }
}

extension AppSettings {
    /// Nil if it is switched off.
    var folderCombination: KeyCombination? {
        get { folderKeys.map { KeyCombination(stored: $0) ?? ($0.isEmpty ? nil : .usual) } ?? .usual }
        set { folderKeys = newValue?.stored ?? [] }
    }

    /// The owner's own keys for the files selected in Finder. Nil means the ones that macOS has for the Service.
    var fileCombination: KeyCombination? {
        get { fileKeys.flatMap(KeyCombination.init(stored:)) }
        set { fileKeys = newValue?.stored }
    }
}

final class HotKey {
    var onPress = {}
    /// The keys came up again. With several, macOS decides which one counts.
    var onRelease = {}
    private(set) var combination: KeyCombination?
    /// True if the last ones asked for couldn't be had.
    private(set) var isRefused = false
    private static var count: UInt32 = 0
    /// Tells apart the keys of this app. Internal for tests.
    let id: EventHotKeyID
    private var lastPress: TimeInterval?
    private var registered: EventHotKeyRef?
    private var handler: EventHandlerRef?

    init() {
        Self.count += 1
        id = EventHotKeyID(signature: 0x5768_726C, id: Self.count)
    }

    /// Nil switches it off. Returns false if another app has these keys.
    @discardableResult func use(_ new: KeyCombination?) -> Bool {
        if new == combination { return true }
        if let registered { UnregisterEventHotKey(registered) }
        (registered, combination, isRefused, lastPress) = (nil, nil, false, nil)
        guard let new else { return true }
        listen()
        guard RegisterEventHotKey(UInt32(new.code), UInt32(new.carbon), id, GetEventDispatcherTarget(), OptionBits(kEventHotKeyExclusive), &registered) == noErr else {
            (registered, isRefused) = (nil, true)
            return false
        }
        combination = new
        return true
    }

    private func listen() {
        guard handler == nil else { return }
        let kinds = [kEventHotKeyPressed, kEventHotKeyReleased].map { EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0)) }
        InstallEventHandler(GetEventDispatcherTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            let key = Unmanaged<HotKey>.fromOpaque(context).takeUnretainedValue()
            var id = EventHotKeyID()
            guard key.combination != nil, GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr,
                  id.signature == key.id.signature, id.id == key.id.id else { return OSStatus(eventNotHandledErr) }  // Meant for another one.
            if GetEventKind(event) == UInt32(kEventHotKeyReleased) {
                key.lastPress = nil
                key.onRelease()
            } else { key.press(at: GetEventTime(event)) }
            return noErr
        }, kinds.count, kinds, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    /// Holding the keys counts once, also if macOS should repeat them. If it never said that they came up, a later press counts again.
    private func press(at time: TimeInterval) {
        defer { lastPress = time }
        if let lastPress, time - lastPress < 0.6 { return }
        onPress()
    }

    deinit {
        if let registered { UnregisterEventHotKey(registered) }
        if let handler { RemoveEventHandler(handler) }
    }
}
