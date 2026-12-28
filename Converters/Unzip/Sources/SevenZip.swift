import ConverterCore
import Foundation

/// Runs 7-Zip inside macOS's own sandbox: whatever an archive contains, it can write only to one folder, and has no network.
struct SevenZip {
    static let tool = Tool.bundled(folder: "Unzip", name: "7zz", path: "7zz")
    static let sandbox = Tool.system("/usr/bin/sandbox-exec")

    private static let rules = """
        (version 1)
        (allow default)
        (deny network*)
        (deny file-write*)
        (allow file-write* (subpath (param "WORK")) (literal "/dev/null") (literal "/dev/tty"))
        """

    /// `work` is the only folder it may write to. No file may grow beyond `largest` bytes; the system itself stops it there.
    /// The password goes in through standard input, where no other program can see it.
    static func run(_ arguments: [String], work: URL, largest: Int = 0, password: Secret? = nil, timeout: TimeInterval, job: Job,
                    lines: ((String) -> Void)? = nil) throws -> Job.ToolResult {
        let program = try tool.locate()
        return try job.run(sandbox.locate(), ["-D", "WORK=\(work.path)", "-p", rules, "/bin/sh", "-c", "ulimit -f \"$1\"; shift; exec \"$@\"", "sh", "\(largest / 1024 + 1)", program.path] + arguments,
                           environment: ["LC_ALL": "en_US.UTF-8"], timeout: timeout, stdin: password.map { Data(($0.reveal() + "\n").utf8) }, lines: lines)
    }
}

/// What 7-Zip says is in an archive.
struct Listing {
    struct Entry { var path = "", size: Int?, isFolder = false, isLocked = false }

    private(set) var entries: [Entry] = []
    private(set) var type = ""
    /// Even the names are hidden without the password.
    private(set) var needsPassword = false

    init(_ file: URL, password: Secret? = nil, job: Job) throws {
        let result = try SevenZip.run(["l", "-slt", "--", file.path], work: URL(fileURLWithPath: "/private/var/empty"), password: password, timeout: 120, job: job)
        let text = String(decoding: result.output, as: UTF8.self)
        guard result.status <= 1 else {
            needsPassword = text.contains("Enter password") || (text + String(decoding: result.errors, as: UTF8.self)).contains("Wrong password")
            if needsPassword { return }
            throw ConversionError.damaged
        }
        let parts = text.components(separatedBy: "\n----------\n")
        type = parts[0].components(separatedBy: "\n").last { $0.hasPrefix("Type = ") }.map { String($0.dropFirst(7)) } ?? ""
        for block in parts.dropFirst().joined(separator: "\n").components(separatedBy: "\n\n") {
            var entry = Entry()
            for line in block.components(separatedBy: "\n") {
                guard let mark = line.range(of: " =") else { continue }
                let value = line[mark.upperBound...].drop { $0 == " " }
                switch line[..<mark.lowerBound] {
                case "Path": entry.path = String(value)
                case "Size": entry.size = Int(value)
                case "Folder": entry.isFolder = value == "+"
                case "Attributes": if value.hasPrefix("D") { entry.isFolder = true }
                case "Encrypted": entry.isLocked = value == "+"
                default: break
                }
            }
            if !entry.path.isEmpty { entries.append(entry) }
        }
    }

    var isLocked: Bool { needsPassword || entries.contains(where: \.isLocked) }
    /// True if an item wants to land outside the folder it is unpacked to.
    var leadsOutside: Bool {
        entries.contains { entry in
            entry.path.hasPrefix("/") || entry.path.hasPrefix("\\") || entry.path.split(whereSeparator: { $0 == "/" || $0 == "\\" }).contains("..")
        }
    }
}
