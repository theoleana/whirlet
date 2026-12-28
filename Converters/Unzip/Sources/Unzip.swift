import ConverterCore
import Foundation

public let converters: [any Converter] = [Unzip()]

/// Unpacks archives into a new folder. The archive stays as it is.
struct Unzip: FileConverter {
    let info = ConverterInfo(
        id: "unzip", option: WheelOption(id: "unzip", title: "Unzip", symbol: "arrow.up.bin", order: 380, failureTitle: "Couldn't unpack {files}"),
        accepts: ["zip", "7z", "rar", "tar", "gz", "tgz", "bz2", "tbz", "tbz2", "xz", "txz"], produces: ["folder"], tools: [SevenZip.tool, SevenZip.sandbox])

    /// The limits below are for archives made to fill the disk. Real ones stay far away from them.
    static let mostItems = 500_000
    static let mostTimes = 1000
    static let alwaysFine = 1_000_000_000

    func input(for files: [URL]) throws -> InputRequest? {
        // Damaged files are reported later, so that the others still work.
        let locked = files.filter { (try? Listing($0, job: Job()))?.isLocked == true }
        guard !locked.isEmpty else { return nil }
        return .password(title: "Type the password", hint: locked.count == 1 ? "“\(locked[0].lastPathComponent)” is locked." : "It is used for all \(locked.count) locked archives.", button: "Unzip") { password in
            guard let wrong = locked.first(where: { !Self.opens($0, with: password) }) else { return nil }
            return locked.count == 1 ? "That password isn't right." : "That password doesn't open “\(wrong.lastPathComponent)”. If they have different passwords, drop them separately."
        }
    }

    /// Tries the password on the smallest locked file inside.
    static func opens(_ file: URL, with password: Secret) -> Bool {
        let job = Job()
        guard let listing = try? Listing(file, password: password, job: job), !listing.needsPassword else { return false }
        guard let smallest = listing.entries.filter({ $0.isLocked && !$0.isFolder }).min(by: { ($0.size ?? .max) < ($1.size ?? .max) }) else { return true }
        let passes = try? job.withTemporaryFolder { temporary -> Bool in
            // In a file, because macOS rewrites accents in a tool's arguments, and the name would then match nothing.
            let name = temporary.appendingPathComponent("name")
            try Data((smallest.path + "\n").utf8).write(to: name)
            // -spd: the name is a name, even with a * in it. Without a match nothing is tested, yet 7-Zip is content: then test everything.
            for only in [["-spd", "-scsUTF-8", "-i@\(name.path)"], []] {
                let result = try SevenZip.run(["t"] + only + ["--", file.path], work: URL(fileURLWithPath: "/private/var/empty"), password: password, timeout: 600, job: job)
                guard result.status == 0 else { return false }
                if !String(decoding: result.output, as: UTF8.self).contains("No files to process") { return true }
            }
            return false
        }
        return passes == true
    }

    func convert(_ file: URL, job: Job) throws -> Output {
        let packed = try FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int ?? 0
        guard packed > 0 else { throw ConversionError.empty }
        return try job.withTemporaryFolder { temporary in
            // As the sandbox sees it: /var is a link.
            let work = temporary.realPath, free = Self.freeSpace(work)
            var listing = try Listing(file, job: job), password: Secret?
            if listing.isLocked {
                password = try job.password()
                if listing.needsPassword { listing = try Listing(file, password: password, job: job) }
                if listing.needsPassword { throw ConversionError.wrongArchivePassword }
            }
            var target = work.appendingPathComponent("1")
            try unpack(file, listing, packed: packed, free: free, into: target, password, job)

            // photos.tar.gz holds one file, photos.tar, which holds the photos.
            if ["gzip", "bzip2", "xz"].contains(listing.type), let inner = try Self.items(target).first, inner.pathExtension.lowercased() == "tar" || ["tgz", "tbz", "tbz2", "txz"].contains(file.pathExtension.lowercased()) {
                target = work.appendingPathComponent("2")
                try unpack(inner, Listing(inner, job: job), packed: packed, free: free, into: target, nil, job)
                try FileManager.default.removeItem(at: inner)
            }

            let items = try Self.items(target)
            guard let first = items.first else { throw ConversionError.emptyArchive }
            // If everything is in one folder already, that folder is the result.
            let isFolder = try first.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            let whole = items.count == 1 && isFolder.isDirectory == true && isFolder.isSymbolicLink != true
            var name = file.baseName
            if name.lowercased().hasSuffix(".tar") { name = String(name.dropLast(4)) }
            job.report(nil, "Saving the files")
            return try job.saveFolder(copying: whole ? first : target, in: file.deletingLastPathComponent(), name: whole ? first.lastPathComponent : name)
        }
    }

    private func unpack(_ file: URL, _ listing: Listing, packed: Int, free: Int, into target: URL, _ password: Secret?, _ job: Job) throws {
        guard !listing.leadsOutside else { throw ConversionError.leadsOutside }
        // The files are on the disk twice for a moment, and the Mac needs some room itself.
        let room = max(0, (free - 2_000_000_000) / 2), believable = max(Self.alwaysFine, packed.multipliedReportingOverflow(by: Self.mostTimes).overflow ? .max : packed * Self.mostTimes)
        var total = 0
        for entry in listing.entries {
            let (sum, overflow) = total.addingReportingOverflow(max(0, entry.size ?? 0))
            total = overflow ? .max : sum
        }
        guard total <= believable, listing.entries.count <= Self.mostItems else { throw ConversionError.hugeArchive }
        guard total <= room else { throw ConversionError.noRoom }

        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        // -aou keeps both of two files with the same name. The Mac's own notes in __MACOSX are of no use outside Finder.
        // -snl-: links are left out, wherever they lead.
        let result = try SevenZip.run(["x", "-y", "-aou", "-snl-", "-bsp1", "-bso0", "-xr!__MACOSX", "-xr!.DS_Store", "-o\(target.path)", "--", file.path],
                                      work: target, largest: min(room, believable), password: password, timeout: 4 * 3600, job: job) { line in
            if let match = line.firstMatch(of: #/(\d{1,3})%/#), let done = Double(match.1) { job.report(done / 100, "Unpacking") }
        }
        // 25: the system stopped it at the size limit. Names and sizes in an archive can lie, so check again below.
        if result.status == 25 || result.status == 153 { throw room < believable ? ConversionError.noRoom : ConversionError.hugeArchive }
        let errors = String(decoding: result.errors + result.output, as: UTF8.self)
        if errors.contains("Wrong password") { throw ConversionError.wrongArchivePassword }
        if errors.contains("Unsupported Method") { throw ConversionError.unknownMethod }
        guard result.status <= 1 else { throw ConversionError.damaged }
    }

    private static func items(_ folder: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey])
    }

    private static func freeSpace(_ folder: URL) -> Int {
        Int((try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage ?? 0)
    }
}

extension URL {
    var realPath: URL {
        guard let path = realpath(path, nil) else { return self }
        defer { free(path) }
        return URL(fileURLWithPath: String(cString: path), isDirectory: true)
    }
}

extension ConversionError {
    static let wrongArchivePassword = ConversionError("the password isn't right")
    static let emptyArchive = ConversionError("there is nothing in it")
    static let leadsOutside = ConversionError("it tries to put files outside its own folder, which safe archives never do, so I left it alone")
    static let hugeArchive = ConversionError("it would unpack to an enormous size, which looks like a trick to fill the disk, so I left it alone")
    static let noRoom = ConversionError("there isn't enough free space on this Mac to unpack it")
    static let unknownMethod = ConversionError("it's packed in a way I can't read")
}
