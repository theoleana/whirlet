import Foundation

/// Converts office documents with the user's own copy of LibreOffice, without showing it.
/// It works on a temporary copy with a throwaway profile, so an open LibreOffice window is unaffected.
enum OfficeConverter {
    static var program = URL(fileURLWithPath: "/Applications/LibreOffice.app/Contents/MacOS/soffice")
    static var timeout: TimeInterval = 120

    static func pdfData(for file: URL) throws -> Data {
        let kind = file.pathExtension.lowercased()
        try checkContents(file, kind)
        guard FileManager.default.isExecutableFile(atPath: program.path) else { throw ConversionError.officeMissing }

        return try OutputFile.withTemporaryFolder { folder in
            let copy = folder.appendingPathComponent("document.\(kind)")
            try FileManager.default.copyItem(at: file, to: copy)
            let user = folder.appendingPathComponent("profile/user")
            try FileManager.default.createDirectory(at: user, withIntermediateDirectories: true)
            try Data(settings.utf8).write(to: user.appendingPathComponent("registrymodifications.xcu"))

            let status = try run(program, [
                "-env:UserInstallation=\(folder.appendingPathComponent("profile").absoluteString)",
                "--headless", "--norestore", "--nolockcheck", "--convert-to", "pdf",
                "--outdir", folder.path, copy.path,
            ], cache: folder, timeout: timeout)
            guard let status else { throw ConversionError.timedOut }
            let result = folder.appendingPathComponent("document.pdf")
            guard status == 0, let data = try? Data(contentsOf: result), !data.isEmpty else { throw ConversionError.officeFailed }
            return data
        }
    }

    /// No macros, and nothing fetched from links inside the document.
    private static let settings = """
        <?xml version="1.0" encoding="UTF-8"?>
        <oor:items xmlns:oor="http://openoffice.org/2001/registry" xmlns:xs="http://www.w3.org/2001/XMLSchema" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">
        <item oor:path="/org.openoffice.Office.Common/Security/Scripting"><prop oor:name="DisableMacrosExecution" oor:op="fuse"><value>true</value></prop></item>
        <item oor:path="/org.openoffice.Office.Common/Security/Scripting"><prop oor:name="DisableActiveContent" oor:op="fuse"><value>true</value></prop></item>
        <item oor:path="/org.openoffice.Office.Common/Security/Scripting"><prop oor:name="BlockUntrustedRefererLinks" oor:op="fuse"><value>true</value></prop></item>
        </oor:items>
        """

    /// LibreOffice tries hard to open anything, even junk, as plain text. Turn that away first.
    private static func checkContents(_ file: URL, _ kind: String) throws {
        let data = try Data(contentsOf: file, options: .mappedIfSafe)
        guard !data.isEmpty else { throw ConversionError.empty }
        let isZip = data.starts(with: [0x50, 0x4B, 0x03, 0x04])
        let isOldOffice = data.starts(with: [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1])
        let isRTF = data.starts(with: Array("{\\rtf".utf8))

        if isOldOffice {
            // Password-protected DOCX, XLSX and PPTX files are wrapped in this older format.
            if data.range(of: "EncryptedPackage".data(using: .utf16LittleEndian)!) != nil { throw ConversionError.passwordProtected }
            guard ["doc", "ppt", "xls"].contains(kind), isCompleteOldOffice(data) else { throw ConversionError.damaged }
        } else if isZip, kind != "rtf" {
            let unzip = URL(fileURLWithPath: "/usr/bin/unzip")
            guard let status = try run(unzip, ["-tqq", file.path], cache: nil, timeout: 60), status <= 1 else { throw ConversionError.damaged }
            if kind.hasPrefix("od"), isEncryptedOpenDocument(file) { throw ConversionError.passwordProtected }
        } else if isRTF, kind == "rtf" || kind == "doc" {
            let last = data.last { ![0, 9, 10, 13, 32].contains($0) }
            guard last == UInt8(ascii: "}") else { throw ConversionError.damaged }
        } else {
            throw ConversionError.damaged
        }
    }

    /// Old Office files hold a table of the blocks they use. Blocks beyond the end of the file mean it was cut off.
    private static func isCompleteOldOffice(_ data: Data) -> Bool {
        data.withUnsafeBytes { bytes in
            func number(_ offset: Int) -> Int { Int(UInt32(littleEndian: bytes.loadUnaligned(fromByteOffset: offset, as: UInt32.self))) }
            guard bytes.count >= 512, bytes[30] == 9 || bytes[30] == 12 else { return false }
            let block = 1 << Int(bytes[30]), unused = 0xFFFF_FFFF
            var last = 0
            for index in 0..<min(number(44), 109) {
                let table = (number(76 + index * 4) + 1) * block
                guard table + block <= bytes.count else { return false }
                for entry in 0..<(block / 4) where number(table + entry * 4) != unused { last = index * (block / 4) + entry }
            }
            return (last + 1) * block < bytes.count
        }
    }

    private static func isEncryptedOpenDocument(_ file: URL) -> Bool {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = ["-p", file.path, "META-INF/manifest.xml"]
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return false }
        let manifest = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return manifest.range(of: Data("encryption-data".utf8)) != nil
    }

    /// Returns the exit status, or nil if it had to be stopped.
    private static func run(_ program: URL, _ arguments: [String], cache: URL?, timeout: TimeInterval) throws -> Int32? {
        let process = Process(), done = DispatchSemaphore(value: 0)
        process.executableURL = program
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        if let cache {
            process.environment = ProcessInfo.processInfo.environment.merging(["XDG_CACHE_HOME": cache.path]) { $1 }
        }
        process.terminationHandler = { _ in done.signal() }
        do { try process.run() } catch { throw ConversionError.unreadable(error.localizedDescription) }
        if done.wait(timeout: .now() + timeout) == .success { return process.terminationStatus }
        process.terminate()
        if done.wait(timeout: .now() + 3) != .success {
            kill(process.processIdentifier, SIGKILL)
            _ = done.wait(timeout: .now() + 3)
        }
        return nil
    }
}
