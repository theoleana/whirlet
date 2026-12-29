import AppKit
import Sparkle

/// Checking for new versions, with Sparkle. The public key is in Info.plist. The list's address is there only in
/// public releases, built with FC_UPDATE_FEED; without it nothing here starts or shows. See docs/RELEASING.md.
/// Both the list of versions and each download must be signed with the key, or nothing is installed. Besides
/// programs that the owner chooses to download (`Installer`), this is the app's only use of the internet: it asks GitHub for the list and, if the person agrees, for the download. Nothing about the Mac or
/// its files is sent, apart from this app's name and version.
final class Updates: ObservableObject {
    private let controller: SPUStandardUpdaterController

    /// Nil unless this is a release that was built with the address of a list of versions.
    init?(isAllowed: Bool = !Build.isDevelopment, bundle: Bundle = .main) {
        guard isAllowed, bundle.object(forInfoDictionaryKey: "SUFeedURL") != nil else { return nil }
        controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: nil, userDriverDelegate: nil)
    }

    /// The first time, this asks whether to check automatically. Until the answer is yes, nothing is checked.
    func start() { controller.startUpdater() }

    func check() { controller.checkForUpdates(nil) }

    var isAutomatic: Bool {
        get { controller.updater.automaticallyChecksForUpdates }
        set {
            objectWillChange.send()
            controller.updater.automaticallyChecksForUpdates = newValue
        }
    }
}
