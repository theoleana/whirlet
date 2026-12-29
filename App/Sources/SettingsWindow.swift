import AppKit
import ConverterCore
import ServiceManagement
import SwiftUI

final class SettingsModel: ObservableObject {
    let choices: [(kind: FileKind, options: [WheelOption])]
    private let settings: AppSettings
    private let login: LoginItem
    private let signatures: SignatureStore?
    private var signaturePad: SignaturePadWindow?
    private let updates: Updates?
    let watchedChoices: [(kind: FileKind, options: [WheelOption])]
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

    @Published private(set) var starred: Set<String> = []
    @Published private(set) var countsUses = true
    @Published private(set) var hasUses = false
    @Published private(set) var loginState = LoginItem.State.off
    @Published private(set) var loginProblem: String?
    /// Replaced in tests.
    var pickFolder: () -> URL? = { SettingsModel.askForFolder("Choose where Whirlet saves its results.") }
    var pickWatchedFolder: () -> URL? = { SettingsModel.askForFolder("Choose a folder. Whirlet converts new files in it by itself.") }

    init(catalog: Catalog, settings: AppSettings, login: LoginItem, signatures: SignatureStore? = nil, updates: Updates? = nil) {
        choices = catalog.choices
        watchedChoices = catalog.unattended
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
        starred = settings.starred
        countsUses = settings.countsUses
        hasUses = !settings.uses.isEmpty
        loginState = login.state
        hasSignature = signatures?.isThere ?? false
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

    var body: some View {
        Form {
            Section("General") {
                Toggle("Open at login", isOn: Binding(get: { model.loginState == .on || model.loginState == .needsApproval }, set: model.openAtLogin))
                    .disabled(model.loginState == .unavailable)
                if let words = loginWords { note(words, warning: model.loginState == .needsApproval || model.loginProblem != nil) }
                if model.loginState == .needsApproval {
                    Button("Open Login Items…") { SMAppService.openSystemSettingsLoginItems() }
                }
            }
            if model.canUpdate {
                Section("Updates") {
                    Toggle("Check for updates once a day", isOn: $model.updatesAutomatically)
                    Text("This asks GitHub for the newest version, and is the only thing \(Build.name) uses the internet for. You're asked before anything is installed.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("Save results") {
                Picker("Save results", selection: Binding(get: { model.saveFolder != nil }, set: { $0 ? model.chooseFolder() : model.saveBesideOriginals() })) {
                    Text("Next to the original").tag(false)
                    Text(model.saveFolder == nil ? "In one folder…" : "In one folder").tag(true)
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()
                if let folder = model.saveFolder {
                    HStack {
                        Label((folder.path as NSString).abbreviatingWithTildeInPath, systemImage: "folder").lineLimit(1).truncationMode(.middle)
                            .accessibilityLabel("Folder: \(folder.lastPathComponent)")
                        Spacer()
                        Button("Change…") { model.chooseFolder() }.accessibilityLabel("Change the folder for results")
                    }
                    if !model.isFolderUsable { note("This folder is missing or can't be written to. Until that's fixed, results go next to the original.", warning: true) }
                }
            }
            if model.hasSignature || model.signatureProblem != nil {
                Section("Signature") {
                    HStack {
                        note("Your signature is remembered on this Mac, for signing PDFs.", warning: false)
                        Spacer()
                        Button("Replace…") { model.replaceSignature() }.accessibilityLabel("Replace the remembered signature")
                        Button("Delete") { model.deleteSignature() }.accessibilityLabel("Delete the remembered signature")
                    }
                    if let problem = model.signatureProblem { note(problem, warning: true) }
                }
            }
            Section("Watched folder") {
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
                        Picker(kind.title, selection: Binding(get: { model.watchedOptions[kind] ?? "" }, set: { model.watch(kind, $0.isEmpty ? nil : $0) })) {
                            Text("Leave alone").tag("")
                            Divider()
                            ForEach(options, id: \.id) { Text($0.title).tag($0.id) }
                        }
                    }
                    note("Files you add from now on are converted by themselves. Originals stay as they are. Choices that ask something aren't listed.", warning: false)
                } else {
                    HStack {
                        note("Whirlet can convert whatever you put in a folder of your choice.", warning: false)
                        Spacer()
                        Button("Choose a Folder…") { model.chooseWatchedFolder() }
                    }
                }
            }
            Section("Order on the wheel") {
                note("Starred choices come first. With many choices, they get their own Favourites group.", warning: false)
                Toggle("Then put the ones I use most first", isOn: Binding(get: { model.countsUses }, set: model.countUses))
                HStack {
                    note("Counted on this Mac only. The order changes when Whirlet starts, not while you work.", warning: false)
                    Spacer()
                    Button("Reset") { model.forgetUses() }.disabled(!model.hasUses).accessibilityLabel("Reset the counts")
                }
            }
            Section {
                ForEach(model.choices, id: \.kind) { choice in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(choice.kind.title).font(.headline).accessibilityAddTraits(.isHeader)
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: 3), alignment: .leading, spacing: 6) {
                            ForEach(choice.options, id: \.id) { option in
                                HStack(spacing: 4) {
                                    star(option)
                                    Toggle(option.title, isOn: Binding(get: { model.isShown(option, for: choice.kind) }, set: { model.show(option, for: choice.kind, $0) }))
                                        .toggleStyle(.checkbox)
                                        .accessibilityLabel("\(option.title) for \(choice.kind.title)")
                                }
                            }
                        }
                        if choice.options.allSatisfy({ !model.isShown($0, for: choice.kind) }) { note("The wheel won't open for these.", warning: true) }
                    }
                    .padding(.vertical, 2)
                }
                HStack {
                    Spacer()
                    Button("Show Everything") { model.showEverything() }.disabled(model.hidden.keys.isEmpty)
                }
            } header: { Text("Choices on the wheel") }
        }
        .formStyle(.grouped)
        .frame(width: 520)
    }

    private func star(_ option: WheelOption) -> some View {
        let isStarred = model.starred.contains(option.id)
        return Button { model.star(option, !isStarred) } label: {
            Image(systemName: isStarred ? "star.fill" : "star").foregroundStyle(isStarred ? AnyShapeStyle(.yellow) : AnyShapeStyle(.tertiary))
        }
        .buttonStyle(.plain)
        .help(isStarred ? "Remove the star" : "Put it first on the wheel")
        .accessibilityLabel("\(option.title) is a favourite")
        .accessibilityAddTraits(isStarred ? .isSelected : [])
    }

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

final class SettingsWindow: NSWindow {
    private let model: SettingsModel

    init(model: SettingsModel) {
        self.model = model
        super.init(contentRect: NSRect(x: 0, y: 0, width: 520, height: 620), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: true)
        title = "\(Build.name) Settings"
        isReleasedWhenClosed = false
        contentViewController = NSHostingController(rootView: SettingsView(model: model))
        setContentSize(NSSize(width: 520, height: min(660, (NSScreen.main?.visibleFrame.height ?? 700) - 60)))
        contentMinSize = NSSize(width: 520, height: 300)
        contentMaxSize = NSSize(width: 520, height: 2000)
        collectionBehavior = .moveToActiveSpace
        center()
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

    /// This app has no menu bar of its own, so Command-W needs help.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command, event.charactersIgnoringModifiers == "w" { performClose(nil); return true }
        return super.performKeyEquivalent(with: event)
    }
}
