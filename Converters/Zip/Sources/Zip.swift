import ConverterCore
import Foundation

public let converters: [any Converter] = [Zip()]

/// Packs any files and folders into one ZIP file, locked with a password if the owner types one.
struct Zip: CombiningConverter {
    static let tool = Tool.bundled(folder: "Zip", name: "7zz", path: "7zz")
    static let sandbox = Tool.system("/usr/bin/sandbox-exec")

    let info = ConverterInfo(
        id: "zip", option: WheelOption(id: "zip", title: "Zip", symbol: "doc.zipper", order: 390, failureTitle: "Couldn't zip {files}", group: .tools, combinedVerb: "Zipped"),
        accepts: [], produces: ["zip"], tools: [Self.tool, Self.sandbox], acceptsAnyFile: true, acceptsFolders: true)
    let minimumFiles = 1

    /// It may read what it packs, but write only to the temporary folder.
    private static let rules = """
        (version 1)
        (allow default)
        (deny network*)
        (deny file-write*)
        (allow file-write* (subpath (param "WORK")) (literal "/dev/null") (literal "/dev/tty"))
        """

    func input(for files: [URL]) throws -> InputRequest? {
        .password(title: "Add a password?", hint: "Leave empty for no password. With one, file names can still be seen.", confirm: true, button: "Zip", optional: true) { password in
            Self.problem(with: password.reveal())
        }
    }

    /// ZIP programs disagree about other letters, so such a password might not open the file elsewhere.
    static func problem(with password: String) -> String? {
        if !password.allSatisfy({ $0.isASCII && !$0.isNewline }) { return "Use only English letters, digits and signs, so that it opens everywhere." }
        return password.utf8.count > 99 ? "Use 99 characters at most." : nil
    }

    func combine(_ files: [URL], job: Job) -> [ConversionResult] {
        var good: [URL] = [], problems: [ConversionResult] = [], names: Set<String> = []
        for file in files {
            let outcome = ConversionError.catching { () -> Output in
                try Inputs.check(file, allowingFolders: true)
                // The Mac's disk usually doesn't tell a.txt from A.txt, and nor does Windows.
                guard names.insert(file.lastPathComponent.precomposedStringWithCanonicalMapping.lowercased()).inserted else { throw ConversionError.sameName }
                return Output(url: file)
            }
            if case .failure = outcome { problems.append(ConversionResult(source: file, outcome: outcome)) } else { good.append(file) }
        }
        guard let first = good.first else { return problems }
        return [ConversionResult(source: first, outcome: ConversionError.catching { try pack(good, job) })] + problems
    }

    private func pack(_ files: [URL], _ job: Job) throws -> Output {
        let password = job.optionalPassword(), program = try Self.tool.locate(), sandbox = try Self.sandbox.locate()
        if let problem = password.flatMap({ Self.problem(with: $0.reveal()) }) { throw ConversionError(problem) }
        return try job.withTemporaryFolder { temporary in
            // As the sandbox sees it: /var is a link.
            let work = temporary.realPath, target = work.appendingPathComponent("packed.zip")
            // -spd: a * in a name is only a letter. -snl: links inside folders stay links, as apps need them.
            // -p without a password after it: 7-Zip asks for one on standard input, where no other program can see it.
            let result = try job.run(sandbox, ["-D", "WORK=\(work.path)", "-p", Self.rules, program.path, "a", "-tzip", "-spd", "-snl", "-bsp1", "-bso0", "-xr!.DS_Store", "-xr!__MACOSX"]
                                     + (password == nil ? [] : ["-mem=AES256", "-p"])
                                     + ["--", target.path] + files.map { $0.resolvingSymlinksInPath().path },
                                     in: work, environment: ["LC_ALL": "en_US.UTF-8"], timeout: 6 * 3600, stdin: password.map { Data(($0.reveal() + "\n").utf8) }) { line in
                if let match = line.firstMatch(of: #/(\d{1,3})%/#), let done = Double(match.1) { job.report(done / 100, "Zipping") }
            }
            let messages = String(decoding: result.errors + result.output, as: UTF8.self)
            if messages.contains("No space left") { throw ConversionError.cannotWrite("there isn't enough free space") }
            // 1 means that something was left out. A ZIP file that looks complete but isn't would be worse than none.
            guard result.status == 0, FileManager.default.fileExists(atPath: target.path) else { throw ConversionError.notEverything }
            if password != nil { try checkIsLocked(target) }
            job.report(nil, "Saving the ZIP file")
            let name = files.count == 1 ? files[0].baseName : "Archive"
            let url = try job.save(fileAt: target, in: files[0].deletingLastPathComponent(), name: name, type: "zip")
            return Output(url: url, note: password == nil ? nil : "Locked with your password")
        }
    }

    /// Never hand out a file as locked that isn't. Every file in a ZIP has a mark for it, near its name.
    private func checkIsLocked(_ file: URL) throws {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        let size = try handle.seekToEnd()
        // The list of contents is at the end; this is about its first entries, and the start of the file.
        try handle.seek(toOffset: 0)
        guard size > 30, let start = try handle.read(upToCount: 30) else { throw ConversionError.notLocked }
        var offset: UInt64 = 0, header = start
        // Folders and empty files have nothing to lock, so look for the first entry with contents.
        while header.count == 30, header.starts(with: [0x50, 0x4B, 3, 4]) {
            func number(_ at: Int, _ size: Int) -> UInt64 { (0..<size).reduce(0) { $0 | UInt64(header[header.startIndex + at + $1]) << (8 * UInt64($1)) } }
            if number(6, 2) & 1 == 1 { return }
            guard number(18, 4) == 0, number(6, 2) & 8 == 0 else { throw ConversionError.notLocked }
            offset += 30 + number(26, 2) + number(28, 2)
            try handle.seek(toOffset: offset)
            header = try handle.read(upToCount: 30) ?? Data()
        }
    }
}

extension URL {
    fileprivate var realPath: URL {
        guard let path = realpath(path, nil) else { return self }
        defer { free(path) }
        return URL(fileURLWithPath: String(cString: path), isDirectory: true)
    }
}

extension ConversionError {
    static let sameName = ConversionError("another item in this drop has the same name")
    static let notEverything = ConversionError("some of the files couldn't be read, so I made no ZIP file")
    static let notLocked = ConversionError("the password didn't take, so I made no ZIP file")
}
