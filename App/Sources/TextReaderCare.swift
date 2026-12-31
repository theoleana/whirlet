import ConverterCore
import Foundation
import IOKit.ps
import TextReading

/// Has macOS prepare its text reader ahead, so that nobody waits a minute for the words in a picture. Once for each version of macOS and
/// of this app, only for people who read text with it, and never on battery. Nothing repeats: it looks after starting and after reading.
final class TextReaderCare {
    private let settings: AppSettings
    private var isPlanned = false
    private let version = "\(ProcessInfo.processInfo.operatingSystemVersionString) \(Build.commit)"

    init(_ settings: AppSettings) { self.settings = settings }

    func workEnded() {
        guard TextReader.lastUse != nil else { return }
        if !settings.readsText { settings.readsText = true }
        check(after: 120)  // The next picture may come soon, and would have to wait for this.
    }

    func check(after seconds: TimeInterval) {
        guard !isPlanned, Self.isDue(settings, version) else { return }
        isPlanned = true
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self else { return }
            self.isPlanned = false
            guard !ProcessInfo.processInfo.isLowPowerModeEnabled, !Self.isOnBattery else { return }
            if let last = TextReader.lastUse, Date().timeIntervalSince(last) < 60 { return self.check(after: 120) }
            self.isPlanned = true
            TextReader.prepare { worked in
                DispatchQueue.main.async {
                    self.isPlanned = false
                    if worked { self.settings.textReaderReadyFor = self.version }
                }
            }
        }
    }

    static func isDue(_ settings: AppSettings, _ version: String) -> Bool { settings.readsText && settings.textReaderReadyFor != version }

    private static var isOnBattery: Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(), let source = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() else { return false }
        return source as String == kIOPSBatteryPowerValue
    }
}
