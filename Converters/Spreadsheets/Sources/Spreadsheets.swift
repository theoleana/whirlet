import ConverterCore
import Foundation

public let converters: [any Converter] = [ExcelToCSV(), OldExcelToCSV(), CSVToExcel()]

/// Every sheet of a workbook as a CSV file, read right here.
struct ExcelToCSV: FileConverter {
    let info = ConverterInfo(id: "excel-to-csv", option: .csv, accepts: ["xlsx", "xlsm"], produces: ["csv"])
    /// Dates are written as this Mac's region has them. Tests choose one.
    static var locale = Locale.current

    func convert(_ file: URL, job: Job) throws -> Output {
        let data = try Data(contentsOf: file, options: .mappedIfSafe)
        guard !data.isEmpty else { throw ConversionError.empty }
        // Workbooks with a password are wrapped in Excel's older format.
        if data.starts(with: [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]), data.range(of: "EncryptedPackage".data(using: .utf16LittleEndian)!) != nil { throw ConversionError.passwordProtected }
        guard data.starts(with: [0x50, 0x4B]) else { throw ConversionError.damaged }
        var book = try WorkbookReader(data, job: job, locale: Self.locale)
        return try save(book.sheets(), of: file, job)
    }
}

/// The older and rarer types, read by LibreOffice without showing it.
/// It works on a temporary copy with a throwaway profile, so an open LibreOffice window is unaffected.
struct OldExcelToCSV: FileConverter {
    var libreOffice = Tool.download(.libreOffice, program: "soffice")
    var timeout: TimeInterval = 180

    var info: ConverterInfo {
        ConverterInfo(id: "old-excel-to-csv", option: .csv, accepts: ["xlsb", "xls", "ods"], produces: ["csv"], tools: [libreOffice, .system(Self.unzip.path)])
    }

    private static let unzip = URL(fileURLWithPath: "/usr/bin/unzip")

    func convert(_ file: URL, job: Job) throws -> Output {
        let kind = file.pathExtension.lowercased()
        try checkContents(file, kind, job)
        let program = try libreOffice.locate()
        let sheets = try job.withTemporaryFolder { folder -> [(name: String, data: Data)] in
            let copy = folder.appendingPathComponent("book.\(kind)"), user = folder.appendingPathComponent("profile/user"), out = folder.appendingPathComponent("out")
            try FileManager.default.copyItem(at: file, to: copy)
            for place in [user, out] { try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true) }
            try Data(Self.settings.utf8).write(to: user.appendingPathComponent("registrymodifications.xcu"))
            // Comma, double quote, UTF-8, from line 1; numbers with all their digits rather than as shown; -1 means every sheet.
            let result = try job.run(program, [
                "-env:UserInstallation=\(folder.appendingPathComponent("profile").absoluteString)", "--headless", "--norestore", "--nolockcheck",
                "--convert-to", "csv:Text - txt - csv (StarCalc):44,34,76,1,,0,false,false,false,false,false,-1", "--outdir", out.path, copy.path,
            ], environment: ["XDG_CACHE_HOME": folder.path], timeout: timeout)
            let files = try FileManager.default.contentsOfDirectory(at: out, includingPropertiesForKeys: nil)
            guard result.status == 0, !files.isEmpty else { throw ConversionError.workbookFailed }
            return try files.compactMap { file in
                let data = try Data(contentsOf: file)
                // An empty sheet has only line ends and commas.
                guard data.contains(where: { ![10, 13, 44].contains($0) }) else { return nil }
                return (String(file.baseName.dropFirst("book-".count)), CSVTable(lines: data).csv)
            }
        }
        return try save(sheets, of: file, job)
    }

    /// LibreOffice tries hard to open anything, even junk. Turn that away first.
    private func checkContents(_ file: URL, _ kind: String, _ job: Job) throws {
        let data = try Data(contentsOf: file, options: .mappedIfSafe)
        guard !data.isEmpty else { throw ConversionError.empty }
        if data.starts(with: [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]) {
            // Newer workbooks with a password are wrapped in this older format.
            if data.range(of: "EncryptedPackage".data(using: .utf16LittleEndian)!) != nil { throw ConversionError.passwordProtected }
            guard kind == "xls" else { throw ConversionError.damaged }
        } else if data.starts(with: [0x50, 0x4B, 0x03, 0x04]) {
            guard try job.run(Self.unzip, ["-tqq", file.path], timeout: 60).status <= 1 else { throw ConversionError.damaged }
            let manifest = kind == "ods" ? try job.run(Self.unzip, ["-p", file.path, "META-INF/manifest.xml"], timeout: 60).output : Data()
            if manifest.range(of: Data("encryption-data".utf8)) != nil { throw ConversionError.passwordProtected }
        } else {
            throw ConversionError.damaged
        }
    }

    /// No macros, and nothing fetched from links inside the workbook.
    private static let settings = """
        <?xml version="1.0" encoding="UTF-8"?>
        <oor:items xmlns:oor="http://openoffice.org/2001/registry" xmlns:xs="http://www.w3.org/2001/XMLSchema" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">
        <item oor:path="/org.openoffice.Office.Common/Security/Scripting"><prop oor:name="DisableMacrosExecution" oor:op="fuse"><value>true</value></prop></item>
        <item oor:path="/org.openoffice.Office.Common/Security/Scripting"><prop oor:name="DisableActiveContent" oor:op="fuse"><value>true</value></prop></item>
        <item oor:path="/org.openoffice.Office.Common/Security/Scripting"><prop oor:name="BlockUntrustedRefererLinks" oor:op="fuse"><value>true</value></prop></item>
        </oor:items>
        """
}

/// One sheet gives one file, several a folder with a file for each.
private func save(_ sheets: [(name: String, data: Data)], of file: URL, _ job: Job) throws -> Output {
    // Excel only recognises accents in a CSV file by this invisible mark. Plain English files don't need it, and some programs trip over it.
    func marked(_ data: Data) -> Data { data.contains { $0 > 127 } ? Data([0xEF, 0xBB, 0xBF]) + data : data }
    guard let first = sheets.first else { throw ConversionError.emptyWorkbook }
    if sheets.count == 1 { return Output(url: try job.save(marked(first.data), beside: file, type: "csv")) }
    var output = try job.saveFolder(in: file.deletingLastPathComponent(), name: file.baseName) { save in
        for sheet in sheets.sorted(by: { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) { try save(marked(sheet.data), sheet.name.isEmpty ? "Sheet" : sheet.name, "csv") }
    }
    output.note = "\(sheets.count) sheets, each in its own file"
    return output
}

/// A CSV file as a workbook, with real numbers and dates. Anything that could lose something as a number stays text.
struct CSVToExcel: FileConverter {
    let info = ConverterInfo(id: "csv-to-excel", option: .excel, accepts: ["csv", "tsv"], produces: ["xlsx"], tools: [.system(Self.zip.path)])

    private static let zip = URL(fileURLWithPath: "/usr/bin/zip")

    func convert(_ file: URL, job: Job) throws -> Output {
        let table = try CSVTable(Data(contentsOf: file), isTabbed: file.pathExtension.lowercased() == "tsv")
        guard table.rows.count <= 1_048_576, table.columns <= 16_384 else { throw ConversionError.tooBigForExcel }
        return try job.withTemporaryFolder { folder in
            let parts = folder.appendingPathComponent("parts"), book = folder.appendingPathComponent("book.xlsx")
            try Workbook.write(table, sheet: Workbook.sheetName(file.baseName), to: parts, job: job)
            let result = try job.run(Self.zip, ["-q", "-X", "-r", book.path, "[Content_Types].xml", "_rels", "xl"], in: parts, timeout: 300)
            guard result.status == 0 else { throw ConversionError.cannotWrite("the disk may be full") }
            return Output(url: try job.save(fileAt: book, in: file.deletingLastPathComponent(), name: file.baseName, type: "xlsx"))
        }
    }
}

extension ConversionError {
    static let workbookFailed = ConversionError("LibreOffice couldn't open it. It may be damaged or password-protected")
    static let emptyWorkbook = ConversionError("all its sheets are empty")
    static let tooBigForExcel = ConversionError("it has more rows or columns than an Excel sheet can hold")
}
