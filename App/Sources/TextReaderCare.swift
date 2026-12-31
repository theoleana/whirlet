import ConverterCore
import Foundation
import IOKit.ps
import TextReading

/// Has macOS prepare its text reader ahead, so that nobody waits a minute for the words in a picture. Once for each version of macOS and
/// of this app, only for people who read text with it, and never on battery. It looks after starting and after reading. Only while it waits
/// for the charger, or is at work, does macOS tell it about changes of the power.
final class TextReaderCare {
    private let settings: AppSettings
    private var isPlanned = false
    private(set) var isPreparing = false
    private let version: String
    /// Replaced in tests.
    var savesPower = { ProcessInfo.processInfo.isLowPowerModeEnabled || TextReaderCare.isOnBattery }
    var lastUse = { TextReader.lastUse }
    var prepare = TextReader.prepare
    var stopPreparing = TextReader.stopPreparing
    private var power: CFRunLoopSource?
    private var lowPower: NSObjectProtocol?

    init(_ settings: AppSettings, version: String = "\(ProcessInfo.processInfo.operatingSystemVersionString) \(Build.commit)") {
        (self.settings, self.version) = (settings, version)
    }

    deinit { stopWatching() }

    func workEnded() {
        guard lastUse() != nil else { return }
        if !settings.readsText { settings.readsText = true }
        check(after: 120)  // The next picture may come soon, and would have to wait for this.
    }

    func check(after seconds: TimeInterval) {
        guard !isPlanned, !isPreparing, Self.isDue(settings, version) else { return }
        isPlanned = true
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self else { return }
            self.isPlanned = false
            if let last = self.lastUse(), Date().timeIntervalSince(last) < 60 { return self.check(after: 120) }
            self.watch()
            guard !self.savesPower() else { return }
            self.start()
        }
    }

    private func start() {
        isPreparing = true
        prepare { worked in
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.isPreparing = false
                if worked { self.settings.textReaderReadyFor = self.version }
                // Stopped, because the Mac was unplugged: go on watching.
                if worked || !self.savesPower() { self.stopWatching() }
            }
        }
    }

    /// The charger was connected or taken away, or Low Power Mode was switched.
    func powerChanged() {
        if savesPower() { if isPreparing { stopPreparing() } } else { check(after: 30) }
    }

    private func watch() {
        guard power == nil else { return }
        lowPower = NotificationCenter.default.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in self?.powerChanged() }
        let me = Unmanaged.passUnretained(self).toOpaque()
        guard let source = IOPSCreateLimitedPowerNotification({ Unmanaged<TextReaderCare>.fromOpaque($0!).takeUnretainedValue().powerChanged() }, me)?.takeRetainedValue() else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        power = source
    }

    private func stopWatching() {
        if let lowPower { NotificationCenter.default.removeObserver(lowPower) }
        if let power { CFRunLoopRemoveSource(CFRunLoopGetMain(), power, .commonModes) }
        (lowPower, power) = (nil, nil)
    }

    static func isDue(_ settings: AppSettings, _ version: String) -> Bool { settings.readsText && settings.textReaderReadyFor != version }

    private static var isOnBattery: Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(), let source = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() else { return false }
        return source as String == kIOPSBatteryPowerValue
    }
}
