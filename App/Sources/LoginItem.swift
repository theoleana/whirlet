import AppKit
import ServiceManagement

/// macOS's own list of apps that open at login. Replaced in tests, which must never touch the real list.
protocol LoginService {
    var status: SMAppService.Status { get }
    func register() throws
    func unregister() throws
}

extension SMAppService: LoginService {}

/// Opening at login. macOS keeps the truth; this only remembers what the owner wanted, to repair it after an update.
final class LoginItem {
    enum State { case on, off, needsApproval, unavailable }

    private let service: LoginService
    private let defaults: UserDefaults
    private let isAllowed: Bool
    private let build: String

    /// `isAllowed` is false for development builds and copies outside the Applications folder: they must never open at login.
    init(service: LoginService = SMAppService.mainApp, defaults: UserDefaults, isAllowed: Bool = Build.isInstalled, build: String = Build.commit) {
        self.service = service
        self.defaults = defaults
        self.isAllowed = isAllowed
        self.build = build
    }

    var state: State {
        guard isAllowed else { return .unavailable }
        switch service.status {
        case .enabled: return .on
        case .requiresApproval: return .needsApproval
        default: return .off
        }
    }

    func set(_ on: Bool) throws {
        guard isAllowed else { return }
        defaults.set(on, forKey: "OpenAtLogin")
        if on { try service.register() } else { try service.unregister() }
    }

    /// Call at every start. The owner asked for this, so it is switched on the first time. An update changes the app's
    /// signature, which can make macOS forget it; then it is added again. Otherwise the owner's choice, here or in
    /// System Settings, is left alone.
    func appStarted() {
        guard isAllowed else { return }
        let wanted = defaults.object(forKey: "OpenAtLogin") as? Bool
        let isUpdate = defaults.string(forKey: "LoginItemBuild") != build
        if wanted == nil || (wanted == true && isUpdate && state == .off) { try? set(true) }
        defaults.set(build, forKey: "LoginItemBuild")
    }
}
