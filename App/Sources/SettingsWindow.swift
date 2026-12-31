import AppKit
import ConverterCore
import ServiceManagement
import SwiftUI

final class SettingsModel: ObservableObject {
    var choices: [(kind: FileKind, options: [WheelOption])] { catalog.choices }
    private let settings: AppSettings
    private let login: LoginItem
    private let signatures: SignatureStore?
    private var signaturePad: SignaturePadWindow?
    var isSigning: Bool { signaturePad?.isVisible ?? false }
    /// The one that is open.
    var tab = SettingsView.Tab.general
    private let updates: Updates?
    /// Takes a moment to find out, so only when it is shown.
    private(set) lazy var watchedChoices = catalog.unattended
    private let programs: [Download]
    @Published private var catalog: Catalog
    /// The owner's combined options.
    private(set) lazy var steps = StepsModel(catalog, settings) { [weak self] in
        guard let self else { return }
        self.catalog = self.catalog.with(self.settings.combinedOptions)
        self.watchedChoices = self.catalog.unattended
        self.onStepsChange(self.catalog)
        self.refresh()
    }
    var onStepsChange: (Catalog) -> Void = { _ in }
    /// Replaced by the app: true while files are being converted.
    var isWorking = { false }
    /// Programs that Whirlet downloaded.
    @Published private(set) var downloaded: [Downloads.Installed] = []
    @Published private(set) var downloadProblem: String?
    /// The watched folder or its options were changed.
    var onWatchChange = {}
    @Published private(set) var watchedFolder: URL?
    @Published private(set) var isWatchedFolderThere = true
    @Published private(set) var watchedOptions: [FileKind: String] = [:]

    @Published private(set) var saveFolder: URL?
    @Published private(set) var isFolderUsable = true
    @Published private(set) var hidden = HiddenOptions()
    @Published private(set) var hasSignature = false
    @Published private(set) var signatureProblem: String?

    @Published private(set) var favourites: [(folder: URL, isThere: Bool)] = []
    /// The paths of those that get a copy.
    @Published private(set) var copying: Set<String> = []
    @Published private(set) var binPlace = BinPlace.below
    @Published private(set) var appsPlace = OpenAppsPlace.off
    @Published private(set) var copiedResult = CopiedResult.file
    @Published private(set) var recentStyle = RecentFilesStyle.ring
    @Published private(set) var recentCopies = false
    @Published private(set) var offersScreenshot = true
    @Published private(set) var folderKeys: KeyCombination?
    @Published private(set) var fileKeys: KeyCombination?
    enum Shortcut { case folders, files }
    /// The next keys pressed become this shortcut.
    @Published private(set) var recording: Shortcut?
    var isRecording: Bool { recording != nil }
    @Published private(set) var letGoOpens = true
    /// Another app has the folders' keys.
    @Published private(set) var areFolderKeysTaken = false
    /// macOS doesn't let the app ask Finder what is selected, which the owner's own keys for files need.
    @Published private(set) var isFinderRefused = false
    @Published private(set) var keyProblem: String?
    private var keyMonitor: Any?
    /// The favourite folders or their shortcut were changed.
    var onFavouritesChange = {}
    /// Replaced by the app: starts to use these keys, or none. False if that isn't possible.
    var tryKeys: (KeyCombination?) -> Bool = { _ in true }
    var isFolderKeyTaken = { false }
    /// Replaced in tests. May make macOS ask.
    var askForFinder: (@escaping (Bool) -> Void) -> Void = { use in
        DispatchQueue.global(qos: .userInitiated).async {
            let isAllowed = Finder.mayControl()
            DispatchQueue.main.async { use(isAllowed) }
        }
    }

    @Published private(set) var theme = Theme.indigo
    @Published private(set) var starred: Set<String> = []
    /// What was changed about converters.
    @Published private(set) var changes: [String: String] = [:]
    @Published private(set) var countsUses = true
    /// Such as "⌃⌘W"; nil if it's off.
    @Published private(set) var shortcut: String?
    @Published private(set) var hasUses = false
    @Published private(set) var loginState = LoginItem.State.off
    @Published private(set) var loginProblem: String?
    /// Replaced in tests.
    var readShortcut = { FinderShortcut.current }
    var isShortcutMissing = { FinderShortcut.isMissing }
    var pickFolder: () -> URL? = { SettingsModel.askForFolder("Choose where Whirlet saves its results.") }
    var pickFavourite: () -> URL? = { SettingsModel.askForFolder("Choose a folder for the wheel.") }
    var pickWatchedFolder: () -> URL? = { SettingsModel.askForFolder("Choose a folder. Whirlet converts new files in it by itself.") }

    init(catalog: Catalog, settings: AppSettings, login: LoginItem, signatures: SignatureStore? = nil, updates: Updates? = nil) {
        programs = catalog.downloads
        self.catalog = catalog
        self.settings = settings
        self.login = login
        self.signatures = signatures
        self.updates = updates
        refresh()
    }

    /// Reads everything again: the folder or the login item may have changed outside the app.
    func refresh() {
        saveFolder = settings.saveFolder
        var isFolder: ObjCBool = false
        isFolderUsable = saveFolder.map {
            FileManager.default.fileExists(atPath: $0.path, isDirectory: &isFolder) && isFolder.boolValue && FileManager.default.isWritableFile(atPath: $0.path)
        } ?? true
        hidden = settings.hidden
        watchedFolder = settings.watchedFolder
        isWatchedFolderThere = watchedFolder.map { FileManager.default.isReadableFile(atPath: $0.path) } ?? true
        watchedOptions = settings.watchedOptions
        favourites = settings.favouriteFolders.map { folder in
            var isFolder: ObjCBool = false
            return (folder, FileManager.default.fileExists(atPath: folder.path, isDirectory: &isFolder) && isFolder.boolValue)
        }
        copying = settings.foldersThatCopy
        binPlace = settings.binPlace
        appsPlace = settings.openAppsPlace
        copiedResult = settings.copiedResult
        recentStyle = settings.recentFilesStyle
        recentCopies = settings.recentFilesCopy
        offersScreenshot = settings.offersScreenshot
        folderKeys = settings.folderCombination
        fileKeys = settings.fileCombination
        letGoOpens = settings.letGoOpens
        areFolderKeysTaken = !isRecording && folderKeys != nil && isFolderKeyTaken()
        starred = settings.starred
        changes = settings.converterSettings
        theme = .chosen(in: settings)
        shortcut = readShortcut()
        countsUses = settings.countsUses
        hasUses = !settings.uses.isEmpty
        loginState = login.state
        hasSignature = signatures?.isThere ?? false
        downloaded = Downloads.installed(programs)
    }

    func remove(_ program: Downloads.Installed) {
        downloadProblem = nil
        if isWorking() || Installer.shared.isInstalling(program.program) { downloadProblem = "Whirlet is working. Try again when it has finished." } else {
            do { try Downloads.remove(program) } catch { downloadProblem = "\(program.program.name) couldn't be removed." }
        }
        refresh()
    }

    /// Changes nothing if the owner cancels.
    func chooseWatchedFolder() {
        guard let folder = pickWatchedFolder() else { return }
        settings.watchedFolder = folder
        refresh()
        onWatchChange()
    }

    func stopWatching() {
        settings.watchedFolder = nil
        refresh()
        onWatchChange()
    }

    func watch(_ kind: FileKind, _ option: String?) {
        settings.watchedOptions[kind] = option
        refresh()
        onWatchChange()
    }

    var canUpdate: Bool { updates != nil }
    var updatesAutomatically: Bool {
        get { updates?.isAutomatic ?? false }
        set {
            objectWillChange.send()
            updates?.isAutomatic = newValue
        }
    }

    func saveBesideOriginals() {
        settings.saveFolder = nil
        refresh()
    }

    /// Changes nothing if the owner cancels.
    func chooseFolder() {
        if let folder = pickFolder() { settings.saveFolder = folder }
        refresh()
    }

    func isShown(_ option: WheelOption, for kind: FileKind) -> Bool { !hidden.contains(option, for: kind) }

    func show(_ option: WheelOption, for kind: FileKind, _ isShown: Bool) {
        var new = hidden
        new.set(option, for: kind, hidden: !isShown)
        settings.hidden = new
        refresh()
    }

    func deleteSignature() {
        signatureProblem = nil
        do { try signatures?.delete() } catch { signatureProblem = "The signature couldn't be deleted." }
        refresh()
    }

    func replaceSignature() {
        let window = SignaturePadWindow { [weak self] picture in self?.saveSignature(picture) }
        signaturePad = window
        window.makeKeyAndOrderFront(nil)
    }

    func saveSignature(_ picture: Data) {
        signatureProblem = nil
        do { try signatures?.save(picture) } catch { signatureProblem = "The signature couldn't be saved." }
        refresh()
    }

    func star(_ option: WheelOption, _ isStarred: Bool) {
        if isStarred { settings.starred.insert(option.id) } else { settings.starred.remove(option.id) }
        refresh()
    }

    /// As the wheel calls it now.
    func title(_ option: WheelOption) -> String { catalog.named(option, changes).title }

    func settings(of option: WheelOption, for kind: FileKind) -> [OwnedSetting] { catalog.settings(of: option, for: kind) }

    /// Counts from the next drop on.
    func choose(_ choice: String, for owned: OwnedSetting) {
        settings.converterSettings[owned.id] = choice == owned.setting.usual ? nil : choice
        refresh()
    }

    var ownColor: NSColor { Theme.color(settings.ownColor ?? Theme.firstOwnColor) }

    /// Seen at once in every open window.
    func use(_ id: String) {
        settings.theme = id
        Look.theme = .chosen(in: settings)
        refresh()
    }

    func pick(_ color: NSColor) {
        guard let hex = Theme.hex(color) else { return }
        settings.ownColor = hex
        use(Theme.ownID)
    }

    // MARK: Favourite folders

    /// Changes nothing if the owner cancels.
    func addFavourite() {
        guard favourites.count < FavouriteFolders.limit, let folder = pickFavourite() else { return }
        useFavourites(settings.favouriteFolders + [folder])
        if recentStyle != .off { askAhead(folder) }
    }

    func setCopies(_ folder: URL, _ copies: Bool) {
        if copies { settings.foldersThatCopy.insert(folder.path) } else { settings.foldersThatCopy.remove(folder.path) }
        refresh()
    }

    func setRecentCopies(_ copies: Bool) {
        settings.recentFilesCopy = copies
        refresh()
    }

    func setRecentStyle(_ style: RecentFilesStyle) {
        settings.recentFilesStyle = style
        refresh()
        favourites.forEach { askAhead($0.folder) }
    }

    /// Replaced in tests. For Desktop, Documents and Downloads, macOS asks before an app may look inside. Better here than in the
    /// middle of using the wheel, which its question would close.
    var askAhead: (URL) -> Void = { folder in DispatchQueue.global(qos: .utility).async { _ = try? FileManager.default.contentsOfDirectory(atPath: folder.path) } }

    func offerScreenshot(_ on: Bool) {
        settings.offersScreenshot = on
        refresh()
    }

    func setBinPlace(_ place: BinPlace) {
        settings.binPlace = place
        refresh()
    }

    func setAppsPlace(_ place: OpenAppsPlace) {
        settings.openAppsPlace = place
        onFavouritesChange()  // Without folders, the shortcut is only in use for the apps.
        refresh()
    }

    func setCopiedResult(_ result: CopiedResult) {
        settings.copiedResult = result
        refresh()
    }

    /// The folder wheel has something to show.
    var hasFolderWheel: Bool { !favourites.isEmpty || appsPlace != .off }

    func removeFavourite(_ folder: URL) { useFavourites(settings.favouriteFolders.filter { $0.path != folder.path }) }

    /// Puts the folder with this path where `place` is now.
    func moveFavourite(_ path: String, to place: Int) {
        var folders = settings.favouriteFolders
        guard let from = folders.firstIndex(where: { $0.path == path }), folders.indices.contains(place), from != place else { return }
        folders.insert(folders.remove(at: from), at: place)
        useFavourites(folders)
    }

    private func useFavourites(_ folders: [URL]) {
        settings.favouriteFolders = folders
        onFavouritesChange()
        refresh()
    }

    func useLetGo(_ on: Bool) {
        settings.letGoOpens = on
        refresh()
    }

    func startRecording(_ shortcut: Shortcut) {
        stopRecording()
        _ = tryKeys(nil)  // Otherwise the present keys would open the wheel.
        (recording, keyProblem, areFolderKeysTaken) = (shortcut, nil, false)
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isRecording else { return event }
            self.record(KeyCombination(code: Int(event.keyCode), held: event.modifierFlags))
            return nil
        }
    }

    /// Escape cancels. Delete switches the folders' shortcut off, and gives the files the one that macOS has.
    func record(_ keys: KeyCombination) {
        guard let recording else { return }
        if keys.held.isEmpty, keys.code == 53 { return stopRecording() }
        if keys.held.isEmpty, keys.code == 51 { return save(nil, as: recording) }
        guard keys.isUsable else { return keyProblem = "Hold Control, Option or Command as well." }
        guard !keys.isTakenByMacOS else { return keyProblem = "\(keys.words) is already used by macOS. Try others." }
        // macOS brings these to the app by itself, without any permission.
        if recording == .files, keys.words == shortcut { return save(nil, as: .files) }
        guard tryKeys(keys) else { return keyProblem = "Another app uses \(keys.words). Try others." }
        save(keys, as: recording)
    }

    private func save(_ keys: KeyCombination?, as shortcut: Shortcut) {
        switch shortcut {
        case .folders: settings.folderCombination = keys
        case .files: settings.fileCombination = keys
        }
        stopRecording()
        if keys != nil, shortcut == .files || isOneForBoth { askForFinder { [weak self] in self?.isFinderRefused = !$0 } } else if fileKeys == nil { isFinderRefused = false }
    }

    /// The same keys open the folders and the wheel for files.
    var isOneForBoth: Bool { hasFolderWheel && folderKeys != nil && (folderKeys == fileKeys || folderKeys?.words == shortcut) }

    func stopRecording() {
        guard isRecording else { return }
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        (keyMonitor, recording, keyProblem) = (nil, nil, nil)
        onFavouritesChange()
        refresh()
    }

    func countUses(_ on: Bool) {
        settings.countsUses = on
        refresh()
    }

    func forgetUses() {
        settings.uses = [:]
        refresh()
    }

    func showEverything() {
        settings.hidden = HiddenOptions()
        refresh()
    }

    func openAtLogin(_ on: Bool) {
        loginProblem = nil
        do { try login.set(on) } catch { if login.state != .needsApproval { loginProblem = error.localizedDescription } }
        refresh()
    }

    private static func askForFolder(_ message: String) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Choose"
        panel.message = message
        return panel.runModal() == .OK ? panel.url : nil
    }
}

struct SettingsView: View {
    @ObservedObject var model: SettingsModel

    enum Tab: String, CaseIterable {
        case general = "General", wheel = "Wheel", steps = "My steps", folders = "Folders"

        var symbol: String {
            switch self {
            case .general: "gearshape"
            case .wheel: "circle.hexagongrid"
            case .steps: "checklist"
            case .folders: "folder"
            }
        }
    }
    @State private var tab: Tab
    /// The choice whose small box is open, such as "sound/mp3".
    @State private var openBox: String?

    init(model: SettingsModel, tab: Tab = .general, openBox: String? = nil) {
        self.model = model
        _openBox = State(initialValue: openBox)
        _tab = State(initialValue: tab)
    }

    var body: some View {
        VStack(spacing: 0) {
            tabs.padding(.top, 8).padding(.bottom, 12)
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    switch tab {
                    case .general: general
                    case .wheel: wheel
                    case .steps: StepsView(model: model.steps)
                    case .folders: folders
                    }
                }
                .padding(.horizontal, 20).padding(.top, 6).padding(.bottom, 24)
            }
            .id(tab)  // Each tab starts at its top.
        }
        .onChange(of: tab, initial: true) { model.tab = $1 }
        .toggleStyle(.switch)
        .tint(Color(nsColor: Look.accent))
    }

    // MARK: Tabs

    private var tabs: some View {
        HStack(spacing: 2) {
            ForEach(Array(Tab.allCases.enumerated()), id: \.element) { place, one in
                Button { tab = one } label: {
                    VStack(spacing: 3) {
                        Image(systemName: one.symbol).font(.system(size: 15, weight: .medium)).frame(height: 18)
                        Text(one.rawValue).font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(tab == one ? Color(nsColor: Look.theme.letters) : .primary)
                    .frame(width: 104, height: 48)
                    .background { if tab == one { Capsule().fill(Self.accent) } }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(KeyEquivalent(Character("\(place + 1)")))
                .accessibilityAddTraits(tab == one ? .isSelected : [])
            }
        }
        .padding(4)
        .background(Capsule().fill(Color(nsColor: Look.pill)))
        .overlay(Capsule().strokeBorder(Self.line))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Settings")
    }

    @ViewBuilder private var general: some View {
        card("Starting") {
            row("Open at login") {
                Toggle("Open at login", isOn: Binding(get: { model.loginState == .on || model.loginState == .needsApproval }, set: model.openAtLogin))
                    .labelsHidden().disabled(model.loginState == .unavailable)
            }
            if let words = loginWords { note(words, warning: model.loginState == .needsApproval || model.loginProblem != nil) }
            if model.loginState == .needsApproval { Button("Open Login Items…") { SMAppService.openSystemSettingsLoginItems() } }
        }
        card("Colours") {
            HStack(spacing: 18) {
                WheelPreview(theme: model.theme).frame(width: 168, height: 168).accessibilityHidden(true)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 8) {
                    ForEach(Theme.all + [Theme.own(Theme.hex(model.ownColor) ?? Theme.firstOwnColor)]) { swatch($0) }
                }
            }
            if model.theme.id == Theme.ownID {
                Divider()
                row("Your colour", "Some colours are adjusted a little, so that everything stays easy to read.") {
                    ColorPicker("Your colour", selection: Binding(get: { Color(nsColor: model.ownColor) }, set: { model.pick(NSColor($0)) }), supportsOpacity: false).labelsHidden()
                }
            }
        }
        if model.canUpdate {
            card("Updates") {
                row("Check for updates once a day", "This asks GitHub for the newest version. \(Build.name) uses the internet only for this and for programs you choose to download. You're asked before anything is installed.") {
                    Toggle("Check for updates once a day", isOn: $model.updatesAutomatically).labelsHidden()
                }
            }
        }
        if !model.downloaded.isEmpty || model.downloadProblem != nil {
            card("Downloaded programs") {
                ForEach(model.downloaded, id: \.folder) { one in
                    row(one.program.name, "Version \(one.version), about \(Download.words(one.program.installedBytes))") {
                        Button("Remove") { model.remove(one) }.accessibilityLabel("Remove \(one.program.name)")
                    }
                }
                if let problem = model.downloadProblem { note(problem, warning: true) }
                caption("\(Build.name) asks again if a choice needs one that you removed.")
            }
        }
        if model.hasSignature || model.signatureProblem != nil {
            card("Signature") {
                row("Remembered on this Mac", "For signing PDFs.") {
                    Button("Replace…") { model.replaceSignature() }.accessibilityLabel("Replace the remembered signature")
                    Button("Delete") { model.deleteSignature() }.accessibilityLabel("Delete the remembered signature")
                }
                if let problem = model.signatureProblem { note(problem, warning: true) }
            }
        }
    }

    private func swatch(_ theme: Theme) -> some View {
        let isChosen = model.theme.id == theme.id, colors = [theme.top, theme.bottom].map { Color(nsColor: $0) }
        return Button { model.use(theme.id) } label: {
            VStack(spacing: 5) {
                Circle().fill(LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom)).frame(width: 34, height: 34)
                    .overlay { if theme.id == Theme.ownID { Image(systemName: "eyedropper").font(.system(size: 13, weight: .medium)).foregroundStyle(Color(nsColor: theme.letters)) } }
                    .padding(4)
                    .overlay(Circle().strokeBorder(isChosen ? AnyShapeStyle(.primary) : AnyShapeStyle(.clear), lineWidth: 2))
                Text(theme.name).font(.system(size: 12, weight: isChosen ? .semibold : .regular)).lineLimit(1)
            }
            .frame(maxWidth: .infinity).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(theme.name)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    @ViewBuilder private var favourites: some View {
        card("Favourite folders") {
            ForEach(Array(model.favourites.enumerated()), id: \.element.folder) { place, item in
                favourite(item.folder, item.isThere, place)
                Divider()
            }
            if model.favourites.isEmpty {
                row("Folders on the wheel", "Drop a file on one to move or copy it there, or open one from any app with a shortcut.") {
                    Button("Add a Folder…") { model.addFavourite() }
                }
            } else {
                Button("Add a Folder…") { model.addFavourite() }.disabled(model.favourites.count >= FavouriteFolders.limit)
            }
            Divider()
            row("Open apps", "Shown with your folders. Click one to go to it.") {
                Picker("Open apps", selection: Binding(get: { model.appsPlace }, set: { model.setAppsPlace($0) })) { ForEach(OpenAppsPlace.allCases, id: \.self) { Text($0.title).tag($0) } }
                    .labelsHidden().fixedSize()
            }
            if model.hasFolderWheel {
                Divider()
                row("Open the folder wheel", model.recording == .folders ? "Press the new keys. Escape cancels, Delete turns it off." : "Works in any app, with no file.") {
                    keys(.folders, model.folderKeys?.words ?? "Off", "Change the shortcut for the folder wheel")
                }
                if model.recording == .folders, let problem = model.keyProblem { note(problem, warning: true) }
                if model.areFolderKeysTaken, let keys = model.folderKeys { note("Another app uses \(keys.words), so it doesn't open the folders. Change it here or there.", warning: true) }
                if model.isOneForBoth { note(Self.both, warning: false) }
                Divider()
                row("Let go to open", "Hold the shortcut, point at a folder or an app and let go. After a quick tap, click it instead.") {
                    Toggle("Let go to open", isOn: Binding(get: { model.letGoOpens }, set: model.useLetGo)).labelsHidden()
                }
                Divider()
                row("What you copied", copiedWords) {
                    Picker("What you copied", selection: Binding(get: { model.copiedResult }, set: { model.setCopiedResult($0) })) { ForEach(CopiedResult.allCases, id: \.self) { Text($0.title).tag($0) } }
                        .labelsHidden().fixedSize()
                }
                Divider()
                row("Screenshot", "\(model.appsPlace == .off ? "After your folders" : "With your open apps"). Select part of the screen, then copy its text, save it or drag it out.") {
                    Toggle("Screenshot on the folder wheel", isOn: Binding(get: { model.offersScreenshot }, set: model.offerScreenshot)).labelsHidden()
                }
            }
            if !model.favourites.isEmpty {
                Divider()
                row("Recent files", "Rest on a folder to see its newest files.") {
                    Picker("Recent files", selection: Binding(get: { model.recentStyle }, set: { model.setRecentStyle($0) })) { ForEach(RecentFilesStyle.allCases, id: \.self) { Text($0.title).tag($0) } }
                        .labelsHidden().fixedSize()
                }
                if model.recentStyle != .off {
                    Divider()
                    row("Drag a recent file out", model.recentCopies ? "The original stays in its folder." : "Moves it. Apps and other disks get a copy.") {
                        Picker("Drag a recent file out", selection: Binding(get: { model.recentCopies }, set: { model.setRecentCopies($0) })) {
                            Text("Move").tag(false)
                            Text("Copy").tag(true)
                        }
                        .pickerStyle(.segmented).labelsHidden().fixedSize()
                    }
                }
            }
            Divider()
            row("Bin", binWords) {
                Picker("Bin", selection: Binding(get: { model.binPlace }, set: { model.setBinPlace($0) })) { ForEach(BinPlace.allCases, id: \.self) { Text($0.title).tag($0) } }
                    .labelsHidden().fixedSize()
            }
        }
        if !model.favourites.isEmpty { caption("Move: the file leaves where it was. Copy: the original stays where it is. Click a folder on the wheel to open it. Drag them here to change the order. Up to \(FavouriteFolders.limit).") }
    }

    private var copiedWords: String {
        switch model.copiedResult {
        case .file: "Copy a picture, text or files, then choose Copied on the wheel. The result is saved."
        case .paste: "Copy a picture or text, then choose Copied on the wheel. The result replaces it, and no file is saved. For copied files, it is saved."
        case .off: "What you copied isn't on the wheel."
        }
    }

    private var binWords: String {
        switch model.binPlace {
        case .below: "Appears when you drag a file off the wheel."
        case .folders: "The last of your folders."
        case .slice: "Always on the wheel."
        case .off: "Drop files on it to put them in the Mac's Bin."
        }
    }

    private static let both = "One shortcut for both: with files selected in Finder it opens the wheel for them, and otherwise your folders."

    @ViewBuilder private func keys(_ shortcut: SettingsModel.Shortcut, _ words: String, _ label: String) -> some View {
        let isRecording = model.recording == shortcut
        Text(isRecording ? "…" : words).font(.system(size: 13, weight: .semibold)).padding(.horizontal, 10).padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(nsColor: Look.pill)))
        Button(isRecording ? "Cancel" : "Change…") { if isRecording { model.stopRecording() } else { model.startRecording(shortcut) } }
            .accessibilityLabel(isRecording ? "Keep the shortcut as it was" : label)
    }

    private func favourite(_ folder: URL, _ isThere: Bool, _ place: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary).accessibilityHidden(true)
                Label(folder.lastPathComponent, systemImage: FavouriteFolders.symbol(folder)).lineLimit(1).layoutPriority(1)
                Text((folder.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                Picker("Files dropped on \(folder.lastPathComponent)", selection: Binding(get: { model.copying.contains(folder.path) }, set: { model.setCopies(folder, $0) })) {
                    Text("Move").tag(false)
                    Text("Copy").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                Button("Remove") { model.removeFavourite(folder) }.accessibilityLabel("Remove \(folder.lastPathComponent) from the wheel")
            }
            if !isThere { note("This folder was moved, renamed or can't be read.", warning: true) }
        }
        .contentShape(Rectangle())
        .draggable(folder.path)
        .dropDestination(for: String.self) { paths, _ in
            guard let path = paths.first else { return false }
            model.moveFavourite(path, to: place)
            return true
        }
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Move up") { model.moveFavourite(folder.path, to: place - 1) }
        .accessibilityAction(named: "Move down") { model.moveFavourite(folder.path, to: place + 1) }
    }

    @ViewBuilder private var folders: some View {
        favourites
        card("Save results") {
            Picker("Save results", selection: Binding(get: { model.saveFolder != nil }, set: { $0 ? model.chooseFolder() : model.saveBesideOriginals() })) {
                Text("Next to the original").tag(false)
                Text(model.saveFolder == nil ? "In one folder…" : "In one folder").tag(true)
            }
            .pickerStyle(.radioGroup)
            .labelsHidden()
            if let folder = model.saveFolder {
                Divider()
                HStack {
                    Label((folder.path as NSString).abbreviatingWithTildeInPath, systemImage: "folder").lineLimit(1).truncationMode(.middle)
                        .accessibilityLabel("Folder: \(folder.lastPathComponent)")
                    Spacer()
                    Button("Change…") { model.chooseFolder() }.accessibilityLabel("Change the folder for results")
                }
                if !model.isFolderUsable { note("This folder is missing or can't be written to. Until that's fixed, results go next to the original.", warning: true) }
            }
        }
        card("Watched folder") {
            if let folder = model.watchedFolder {
                HStack {
                    Label((folder.path as NSString).abbreviatingWithTildeInPath, systemImage: "folder.badge.gearshape").lineLimit(1).truncationMode(.middle)
                        .accessibilityLabel("Watched folder: \(folder.lastPathComponent)")
                    Spacer()
                    Button("Change…") { model.chooseWatchedFolder() }.accessibilityLabel("Change the watched folder")
                    Button("Turn Off") { model.stopWatching() }.accessibilityLabel("Turn off the watched folder")
                }
                if !model.isWatchedFolderThere { note("This folder is missing or can't be read. Nothing is converted until it's back.", warning: true) }
                ForEach(model.watchedChoices, id: \.kind) { kind, options in
                    Divider()
                    row(kind.title) {
                        Picker(kind.title, selection: Binding(get: { model.watchedOptions[kind] ?? "" }, set: { model.watch(kind, $0.isEmpty ? nil : $0) })) {
                            Text("Leave alone").tag("")
                            Divider()
                            ForEach(options, id: \.id) { Text(model.title($0)).tag($0.id) }
                        }
                        .labelsHidden().fixedSize()
                    }
                }
            } else {
                row("Convert by itself", "Whirlet can convert whatever you put in a folder of your choice.") {
                    Button("Choose a Folder…") { model.chooseWatchedFolder() }
                }
            }
        }
        if model.watchedFolder != nil { caption("Files you add from now on are converted by themselves. Originals stay as they are. Choices that ask something aren't listed.") }
    }

    @ViewBuilder private var wheel: some View {
        card("Without dragging") {
            row("Keyboard shortcut", model.recording == .files ? "Press the new keys. Escape cancels, Delete goes back to the one macOS has." : "Select files in Finder and press it, or right-click them and choose Convert with \(Build.name)….") {
                keys(.files, model.fileKeys?.words ?? model.shortcut ?? (model.isShortcutMissing() ? "Not set" : "Off"), "Change the shortcut for files selected in Finder")
            }
            if model.recording == .files, let problem = model.keyProblem { note(problem, warning: true) }
            if model.isOneForBoth { note(Self.both, warning: false) }
            if model.isFinderRefused { note("\(Build.name) may not ask Finder what is selected. Allow it in System Settings, under Privacy & Security, Automation.", warning: true) }
            if let usual = model.shortcut {
                HStack {
                    caption("\(usual) \(model.fileKeys == nil ? "belongs to macOS. To" : "works too, because it belongs to macOS. To") turn it off, open System Settings, choose Services, then Files and Folders, and untick Convert with \(Build.name)….")
                    Button("Open…") { FinderShortcut.openSystemSettings() }.accessibilityLabel("Open the keyboard shortcuts in System Settings")
                }
            }
        }
        card("Order on the wheel") {
            row("Starred choices come first", "With many choices, they get their own Favourites group.") {}
            Divider()
            row("Then the ones I use most", "Counted on this Mac only. The order changes when Whirlet starts, not while you work.") {
                Button("Reset") { model.forgetUses() }.disabled(!model.hasUses).accessibilityLabel("Reset the counts")
                Toggle("Then put the ones I use most first", isOn: Binding(get: { model.countsUses }, set: model.countUses)).labelsHidden()
            }
        }
        HStack {
            caption("Click a choice to show or hide it. Click its star to put it first, or … to change how it works.")
            Spacer()
            Button("Show Everything") { model.showEverything() }.disabled(model.hidden.keys.isEmpty)
        }
        ForEach(model.choices, id: \.kind) { choice in
            card(choice.kind.title) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                    ForEach(choice.options, id: \.id) { tile($0, choice.kind) }
                }
                if choice.options.allSatisfy({ !model.isShown($0, for: choice.kind) }) { note("The wheel won't open for these.", warning: true) }
            }
        }
    }

    private func tile(_ option: WheelOption, _ kind: FileKind) -> some View {
        let isShown = model.isShown(option, for: kind), shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
        return Button { model.show(option, for: kind, !isShown) } label: {
            VStack(spacing: 6) {
                Image(systemName: option.symbol).font(.system(size: 17)).frame(height: 22)
                Text(model.title(option)).font(.system(size: 12, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(isShown ? .primary : .secondary)
            .opacity(isShown ? 1 : 0.75)
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity).frame(height: 70)
            .background(shape.fill(Color(nsColor: Look.accent).opacity(isShown ? 0.17 : 0)))
            .overlay(shape.strokeBorder(isShown && !Look.isContrastWanted ? AnyShapeStyle(.clear) : AnyShapeStyle(Self.line), style: StrokeStyle(lineWidth: 1, dash: isShown ? [] : [4, 3])))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .help(isShown ? "On the wheel. Click to hide it." : "Hidden. Click to show it.")
        .accessibilityLabel("\(model.title(option)) for \(kind.title)")
        .accessibilityValue(isShown ? "Shown" : "Hidden")
        .accessibilityAddTraits(isShown ? .isSelected : [])
        .overlay(alignment: .topTrailing) { star(option) }
        .overlay(alignment: .topLeading) { more(option, kind) }
    }

    /// Only on choices that have something to change, also while they are hidden.
    @ViewBuilder private func more(_ option: WheelOption, _ kind: FileKind) -> some View {
        let settings = model.settings(of: option, for: kind), key = "\(kind.rawValue)/\(option.id)", isOpen = openBox == key
        if !settings.isEmpty {
            Button { openBox = isOpen ? nil : key } label: {
                Image(systemName: "ellipsis").font(.system(size: 11, weight: .bold))
                    .foregroundStyle(isOpen ? AnyShapeStyle(Color(nsColor: Look.theme.letters)) : AnyShapeStyle(.primary))
                    .frame(width: 24, height: 16)
                    .background { if isOpen { Capsule().fill(Self.accent) } }
                    .padding(4).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Change how it works")
            .accessibilityLabel("Options of \(model.title(option)) for \(kind.title)")
            .popover(isPresented: Binding(get: { openBox == key }, set: { if !$0, openBox == key { openBox = nil } }), arrowEdge: .bottom) {
                SettingBox(model: model, settings: settings)
            }
        }
    }

    private func star(_ option: WheelOption) -> some View {
        let isStarred = model.starred.contains(option.id)
        return Button { model.star(option, !isStarred) } label: {
            Image(systemName: isStarred ? "star.fill" : "star").font(.system(size: 10)).foregroundStyle(isStarred ? AnyShapeStyle(.orange) : AnyShapeStyle(.tertiary))
                .frame(width: 24, height: 22).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(isStarred ? "Remove the star" : "Put it first on the wheel")
        .accessibilityLabel("\(model.title(option)) is a favourite")
        .accessibilityAddTraits(isStarred ? .isSelected : [])
    }

    // MARK: Parts

    private static var accent: LinearGradient { LinearGradient(colors: Look.accentGradient.map { Color(nsColor: $0) }, startPoint: .top, endPoint: .bottom) }
    private static var line: Color { Color(nsColor: Look.isContrastWanted ? .labelColor : Look.hairline) }

    private func card<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.system(size: 13, weight: .semibold)).padding(.leading, 6).accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 10, content: content)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color(nsColor: Look.card)))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Look.isContrastWanted ? Self.line : .clear))
        }
    }

    private func row<Content: View>(_ title: String, _ words: String? = nil, @ViewBuilder _ controls: () -> Content) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .medium))
                if let words { caption(words) }
            }
            Spacer(minLength: 8)
            controls()
        }
    }

    private func caption(_ text: String) -> some View { Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }

    private var loginWords: String? {
        if let problem = model.loginProblem { return "That didn't work: \(problem)" }
        switch model.loginState {
        case .needsApproval: return "macOS needs your OK: turn on Whirlet under Login Items in System Settings."
        case .unavailable: return "Only the installed app can open at login."
        case .on, .off: return nil
        }
    }

    private func note(_ text: String, warning: Bool) -> some View {
        Label {
            Text(text).foregroundStyle(warning ? .primary : .secondary)
        } icon: {
            Image(systemName: warning ? "exclamationmark.triangle.fill" : "info.circle").foregroundStyle(warning ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
        }
        .font(.callout).fixedSize(horizontal: false, vertical: true)
    }
}

/// The small box beside a choice: what can be changed about it.
struct SettingBox: View {
    @ObservedObject var model: SettingsModel
    let settings: [OwnedSetting]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(settings) { owned in
                VStack(alignment: .leading, spacing: 2) {
                    Text(owned.setting.title).font(.system(size: 13, weight: .semibold)).padding(.leading, 8).padding(.bottom, 4).accessibilityAddTraits(.isHeader)
                    ForEach(owned.setting.choices, id: \.id) { line($0, owned) }
                    if let note = owned.note {
                        Text(note).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 8).padding(.top, 6)
                    }
                }
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 14)
        .frame(width: 250)
    }

    private func line(_ choice: ConverterSetting.Choice, _ owned: OwnedSetting) -> some View {
        let isChosen = owned.choice(in: model.changes) == choice.id, accent = Color(nsColor: Look.accent)
        return Button { model.choose(choice.id, for: owned) } label: {
            HStack(spacing: 8) {
                Circle().strokeBorder(isChosen ? AnyShapeStyle(accent) : AnyShapeStyle(.secondary), lineWidth: isChosen ? 4.5 : 1).frame(width: 14, height: 14)
                Text(choice.title).font(.system(size: 13, weight: isChosen ? .semibold : .regular))
                Spacer(minLength: 8)
                Text(choice.detail).font(.system(size: 12)).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .padding(.horizontal, 8).frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(accent.opacity(isChosen ? 0.17 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(choice.title), \(choice.detail)")
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

/// A small wheel in the chosen colours, with one slice picked. Drawn once, without glass.
private struct WheelPreview: NSViewRepresentable {
    let theme: Theme

    final class Holder: NSView {
        let face = WheelFace()

        override init(frame: NSRect) {
            super.init(frame: frame)
            var tracker = WheelTracker(WheelMenu([.pdf, .jpg, .png, .text]))
            tracker.move(to: CGPoint(x: 0, y: (tracker.ring.hubRadius + tracker.ring.outerRadius) / 2), at: 0)
            face.tracker = tracker
            face.isOpaqueWanted = { true }
            addSubview(face)
        }

        required init?(coder: NSCoder) { fatalError() }

        override func layout() {
            super.layout()
            let side = 2 * face.tracker.ring.outerRadius
            face.frame = bounds
            face.setBoundsSize(NSSize(width: side, height: side))
        }
    }

    func makeNSView(context: Context) -> Holder { Holder() }
    func updateNSView(_ view: Holder, context: Context) { view.face.needsDisplay = true }
}

final class SettingsWindow: NSWindow {
    static let width: CGFloat = 520
    private let model: SettingsModel
    /// It has closed and isn't needed any more: let go of it, because it takes a good deal of memory. The next one opens in the same place.
    var onClose = {}
    private static var last: (tab: SettingsView.Tab, frame: NSRect)?
    private static var first = SettingsView.Tab.general
    /// The next one opens with this tab.
    static func start(at tab: SettingsView.Tab) { if last == nil { first = tab } else { last?.tab = tab } }

    init(model: SettingsModel) {
        self.model = model
        super.init(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 620), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: true)
        title = "\(Build.name) Settings"
        isReleasedWhenClosed = false
        let view = NSHostingView(rootView: SettingsView(model: model, tab: Self.last?.tab ?? Self.first))
        view.sizingOptions = []  // The window decides, and the content scrolls.
        Look.dress(self, view)
        setContentSize(NSSize(width: Self.width, height: min(660, (NSScreen.main?.visibleFrame.height ?? 700) - 60)))
        contentMinSize = NSSize(width: Self.width, height: 300)
        contentMaxSize = NSSize(width: Self.width, height: 2000)
        collectionBehavior = .moveToActiveSpace
        if let last = Self.last { setFrame(last.frame, display: false) } else { center() }
    }

    override func close() {
        super.close()
        Self.last = (model.tab, frame)
        guard !model.isSigning else { return }  // That window belongs to this one.
        // Not now: the button that was clicked is still at work.
        DispatchQueue.main.async { [self] in if !isVisible { onClose() } }
    }

    func open() {
        model.refresh()
        NSApp.activate(ignoringOtherApps: true)
        makeKeyAndOrderFront(nil)
    }

    /// Back from Finder or System Settings: show what is true now.
    override func becomeKey() {
        super.becomeKey()
        model.refresh()
    }

    override func resignKey() {
        super.resignKey()
        model.stopRecording()
    }

    /// This app has no menu bar of its own, so Command-W needs help.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command, event.charactersIgnoringModifiers == "w" { performClose(nil); return true }
        return super.performKeyEquivalent(with: event)
    }
}
