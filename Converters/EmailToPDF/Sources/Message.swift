import Foundation

/// An email, whichever kind of file it came from.
struct Message {
    var subject = "", from = "", to = "", cc = ""
    var date: Date?
    /// The date as written, if it couldn't be understood.
    var dateText = ""
    /// The parts to show, as HTML, in order.
    var bodies: [String] = []
    var files: [File] = []

    struct File {
        var name: String
        var type: String
        var data: Data
        /// How the HTML refers to it, without angle brackets.
        var contentID: String?
        var isPicture: Bool { ["image/png", "image/jpeg", "image/gif", "image/webp", "image/heic", "image/heif", "image/tiff", "image/bmp"].contains(type) }
    }

    static func html(fromPlain text: String) -> String {
        "<div class=\"fc-plain\">\(escape(text.replacingOccurrences(of: "\r\n", with: "\n").trimmingCharacters(in: .newlines)))</div>"
    }

    static func escape(_ text: some StringProtocol) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    /// Text in the named encoding. Wrong or missing names are common, so there is always a fallback.
    static func decode(_ data: Data, charset: String?) -> String {
        if let charset, let encoding = encoding(charset), let text = String(data: data, encoding: encoding) { return text }
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252) ?? String(decoding: data, as: UTF8.self)
    }

    static func encoding(_ charset: String) -> String.Encoding? {
        let code = CFStringConvertIANACharSetNameToEncoding(charset as CFString)
        guard code != kCFStringEncodingInvalidId else { return nil }
        // Mail programs say Latin-1 or GB2312 and mean their larger Windows versions.
        switch charset.lowercased() {
        case "iso-8859-1", "us-ascii", "latin1": return nil
        case "gb2312": return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        default: return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(code))
        }
    }

    static func encoding(codepage: Int) -> String.Encoding? {
        if codepage == 65001 { return .utf8 }
        let code = CFStringConvertWindowsCodepageToEncoding(UInt32(codepage))
        return code == kCFStringEncodingInvalidId ? nil : String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(code))
    }
}
