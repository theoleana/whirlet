import AppKit
import ConverterCore
import PDFKit
import TestKit
import XCTest
@testable import EmailToPDFConverter

final class EmailToPDFTests: ConverterTestCase {
    override var converters: [any Converter] { EmailToPDFConverter.converters }

    private var picture: Data { NSBitmapImageRep(cgImage: grainyPicture(80)).representation(using: .png, properties: [:])! }

    private func check(_ words: String, has expected: [String], not unexpected: [String] = [], line: UInt = #line) {
        for text in expected { XCTAssertTrue(words.contains(text), "\(text) in \(words)", line: line) }
        for text in unexpected { XCTAssertFalse(words.contains(text), "\(text) in \(words)", line: line) }
    }

    private func email() -> String {
        """
        Received: from somewhere
        From: =?utf-8?Q?Zo=C3=AB_M=C3=BCller?= <zoe@example.com>
        To: Ben <ben@example.com>,
         "Second, Person" <second@example.com>
        Subject: =?UTF-8?B?UGxhbnMgZm9yIMW7w7PF?= =?UTF-8?B?gsSH?= tomorrow
        Date: Tue, 3 Mar 2026 14:05:00 +0000
        MIME-Version: 1.0
        Content-Type: multipart/mixed; boundary="outer"

        This is a multi-part message.
        --outer
        Content-Type: multipart/alternative; boundary="outer-inner"

        --outer-inner
        Content-Type: text/plain; charset=utf-8

        PlainVersion
        --outer-inner
        Content-Type: multipart/related; boundary=rel

        --rel
        Content-Type: text/html; charset="iso-8859-1"
        Content-Transfer-Encoding: quoted-printable

        <html><head><title>HiddenTitle</title><style>div { color: green }</style></head><body><p>Caf=E9 at =
        noon =97 <b>bring</b> it</p><img src=3D"cid:pic@1"><script>ScriptText</script></body></html>
        --rel
        Content-Type: image/png; name="logo.png"
        Content-ID: <pic@1>
        Content-Transfer-Encoding: base64

        \(picture.base64EncodedString(options: [.lineLength76Characters, .endLineWithLineFeed]))
        --rel--
        --outer-inner--
        --outer
        Content-Type: application/pdf
        Content-Disposition: attachment; filename*0*=utf-8''r%C3%A9sum%C3%A9; filename*1=" final.pdf"
        Content-Transfer-Encoding: base64

        \(Data(count: 3000).base64EncodedString())
        --outer--
        """
    }

    func testFullEmail() throws {
        for (name, body) in [("mail.eml", email()), ("crlf.eml", email().replacingOccurrences(of: "\n", with: "\r\n"))] {
            let output = try output(write(body, name))
            keep(output.url, "email")
            XCTAssertNil(output.note)
            check(try text(output.url), has: ["Plans for Żółć tomorrow", "Zoë Müller <zoe@example.com>", "\"Second, Person\" <second@example.com>", "2026",
                                              "Café at noon — bring it", "résumé final.pdf (3 KB)"],
                  not: ["PlainVersion", "ScriptText", "HiddenTitle", "logo.png", "=E9", "multi-part"])
        }
    }

    func testPlainTextKeepsItsLines() throws {
        let words = try text(convert(write("From: a@example.com\nSubject: Hi\n\nFirst <line>\n\n  Second & line\n", "p.eml")))
        check(words, has: ["First <line>", "Second & line"])
    }

    func testAppleMail() throws {
        let body = "From: a@example.com\nSubject: Saved by Mail\n\nThe words\n"
        let file = try write("\(body.utf8.count)      \n\(body)<?xml version=\"1.0\"?><plist><dict><key>flags</key></dict></plist>\n", "12.emlx")
        check(try text(convert(file)), has: ["Saved by Mail", "The words"], not: ["plist", "flags"])
    }

    func testAttachedPictureIsShown() throws {
        let file = try write("From: a@example.com\nContent-Type: image/png; name=\"cat.png\"\nContent-Transfer-Encoding: base64\n\n\(picture.base64EncodedString())\n", "cat.eml")
        let (html, _) = EmailToPDF.page(try MIME.message(Data(contentsOf: file), isAppleMail: false))
        XCTAssertTrue(html.contains("<img class=\"fc-picture\" src=\"data:image/png;base64,"))
        check(try text(convert(file)), has: ["cat.png", "No subject"])
    }

    /// The email asks a server on this Mac for pictures, styles and frames. Nothing may arrive there.
    func testNothingIsLoadedOrRun() throws {
        let server = try LocalServer(), address = "http://127.0.0.1:\(server.port)"
        let html = """
            <img src="\(address)/logo" alt="Our &amp; logo"><img src=\(address)/dot width="1" height="1"><p>Shown</p><iframe src="\(address)/a"></iframe>
            <link rel="stylesheet" href="\(address)/b"><style>@import url("\(address)/c"); p { background: url(\(address)/d) }</style>
            <table background="\(address)/e"><tr><td>x</td></tr></table><script>fetch("\(address)/f")</script><img src=x onerror="fetch('\(address)/g')">
            <video src="\(address)/h" poster="\(address)/i"></video><meta http-equiv="refresh" content="0;url=\(address)/j">
            """
        let output = try output(write("From: a@example.com\nContent-Type: text/html\n\n\(html)", "t.eml"))
        check(try text(output.url), has: ["Shown", "Our & logo"])
        XCTAssertEqual(output.note, "Pictures that are only on the internet were left out.")
        XCTAssertEqual(server.connections, 0)
        XCTAssertFalse(EmailToPDF.withoutRemotePictures("<img src='http://x/y' width=1>").1, "a tracking dot isn't worth a note")
    }

    // MARK: Outlook

    private func wide(_ text: String) -> CompoundFileWriter.Item { .stream(text.data(using: .utf16LittleEndian)!) }

    private func outlook(_ extra: [String: CompoundFileWriter.Item]) throws -> URL {
        // 3 March 2026, 14:05 UTC, and UTF-8 for web pages.
        let time = UInt64((1_772_546_700 + 11_644_473_600) as Double * 10_000_000)
        func number(_ value: UInt64, _ size: Int) -> Data { Data((0..<size).map { UInt8(truncatingIfNeeded: value >> (8 * UInt64($0))) }) }
        let table = Data(count: 32) + number(0x0039_0040, 4) + number(6, 4) + number(time, 8) + number(0x3FDE_0003, 4) + number(6, 4) + number(65001, 8)
        var items: [String: CompoundFileWriter.Item] = [
            "__properties_version1.0": .stream(table), "__substg1.0_0037001F": wide("Żółty subject"), "__substg1.0_0C1A001F": wide("Ann Sender"),
            "__substg1.0_5D01001F": wide("ann@example.com"), "__substg1.0_0E04001F": wide("Ben"), "__substg1.0_1000001F": wide("Plain body words"),
        ]
        items.merge(extra) { $1 }
        return try save(CompoundFileWriter.data(items), "outlook.msg")
    }

    func testOutlookWithWebPageAndAttachments() throws {
        let html = "<html><body><p>Żółw &amp; web words</p><img src=\"cid:pic1\"></body></html>" + String(repeating: "<!-- long enough for full blocks -->", count: 200)
        let file = try outlook([
            "__substg1.0_10130102": .stream(Data(html.utf8)),
            "__attach_version1.0_#00000000": .folder(["__substg1.0_3707001F": wide("report.docx"), "__substg1.0_37010102": .stream(Data(count: 20_000)), "__properties_version1.0": .stream(Data(count: 8))]),
            "__attach_version1.0_#00000001": .folder(["__substg1.0_3707001F": wide("inline.png"), "__substg1.0_3712001F": wide("pic1"), "__substg1.0_37010102": .stream(picture)]),
        ])
        let pdf = try convert(file)
        keep(pdf, "outlook")
        check(try text(pdf), has: ["Żółty subject", "Ann Sender <ann@example.com>", "2026", "Żółw & web words", "report.docx (20 KB)"], not: ["Plain body words", "inline.png"])
    }

    func testOutlookPlainBody() throws {
        check(try text(convert(outlook([:]))), has: ["Plain body words"])
    }

    func testOutlookWebPageInsideRichText() throws {
        let rtf = #"{\rtf1\ansi\ansicpg1252\fromhtml1 \deff0{\fonttbl{\f0\fswiss Arial;}}{\*\htmltag64 <p>}\htmlrtf {\htmlrtf0 Caf\'e9 \{ok\} \u380?\u243?w{\*\htmltag84 <b>}\htmlrtf {\b\htmlrtf0  bold{\*\htmltag92 </b>}\htmlrtf }\htmlrtf0\htmlrtf\par}\htmlrtf0{\*\htmltag72 </p>}}"#
        let html = try XCTUnwrap(RichText.html(in: Data(rtf.utf8), .windowsCP1252))
        XCTAssertEqual(html, "<p>Café {ok} &#380;&#243;w<b> bold</b></p>")
        // Stored without packing.
        func number(_ value: Int) -> Data { Data((0..<4).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) }) }
        let stored = number(rtf.utf8.count + 12) + number(rtf.utf8.count) + number(0x414C_454D) + number(0) + Data(rtf.utf8)
        check(try text(convert(outlook(["__substg1.0_10090102": .stream(stored)]))), has: ["Café {ok} żów bold"], not: ["Plain body"])
    }

    func testOutlookInAnotherAlphabetWithoutUnicode() throws {
        // "Привет" in the Windows alphabet that only the rich text names.
        let word = Data([0xCF, 0xF0, 0xE8, 0xE2, 0xE5, 0xF2]), rtf = #"{\rtf1\ansi\ansicpg1251\fromhtml1 {\*\htmltag64 <p>}\'cf\'f0\'e8\'e2\'e5\'f2}"#
        func number(_ value: Int) -> Data { Data((0..<4).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) }) }
        let stored = number(rtf.utf8.count + 12) + number(rtf.utf8.count) + number(0x414C_454D) + number(0) + Data(rtf.utf8)
        let message = try Outlook.message(CompoundFileWriter.data(["__substg1.0_0037001E": .stream(word), "__substg1.0_10090102": .stream(stored)]))
        XCTAssertEqual(message.subject, "Привет")
        XCTAssertEqual(message.bodies, ["<p>Привет"])
    }

    /// The example from Microsoft's description of the format.
    func testUnpacksRichText() throws {
        let packed: [UInt8] = [0x2d, 0, 0, 0, 0x2b, 0, 0, 0, 0x4c, 0x5a, 0x46, 0x75, 0xf1, 0xc5, 0xc7, 0xa7, 0x03, 0, 0x0a, 0, 0x72, 0x63, 0x70, 0x67, 0x31, 0x32, 0x35, 0x42,
                               0x32, 0x0a, 0xf3, 0x20, 0x68, 0x65, 0x6c, 0x09, 0, 0x20, 0x62, 0x77, 0x05, 0xb0, 0x6c, 0x64, 0x7d, 0x0a, 0x80, 0x0f, 0xa0]
        XCTAssertEqual(RichText.unpack(Data(packed)).map { String(decoding: $0, as: UTF8.self) }, "{\\rtf1\\ansi\\ansicpg1252\\pard hello world}\r\n")
    }

    func testNeverOverwrites() throws {
        let existing = try write("mine", "a.pdf")
        XCTAssertEqual(try convert(write("From: a@example.com\n\nHello", "a.eml")).lastPathComponent, "a 2.pdf")
        XCTAssertEqual(try String(contentsOf: existing, encoding: .utf8), "mine")
    }

    func testBadFilesFailCleanly() throws {
        expectFailure(.empty, try save(Data(), "empty.eml"))
        expectFailure(.empty, try save(Data(), "empty.msg"))
        expectFailure(.damaged, try write("just some words", "words.eml"))
        expectFailure(.damaged, try save(Data([1, 0, 2, 0]), "binary.eml"))
        expectFailure(.damaged, try write("hello", "text.emlx"))
        expectFailure(.damaged, try save(Data(contentsOf: outlook([:])).prefix(700), "cut.msg"))
        // Damage anywhere must end in a PDF or a message, never in a crash or an endless loop.
        let whole = try Data(contentsOf: outlook(["__substg1.0_10130102": .stream(Data(repeating: 65, count: 6000))]))
        for seed in 0..<300 {
            var data = whole
            for step in 0..<8 { data[(seed * 7919 + step * 104_729) % data.count] = UInt8(truncatingIfNeeded: seed &* 31 &+ step &* 97) }
            _ = try? Outlook.message(data)
            _ = try? Outlook.message(whole.prefix(seed * whole.count / 300))
        }
        XCTAssertFalse(try names.contains { $0.hasSuffix(".pdf") })
    }
}

/// Counts who knocks, on this Mac only.
final class LocalServer {
    private let descriptor: Int32
    let port: UInt16

    init() throws {
        let listener = socket(AF_INET, SOCK_STREAM, 0)
        descriptor = listener
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let bound = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listener, $0, length) == 0 && getsockname(listener, $0, &length) == 0 }
        }
        guard bound, listen(descriptor, 8) == 0 else { throw URLError(.cannotConnectToHost) }
        _ = fcntl(descriptor, F_SETFL, O_NONBLOCK)
        port = UInt16(bigEndian: address.sin_port)
    }

    /// Waiting connections; the system accepts them on its own.
    var connections: Int {
        var count = 0
        while case let client = accept(descriptor, nil, nil), client >= 0 { close(client); count += 1 }
        return count
    }

    deinit { close(descriptor) }
}
