import CryptoKit
import Foundation

/// A free program that some options need and that Whirlet can fetch, after asking. Version, address, size and checksum are
/// fixed here, so a newer version only ever comes with a new version of Whirlet.
public struct Download: Sendable, Equatable {
    /// Lower-case and stable; also the start of its folder's name.
    public let id: String
    public let name: String
    public let maker: String
    /// What it is for, to go after "It ".
    public let purpose: String
    public let version: String
    public let address: URL
    public let bytes: Int64
    public let installedBytes: Int64
    let sha256: String
    /// The folder (or app, in a disk image) inside the download that becomes the program's folder.
    let root: String
    /// Where the programs are inside `root`.
    let programs: String
    /// The program that shows whether a copy is there.
    let main: String
    /// Folders where the owner's own copy may be. That is always used first.
    let own: [String]
    /// The maker's Apple developer team, and what must carry its signature and Apple's notarization.
    let team: String
    let signed: [String]

    /// Its folder, if Whirlet has downloaded it.
    var tree: URL? {
        let folder = Downloads.folder.appendingPathComponent("\(id)-\(version)")
        return FileManager.default.isExecutableFile(atPath: folder.appendingPathComponent(programs).appendingPathComponent(main).path) ? folder : nil
    }

    /// The folder with its programs: in the owner's own copy, or else in Whirlet's. `tree` is set only for Whirlet's.
    public func find() -> (programs: URL, tree: URL?)? {
        let hidesOwn = ProcessInfo.processInfo.environment["FC_HIDE_OWN_PROGRAMS"] != nil  // For trying out the downloads.
        if !hidesOwn, let folder = own.first(where: { FileManager.default.isExecutableFile(atPath: "\($0)/\(main)") }) {
            return (URL(fileURLWithPath: folder, isDirectory: true), nil)
        }
        return tree.map { ($0.appendingPathComponent(programs, isDirectory: true), $0) }
    }
}

/// Where Whirlet keeps the programs it downloaded.
public enum Downloads {
    public static var folder: URL = {
        if let folder = ProcessInfo.processInfo.environment["FC_DOWNLOADS_DIR"] { return URL(fileURLWithPath: folder, isDirectory: true) }
        return URL.applicationSupportDirectory.appendingPathComponent("Whirlet/Programs", isDirectory: true)
    }()

    public struct Installed: Equatable, Sendable {
        public let program: Download
        public let version: String
        public let folder: URL
    }

    /// What was downloaded, older versions included.
    public static func installed(_ known: [Download]) -> [Installed] {
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
        return names.compactMap { name in
            known.first { name.hasPrefix("\($0.id)-") }.map { Installed(program: $0, version: String(name.dropFirst($0.id.count + 1)), folder: folder.appendingPathComponent(name)) }
        }
    }

    /// Deletes a program that Whirlet downloaded. Moved aside first, so half a program is never found.
    public static func remove(_ installed: Installed) throws {
        let aside = folder.appendingPathComponent(".removed-\(UUID().uuidString)")
        try FileManager.default.moveItem(at: installed.folder, to: aside)
        try FileManager.default.removeItem(at: aside)
    }
}

/// Downloads, checks and unpacks programs. Only call it after the owner agreed.
public final class Installer: @unchecked Sendable {
    public static let shared = Installer()

    private let guardian = NSLock()
    private var locks: [String: NSLock] = [:]
    private var busy: Set<String> = []
    /// Free space in a folder. Replaced in tests.
    var space: (URL) -> Int64 = { folder in
        (try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage ?? .max
    }
    /// Throws unless the unpacked program is signed as expected. Replaced in tests.
    var checkSignature: (Download, URL, Job) throws -> Void = Installer.checkSignature

    init() {}

    public func isInstalling(_ program: Download) -> Bool { guardian.withLock { busy.contains(program.id) } }

    /// Returns when the program is ready. A second call for the same program waits for the first.
    public func install(_ program: Download, job: Job) throws {
        let lock = guardian.withLock { () -> NSLock in
            let lock = locks[program.id] ?? NSLock()
            locks[program.id] = lock
            return lock
        }
        while !lock.lock(before: Date().addingTimeInterval(0.2)) {
            if job.isCancelled { throw ConversionError.cancelled }
            job.report(nil, "Waiting for \(program.name)")
        }
        guardian.withLock { _ = busy.insert(program.id) }
        defer {
            guardian.withLock { _ = busy.remove(program.id) }
            lock.unlock()
        }
        guard program.find() == nil else { return }
        do { try fetch(program, job) } catch let error as ConversionError {
            throw job.isCancelled ? .cancelled : error
        } catch {
            if job.isCancelled { throw ConversionError.cancelled }
            throw (error as? CocoaError)?.code == .fileWriteOutOfSpace ? ConversionError.noSpace(program) : ConversionError.notInstalled(program, error.localizedDescription)
        }
    }

    private func fetch(_ program: Download, _ job: Job) throws {
        let files = FileManager.default, folder = Downloads.folder
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        tidy(folder)
        // Beside its final place, so that moving it there is one step.
        let temporary = folder.appendingPathComponent(".incoming-\(UUID().uuidString)")
        guard space(folder) > program.bytes + program.installedBytes + 100_000_000 else { throw ConversionError.noSpace(program) }
        try files.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: temporary) }

        let archive = temporary.appendingPathComponent("download.\(program.address.pathExtension)")
        try Transfer(program, to: archive, job).run()
        job.report(nil, "Unpacking \(program.name)")
        let unpacked = temporary.appendingPathComponent("unpacked")
        try files.createDirectory(at: unpacked, withIntermediateDirectories: true)
        if archive.pathExtension == "dmg" { try copy(program, from: archive, to: unpacked, temporary, job) } else { try unpack(program, archive, to: unpacked, job) }
        let tree = unpacked.appendingPathComponent(program.root)
        try Self.checkLinks(in: tree, program)
        guard files.isExecutableFile(atPath: tree.appendingPathComponent(program.programs).appendingPathComponent(program.main).path) else { throw ConversionError.wrongDownload(program) }
        job.report(nil, "Checking \(program.name)")
        try checkSignature(program, tree, job)
        if job.isCancelled { throw ConversionError.cancelled }
        let final = folder.appendingPathComponent("\(program.id)-\(program.version)")
        if files.fileExists(atPath: final.path) { try files.removeItem(at: final) }  // Incomplete, or find() would have seen it.
        try files.moveItem(at: tree, to: final)
        for old in Downloads.installed([program]) where old.version != program.version { try? Downloads.remove(old) }
    }

    /// What a crash may have left. Younger ones may belong to another copy of the app.
    private func tidy(_ folder: URL) {
        let items = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for item in items where item.lastPathComponent.hasPrefix(".incoming-") || item.lastPathComponent.hasPrefix(".removed-") {
            let date = (try? item.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .now
            if date < Date().addingTimeInterval(-86400) { try? FileManager.default.removeItem(at: item) }
        }
    }

    private func unpack(_ program: Download, _ archive: URL, to folder: URL, _ job: Job) throws {
        let tar = URL(fileURLWithPath: "/usr/bin/tar")
        let list = try job.run(tar, ["-tf", archive.path], timeout: 600)
        guard list.status == 0 else { throw ConversionError.wrongDownload(program) }
        for name in String(decoding: list.output, as: UTF8.self).split(separator: "\n") where name.hasPrefix("/") || name.split(separator: "/").contains("..") {
            throw ConversionError.wrongDownload(program)
        }
        // Without -P, tar also refuses to write through links.
        let result = try job.run(tar, ["-xf", archive.path, "-C", folder.path], timeout: 1200)
        guard result.status == 0 else {
            throw String(decoding: result.errors, as: UTF8.self).contains("No space left") ? ConversionError.noSpace(program) : ConversionError.wrongDownload(program)
        }
    }

    /// The app in a disk image, copied under a name without ".app", so that macOS doesn't offer it for opening documents.
    private func copy(_ program: Download, from image: URL, to folder: URL, _ temporary: URL, _ job: Job) throws {
        let disk = URL(fileURLWithPath: "/usr/bin/hdiutil"), place = temporary.appendingPathComponent("disk")
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        defer { _ = try? Job().run(disk, ["detach", place.path, "-force", "-quiet"], timeout: 60) }  // Also after Cancel.
        guard try job.run(disk, ["attach", image.path, "-nobrowse", "-readonly", "-noautoopen", "-quiet", "-mountpoint", place.path], timeout: 300).status == 0
        else { throw ConversionError.wrongDownload(program) }
        let result = try job.run(URL(fileURLWithPath: "/usr/bin/ditto"), [place.appendingPathComponent("\(program.root).app").path, folder.appendingPathComponent(program.root).path], timeout: 1200)
        guard result.status == 0 else {
            throw String(decoding: result.errors, as: UTF8.self).contains("No space left") ? ConversionError.noSpace(program) : ConversionError.wrongDownload(program)
        }
    }

    /// No link may lead out of the program's folder.
    static func checkLinks(in tree: URL, _ program: Download) throws {
        guard let base = realpath(tree.path, nil).map({ path in defer { free(path) }; return String(cString: path) }),
              let items = FileManager.default.enumerator(at: tree, includingPropertiesForKeys: [.isSymbolicLinkKey]) else { throw ConversionError.wrongDownload(program) }
        for case let item as URL in items where (try? item.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true {
            let target = try FileManager.default.destinationOfSymbolicLink(atPath: item.path)
            var parts = target.hasPrefix("/") ? [] : Array(item.deletingLastPathComponent().standardizedFileURL.pathComponents.dropFirst(tree.standardizedFileURL.pathComponents.count))
            var escapes = target.hasPrefix("/")
            for part in target.split(separator: "/") where part != "." {
                if part != ".." { parts.append(String(part)) } else if parts.isEmpty { escapes = true } else { parts.removeLast() }
            }
            // Links to links: where it really ends, if it leads anywhere.
            if let end = realpath(item.path, nil) {
                defer { free(end) }
                let path = String(cString: end)
                if path != base, !path.hasPrefix(base + "/") { escapes = true }
            }
            if escapes { throw ConversionError.wrongDownload(program) }
        }
    }

    /// The maker's own signature, and Apple's word that it was checked.
    private static func checkSignature(_ program: Download, _ tree: URL, _ job: Job) throws {
        let rule = "=notarized and anchor apple generic and certificate leaf[subject.OU] = \"\(program.team)\""
        for path in program.signed {
            let item = path.isEmpty ? tree : tree.appendingPathComponent(path)
            let result = try job.run(URL(fileURLWithPath: "/usr/bin/codesign"), ["--verify", "--strict", "--check-notarization", "-R", rule, item.path], timeout: 600)
            guard result.status == 0 else { throw ConversionError.untrusted(program) }
        }
    }
}

/// One download to a file, checked against its size and checksum on the way. Says nothing about the user or this Mac.
private final class Transfer: NSObject, URLSessionDataDelegate {
    private let program: Download, file: URL, job: Job
    private let done = DispatchSemaphore(value: 0)
    private var handle: FileHandle?
    private var checksum = SHA256(), received: Int64 = 0
    private var failure: Error?
    private var isAnswered = false

    init(_ program: Download, to file: URL, _ job: Job) { (self.program, self.file, self.job) = (program, file, job) }

    /// HTTPS only. Tests use a server on this Mac.
    private static func isAllowed(_ url: URL?) -> Bool { url?.scheme == "https" || (url?.scheme == "http" && url?.host == "127.0.0.1") }

    func run() throws {
        guard Self.isAllowed(program.address) else { throw ConversionError.wrongDownload(program) }
        FileManager.default.createFile(atPath: file.path, contents: nil)
        handle = try FileHandle(forWritingTo: file)
        defer { try? handle?.close() }
        let settings = URLSessionConfiguration.ephemeral
        settings.httpAdditionalHeaders = ["User-Agent": "Whirlet", "Accept-Language": "en"]
        settings.httpShouldSetCookies = false
        settings.timeoutIntervalForRequest = 30
        settings.timeoutIntervalForResource = 6 * 3600
        let session = URLSession(configuration: settings, delegate: self, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        job.report(0, "Downloading \(program.name)")
        let task = session.dataTask(with: program.address)
        job.whileCancellable(stop: { task.cancel() }) {
            task.resume()
            done.wait()
        }
        if job.isCancelled { throw ConversionError.cancelled }
        if let failure { throw failure }
        guard received == program.bytes else { throw ConversionError.cutOff(program) }
        guard checksum.finalize().map({ String(format: "%02x", $0) }).joined() == program.sha256 else { throw ConversionError.wrongDownload(program) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(Self.isAllowed(request.url) ? request : nil)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            failure = ConversionError.sourceDown(program)
            return completionHandler(.cancel)
        }
        isAnswered = true
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard failure == nil else { return }
        received += Int64(data.count)
        guard received <= program.bytes else {
            failure = ConversionError.wrongDownload(program)
            return dataTask.cancel()
        }
        checksum.update(data: data)
        do { try handle?.write(contentsOf: data) } catch {
            failure = error
            return dataTask.cancel()
        }
        job.report(Double(received) / Double(program.bytes), "Downloading \(program.name): \(Download.words(received)) of \(Download.words(program.bytes))")
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if failure == nil, let error = error as? URLError {
            switch error.code {
            case .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff: failure = ConversionError.offline(program)
            case .networkConnectionLost: failure = ConversionError.cutOff(program)
            // Once the website has answered well, whatever goes wrong is the connection, even before the first data arrived.
            default: failure = isAnswered ? ConversionError.cutOff(program) : ConversionError.sourceDown(program)
            }
        }
        done.signal()
    }
}

extension Download {
    /// Whole megabytes, which is precise enough.
    public static func words(_ bytes: Int64) -> String { "\(max(1, (bytes + 500_000) / 1_000_000)) MB" }
}

extension ConversionError {
    private static func failed(_ program: Download, _ why: String) -> ConversionError { .init("\(program.name) wasn't installed: \(why)") }
    static func offline(_ program: Download) -> ConversionError { failed(program, "this Mac is offline. Connect to the internet and try again") }
    static func sourceDown(_ program: Download) -> ConversionError { failed(program, "\(program.address.host ?? "the website") didn't answer as expected. Try again later") }
    static func cutOff(_ program: Download) -> ConversionError { failed(program, "the connection was lost. Try again") }
    static func noSpace(_ program: Download) -> ConversionError { failed(program, "there isn't enough free space. It needs about \(Download.words(program.bytes + program.installedBytes + 100_000_000)) while installing") }
    static func wrongDownload(_ program: Download) -> ConversionError { failed(program, "the download isn't what Whirlet expected, so it was thrown away") }
    static func untrusted(_ program: Download) -> ConversionError { failed(program, "its maker's signature couldn't be confirmed with Apple, so it was thrown away. Check the internet connection and try again") }
    static func notInstalled(_ program: Download, _ why: String) -> ConversionError { failed(program, why) }
}
