import CryptoKit
import XCTest
@testable import ConverterCore

/// Installs small stand-ins from a server on this Mac.
final class DownloadsTests: XCTestCase {
    private var folder: URL!, server: Process!, port = 0, before: URL!
    private var installer: Installer!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("Downloads \(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("site"), withIntermediateDirectories: true)
        before = Downloads.folder
        Downloads.folder = folder.appendingPathComponent("Application Support/Programs")
        installer = Installer()
        installer.checkSignature = { _, _, _ in }
        // /cut/ stops halfway, /slow/ takes its time, /away/ passes on to a server without HTTPS.
        let script = folder.appendingPathComponent("server.py")
        try Data("""
            import http.server, os, sys, time
            class Handler(http.server.BaseHTTPRequestHandler):
                def log_message(self, *a): pass
                def do_GET(self):
                    open("asked", "a").write(self.path + " " + "|".join(f"{k}={v}" for k, v in self.headers.items()) + "\\n")
                    way, name = self.path.strip("/").split("/")
                    if way == "away":
                        self.send_response(302); self.send_header("Location", "http://example.com/" + name); self.end_headers(); return
                    if not os.path.exists(name): self.send_error(404); return
                    data = open(name, "rb").read()
                    self.send_response(200); self.send_header("Content-Length", str(len(data))); self.end_headers()
                    if way == "cut": self.wfile.write(data[:len(data) // 2]); self.wfile.flush(); self.connection.close(); return
                    for i in range(0, len(data), 20000):
                        self.wfile.write(data[i:i + 20000])
                        if way == "slow": self.wfile.flush(); time.sleep(0.1)
            server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
            print(server.server_port, flush=True)
            server.serve_forever()
            """.utf8).write(to: script)
        let pipe = Pipe()
        server = Process()
        server.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        server.arguments = ["-I", script.path]
        server.currentDirectoryURL = folder.appendingPathComponent("site")
        server.standardOutput = pipe
        server.standardError = FileHandle.nullDevice
        try server.run()
        port = try XCTUnwrap(Int(String(decoding: pipe.fileHandleForReading.availableData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)))
    }

    override func tearDownWithError() throws {
        server.terminate()
        Downloads.folder = before
        try FileManager.default.removeItem(at: folder)
    }

    /// Something that prints a word, with `size` random bytes beside it.
    private func program(_ way: String = "good", version: String = "1", size: Int = 50_000, own: [String] = [], extra: String = "", type: String = "tar.xz", sum: String? = nil) throws -> Download {
        let name = "tool-\(version).\(type)", site = folder.appendingPathComponent("site"), root = folder.appendingPathComponent("make/Tool")
        try? FileManager.default.removeItem(at: root)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("bin"), withIntermediateDirectories: true)
        try Data("#!/bin/sh\necho version \(version)\n".utf8).write(to: root.appendingPathComponent("bin/tool"))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.appendingPathComponent("bin/tool").path)
        try FileManager.default.createSymbolicLink(atPath: root.appendingPathComponent("bin/same").path, withDestinationPath: "../bin/tool")
        try Data((0..<size).map { _ in UInt8.random(in: 0...255) }).write(to: root.appendingPathComponent("ballast"))
        try sh("cd \"$1\" && \(extra.isEmpty ? ":" : extra) && \(type == "zip" ? "zip -qry \"$2\" Tool" : "tar -cJPf \"$2\" Tool*")", root.deletingLastPathComponent().path, site.appendingPathComponent(name).path)
        let data = try Data(contentsOf: site.appendingPathComponent(name))
        return Download(id: "tool", name: "Tool", maker: "Someone", purpose: "does things", version: version, address: URL(string: "http://127.0.0.1:\(port)/\(way)/\(name)")!,
                        bytes: Int64(data.count), installedBytes: 100_000, sha256: sum ?? SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined(),
                        root: "Tool", programs: "bin", main: "tool", own: own, team: "X", signed: [])
    }

    private func sh(_ script: String, _ arguments: String...) throws {
        let result = try Job().run(URL(fileURLWithPath: "/bin/sh"), ["-c", script, "sh"] + arguments, timeout: 60)
        XCTAssertEqual(result.status, 0, String(decoding: result.errors, as: UTF8.self))
    }

    private var inside: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: Downloads.folder.path)) ?? []).sorted() }
    private var requests: [String] { ((try? String(contentsOf: folder.appendingPathComponent("site/asked"), encoding: .utf8)) ?? "").split(separator: "\n").map(String.init) }

    private func expect(_ error: ConversionError, _ program: Download, job: Job = Job(), line: UInt = #line) {
        XCTAssertThrowsError(try installer.install(program, job: job), line: line) { XCTAssertEqual($0 as? ConversionError, error, line: line) }
        XCTAssertNil(program.find(), "half a program is never found", line: line)
        XCTAssertEqual(inside, [], "nothing stays behind", line: line)
    }

    func testGoodDownloadIsUsedRemovedAndReplaced() throws {
        for type in ["tar.xz", "zip"] {
            let one = try program(type: type), tool = Tool.download(one, program: "tool"), job = Job()
            XCTAssertThrowsError(try tool.locate()) { XCTAssertEqual($0 as? ConversionError, ConversionError("this needs Tool, which isn't on this Mac")) }
            var fractions: [Double] = []
            job.onProgress { if let fraction = $0.fraction { fractions.append(fraction) } }
            try installer.install(one, job: job)
            XCTAssertTrue(fractions.contains { $0 > 0 })
            XCTAssertEqual(String(decoding: try Job().run(tool.locate(), [], timeout: 10).output, as: UTF8.self), "version 1\n")
            XCTAssertEqual(inside, ["tool-1"])
            let asked = requests.count
            try installer.install(one, job: Job())
            XCTAssertEqual(requests.count, asked, "it is here already")
            // Nothing about the user or this Mac.
            let sent = try XCTUnwrap(requests.last)
            XCTAssertTrue(sent.contains("User-Agent=Whirlet|") || sent.hasSuffix("User-Agent=Whirlet"), sent)
            for word in ["Cookie", "Referer", "Darwin", NSUserName()] { XCTAssertFalse(sent.contains(word), sent) }

            let two = try program(version: "2", type: type)
            XCTAssertNil(two.find(), "a new version of Whirlet asks for its own")
            try installer.install(two, job: Job())
            XCTAssertEqual(Downloads.installed([two]).map(\.version), ["2"], "the old one is gone")
            try Downloads.remove(Downloads.installed([two])[0])
            XCTAssertEqual(inside, [])
            XCTAssertNil(two.find())
        }
    }

    func testOwnCopyComesFirst() throws {
        let one = try program(), own = folder.appendingPathComponent("make/Tool/bin").path
        try installer.install(one, job: Job())
        let both = try program(own: ["/nowhere", own])
        XCTAssertEqual(both.find()?.programs.path, own)
        XCTAssertNil(both.find()?.tree)
        XCTAssertNotNil(one.find()?.tree)
    }

    func testBadDownloadsAreThrownAway() throws {
        let tampered = try program(sum: String(repeating: "0", count: 64))
        expect(.wrongDownload(tampered), tampered)
        let cut = try program("cut", size: 400_000)
        expect(.cutOff(cut), cut)
        let away = try program("away")
        expect(.sourceDown(away), away)
        let good = try program(), gone = Download(id: "tool", name: "Tool", maker: "", purpose: "", version: "9", address: good.address.deletingLastPathComponent().appendingPathComponent("no.zip"), bytes: 1, installedBytes: 1,
                                                 sha256: "", root: "Tool", programs: "bin", main: "tool", own: [], team: "", signed: [])
        expect(.sourceDown(gone), gone)
        // More than promised is stopped early.
        let long = Download(id: "tool", name: "Tool", maker: "", purpose: "", version: "1", address: good.address, bytes: 1000, installedBytes: 1, sha256: good.sha256, root: "Tool", programs: "bin", main: "tool", own: [], team: "", signed: [])
        expect(.wrongDownload(long), long)
        installer.checkSignature = { program, _, _ in throw ConversionError.untrusted(program) }
        expect(.untrusted(good), good)
    }

    func testRealSignatureCheckRefusesAStandIn() throws {
        installer = Installer()
        let good = try program(), signed = Download(id: "tool", name: "Tool", maker: "", purpose: "", version: "1", address: good.address, bytes: good.bytes, installedBytes: 1, sha256: good.sha256,
                                                   root: "Tool", programs: "bin", main: "tool", own: [], team: "5U2WKE6DES", signed: ["bin/tool"])
        expect(.untrusted(signed), signed)
    }

    func testArchivesThatReachOutAreRefused() throws {
        for extra in ["ln -s /etc Tool/etc", "ln -s ../../.. Tool/up", "ln -s bin Tool/a && ln -s a/../../.. Tool/b", "mkdir -p Tool2 && ln -s ../Tool2/x Tool/x"] {
            let bad = try program(extra: extra)
            expect(.wrongDownload(bad), bad)
            try sh("rm -rf \"$1\"", folder.appendingPathComponent("make").path)
        }
        let bad = try program(extra: "echo x > ../climbed && ln -s x Tool3 && rm Tool3 && tar -cJPf ../site/climb.tar.xz Tool ../climbed")
        let data = try Data(contentsOf: folder.appendingPathComponent("site/climb.tar.xz"))
        let climb = Download(id: "tool", name: "Tool", maker: "", purpose: "", version: "1", address: bad.address.deletingLastPathComponent().appendingPathComponent("climb.tar.xz"), bytes: Int64(data.count), installedBytes: 1,
                             sha256: SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined(), root: "Tool", programs: "bin", main: "tool", own: [], team: "", signed: [])
        expect(.wrongDownload(climb), climb)
    }

    func testCancelOfflineAndFullDisk() throws {
        let slow = try program("slow", size: 2_000_000), job = Job(), start = Date()
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) { job.cancel() }
        expect(.cancelled, slow, job: job)
        XCTAssertLessThan(Date().timeIntervalSince(start), 4)
        installer.space = { _ in 1_000_000 }
        expect(.noSpace(slow), slow)
        installer.space = { _ in .max }
        server.terminate()
        server.waitUntilExit()
        expect(.sourceDown(slow), slow)
        XCTAssertTrue(ConversionError.offline(slow).message.contains("offline"))
    }

    func testTwoAtOnceDownloadOnce() throws {
        let slow = try program("slow", size: 400_000), done = expectation(description: "both")
        done.expectedFulfillmentCount = 2
        for _ in 0..<2 {
            DispatchQueue.global().async { [installer = installer!] in
                do { try installer.install(slow, job: Job()) } catch { XCTFail("\(error)") }
                done.fulfill()
            }
        }
        Thread.sleep(forTimeInterval: 0.4)
        XCTAssertTrue(installer.isInstalling(slow))
        // Someone who gives up waiting doesn't stop the other.
        let impatient = Job()
        impatient.cancel()
        XCTAssertThrowsError(try installer.install(slow, job: impatient)) { XCTAssertEqual($0 as? ConversionError, .cancelled) }
        wait(for: [done], timeout: 30)
        XCTAssertEqual(requests.count, 1)
        XCTAssertFalse(installer.isInstalling(slow))
        XCTAssertEqual(inside, ["tool-1"])
    }

    func testCatalogKnowsWhatIsMissing() throws {
        struct Reader: FileConverter {
            let info: ConverterInfo
            func convert(_ file: URL, job: Job) throws -> Output { throw ConversionError.unsupported }
        }
        let one = try program(), needs = Reader(info: ConverterInfo(id: "needs", option: .pdf, accepts: ["abc"], produces: ["pdf"], tools: [.download(one, program: "tool"), .download(one, program: "same")]))
        let catalog = Catalog([needs, Reader(info: ConverterInfo(id: "free", option: .pdf, accepts: ["xyz"], produces: ["pdf"]))])
        func missing(_ name: String) -> [String] { catalog.missing(for: .pdf, files: [URL(fileURLWithPath: "/x/\(name)")]).map(\.id) }
        XCTAssertEqual(catalog.downloads.map(\.id), ["tool"])
        XCTAssertEqual(missing("a.abc"), ["tool"], "once, though it needs two programs of it")
        XCTAssertEqual(missing("a.xyz"), [])
        XCTAssertEqual(catalog.options(for: [URL(fileURLWithPath: "/x/a.abc")]).map(\.id), ["pdf"], "it is offered all the same")
        try installer.install(one, job: Job())
        XCTAssertEqual(missing("a.abc"), [])
    }

    func testTheRealOnesAreComplete() {
        for program in [Download.pandoc, .tinyTeX, .libreOffice] {
            XCTAssertEqual(program.address.scheme, "https")
            XCTAssertEqual(program.sha256.count, 64)
            XCTAssertFalse(program.signed.isEmpty)
            let question = InputRequest.downloads([program])
            XCTAssertTrue(question.isAgreement)
            for part in [program.maker, program.address.host!, Download.words(program.bytes), Download.words(program.installedBytes)] { XCTAssertTrue(question.hint!.contains(part), part) }
        }
    }
}
