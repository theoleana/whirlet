import ConverterCore
import Foundation

public let converters: [any Converter] = [
    MarkdownToOffice(id: "markdown-to-word", type: "docx", option: WheelOption(id: "word", title: "Word", symbol: "doc.text", order: 350, makes: "docx")),
    MarkdownToOffice(id: "markdown-to-powerpoint", type: "pptx", option: WheelOption(id: "powerpoint", title: "PowerPoint", symbol: "play.rectangle", order: 355, makes: "pptx")),
    OfficeToMarkdown(),
]

struct MarkdownToOffice: FileConverter {
    let info: ConverterInfo
    let type: String

    init(id: String, type: String, option: WheelOption) {
        self.type = type
        info = ConverterInfo(id: id, option: option, accepts: ["md", "markdown"], produces: [type], tools: [Pandoc.sandbox])
    }

    func convert(_ file: URL, job: Job) throws -> Output {
        let text = try Self.read(file)
        return try job.withTemporaryFolder { temporary in
            let pandoc = try Pandoc(temporary), source = pandoc.work.appendingPathComponent("in.md"), made = pandoc.work.appendingPathComponent("out.\(type)")
            try Data(text.utf8).write(to: source)
            var arguments = ["-f", "gfm", source.path, "-t", type, "-o", made.path] + (try pandoc.filter("pictures", Filters.pictures))
            if type == "pptx" { arguments += ["--slide-level=2"] + (try pandoc.filter("slides", Filters.slides)) }
            // Pictures are looked up from the folder the document is in.
            let said = try pandoc.run(arguments, in: file.deletingLastPathComponent(), job: job).errors
            let missing = String(decoding: said, as: UTF8.self).components(separatedBy: Filters.missing).count - 1
            return Output(url: try job.save(fileAt: made, in: file.deletingLastPathComponent(), name: file.baseName, type: type),
                          note: missing == 0 ? nil : "\(missing) \(missing == 1 ? "picture" : "pictures") left out: online or not found")
        }
    }

    static func read(_ file: URL) throws -> String {
        let data = try Data(contentsOf: file)
        guard !data.isEmpty else { throw ConversionError.empty }
        let wide = data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF])
        guard wide || !data.contains(0), let text = wide ? String(data: data, encoding: .utf16) : String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252)
        else { throw ConversionError.damaged }
        guard text.contains(where: { !$0.isWhitespace && $0 != "\u{FEFF}" }) else { throw ConversionError.empty }
        return text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
    }
}

/// One .md file, or a folder with the .md file and its pictures, as for PDFs.
struct OfficeToMarkdown: FileConverter {
    let info = ConverterInfo(
        id: "office-to-markdown", option: WheelOption(id: "markdown", title: "Markdown", symbol: "number.square", order: 360, makes: "md"),
        accepts: ["docx", "pptx"], produces: ["md", "png", "jpg"], tools: [Pandoc.sandbox])

    func convert(_ file: URL, job: Job) throws -> Output {
        let data = try Data(contentsOf: file, options: .mappedIfSafe)
        guard !data.isEmpty else { throw ConversionError.empty }
        // Office wraps locked files in its older format.
        if data.range(of: "EncryptedPackage".data(using: .utf16LittleEndian)!) != nil, data.starts(with: [0xD0, 0xCF]) { throw ConversionError.passwordProtected }
        guard data.starts(with: [0x50, 0x4B]) else { throw ConversionError.damaged }
        return try job.withTemporaryFolder { temporary in
            let pandoc = try Pandoc(temporary), out = pandoc.work.appendingPathComponent("out"), text = out.appendingPathComponent("\(file.baseName).md")
            try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
            // Formulas as $x$, which more apps read than GitHub's own way.
            _ = try pandoc.run(["-f", file.pathExtension.lowercased(), file.path, "-t", "gfm-tex_math_gfm+tex_math_dollars", "--wrap=none", "--extract-media=.", "-o", text.path]
                + pandoc.filter("tidy", Filters.tidy), in: out, job: job)
            let pictures = try FileManager.default.contentsOfDirectory(atPath: out.path).count - 1, folder = file.deletingLastPathComponent()
            guard pictures > 0 else {
                guard try String(contentsOf: text, encoding: .utf8).contains(where: { !$0.isWhitespace }) else { throw ConversionError.nothingInside }
                return Output(url: try job.save(fileAt: text, in: folder, name: file.baseName, type: "md"))
            }
            var output = try job.saveFolder(copying: out, in: folder, name: "\(file.baseName) markdown")
            output.note = "The text and \(pictures) \(pictures == 1 ? "picture" : "pictures")"
            return output
        }
    }
}

extension ConversionError {
    static let noPandoc = ConversionError("this needs pandoc, a free program that isn't on this Mac. Get the Mac installer from pandoc.org/installing.html, then try again")
    static let oldPandoc = ConversionError("the pandoc on this Mac is too old for this. Get the newest from pandoc.org/installing.html, then try again")
    static let nothingInside = ConversionError("there is no text or picture in it")
}

/// Runs the pandoc that the owner installed, inside macOS's own sandbox: it can write only to one folder, and has no network.
struct Pandoc {
    /// From Homebrew, or from the installer on pandoc.org. Tests may look elsewhere.
    static var places = ["/opt/homebrew/bin/pandoc", "/usr/local/bin/pandoc"]
    static let sandbox = Tool.system("/usr/bin/sandbox-exec")

    private static let rules = """
        (version 1)
        (allow default)
        (deny network*)
        (deny file-write*)
        (allow file-write* (subpath (param "WORK")) (literal "/dev/null"))
        """

    let work: URL

    let program: String

    init(_ temporary: URL) throws {
        guard let found = Self.places.first(where: FileManager.default.isExecutableFile) else { throw ConversionError.noPandoc }
        program = found
        // As the sandbox sees it: /var is a link.
        guard let path = realpath(temporary.path, nil) else { throw ConversionError.missing }
        defer { free(path) }
        work = URL(fileURLWithPath: String(cString: path), isDirectory: true)
    }

    func filter(_ name: String, _ program: String) throws -> [String] {
        let file = work.appendingPathComponent("\(name).lua")
        try Data(program.utf8).write(to: file)
        return ["-L", file.path]
    }

    func run(_ arguments: [String], in folder: URL, job: Job) throws -> Job.ToolResult {
        // Its own settings folder is an empty one, so nothing on this Mac changes the result. -M: no more memory than this.
        let result = try job.run(Self.sandbox.locate(), ["-D", "WORK=\(work.path)", "-p", Self.rules, "/bin/sh", "-c", "cd \"$1\" && shift && exec \"$@\"", "sh", folder.path,
                                                         program, "--data-dir=\(work.path)/none"] + arguments + ["+RTS", "-M4G", "-RTS"], timeout: 600)
        // 21 and 22: it doesn't know this type of file. Reading slides came with version 3.8.3.
        if [21, 22].contains(result.status) { throw ConversionError.oldPandoc }
        guard result.status == 0 else { throw ConversionError.damaged }
        return result
    }
}
