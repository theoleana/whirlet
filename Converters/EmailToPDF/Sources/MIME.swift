import ConverterCore
import Foundation

/// Reads .eml files, and the .emlx files of Apple Mail.
enum MIME {
    static func message(_ data: Data, isAppleMail: Bool) throws -> Message {
        var data = Data(data)
        if isAppleMail {
            // The length of the message on a line of its own, the message, and then Mail's own notes about it.
            guard let end = data.firstIndex(of: 10), let count = Int(String(decoding: data[..<end], as: UTF8.self).trimmingCharacters(in: .whitespaces)),
                  count > 0 else { throw ConversionError.damaged }
            data = Data(data[(end + 1)...].prefix(count))
        } else if data.starts(with: Data("From ".utf8)), let end = data.firstIndex(of: 10) {
            data = Data(data[(end + 1)...])
        }
        let part = Part(data)
        guard ["from", "to", "date", "subject", "received", "message-id"].contains(where: { part.headers[$0] != nil }) else { throw ConversionError.damaged }

        var message = Message()
        message.subject = words(part.headers["subject"])
        message.from = words(part.headers["from"])
        message.to = words(part.headers["to"])
        message.cc = words(part.headers["cc"])
        message.dateText = words(part.headers["date"])
        message.date = date(message.dateText)
        collect(part, into: &message, depth: 0)
        return message
    }

    // MARK: Parts

    struct Part {
        var headers: [String: String] = [:]
        var body = Data()

        init(_ data: Data) {
            // The headers end at the first empty line.
            var position = data.startIndex, lines: [String] = []
            while position < data.endIndex {
                let end = data[position...].firstIndex(of: 10) ?? data.endIndex
                var line = data[position..<end]
                if line.last == 13 { line = line.dropLast() }
                position = end < data.endIndex ? end + 1 : end
                if line.isEmpty { break }
                let text = String(data: line, encoding: .utf8) ?? String(data: line, encoding: .windowsCP1252) ?? String(decoding: line, as: UTF8.self)
                if let first = text.first, first == " " || first == "\t", !lines.isEmpty { lines[lines.count - 1] += " " + text.trimmingCharacters(in: .whitespaces) }
                else { lines.append(text) }
            }
            for line in lines {
                guard let colon = line.firstIndex(of: ":") else { continue }
                let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                if headers[name] == nil { headers[name] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces) }
            }
            body = Data(data[position...])
        }

        var type: String {
            let type = (headers["content-type"] ?? "").split(separator: ";").first.map { $0.trimmingCharacters(in: .whitespaces).lowercased() } ?? ""
            return type.contains("/") ? type : "text/plain"
        }

        var decoded: Data {
            switch headers["content-transfer-encoding"]?.lowercased().trimmingCharacters(in: .whitespaces) {
            case "base64": return Data(base64Encoded: body, options: .ignoreUnknownCharacters) ?? base64Prefix(body)
            case "quoted-printable": return MIME.unquote(body, inHeader: false)
            default: return body
            }
        }

        /// What can be read of a message that was cut off.
        private func base64Prefix(_ data: Data) -> Data {
            let letters = data.filter { ($0 >= 65 && $0 <= 90) || ($0 >= 97 && $0 <= 122) || ($0 >= 48 && $0 <= 57) || $0 == 43 || $0 == 47 }
            return Data(base64Encoded: letters.prefix(letters.count / 4 * 4)) ?? Data()
        }

        var name: String? {
            MIME.parameter("filename", in: headers["content-disposition"]) ?? MIME.parameter("name", in: headers["content-type"])
        }

        var children: [Part] {
            guard let boundary = MIME.parameter("boundary", in: headers["content-type"]), !boundary.isEmpty else { return [] }
            let mark = Data("--\(boundary)".utf8)
            var parts: [Part] = [], start: Data.Index?, position = body.startIndex
            while let found = body.range(of: mark, in: position..<body.endIndex) {
                position = found.upperBound
                guard found.lowerBound == body.startIndex || body[found.lowerBound - 1] == 10 else { continue }
                let lineEnd = body[position...].firstIndex(of: 10) ?? body.endIndex
                let rest = String(decoding: body[position..<lineEnd], as: UTF8.self).trimmingCharacters(in: .whitespaces.union(.newlines))
                guard rest.isEmpty || rest == "--" else { continue }  // A longer boundary that only starts the same.
                if let start { parts.append(Part(Data(body[start..<max(start, found.lowerBound)]))) }
                if rest == "--" { return parts }
                start = min(lineEnd + 1, body.endIndex)
                position = start!
            }
            if let start { parts.append(Part(Data(body[start...]))) }  // Cut off, or the end mark was forgotten.
            return parts
        }
    }

    private static func collect(_ part: Part, into message: inout Message, depth: Int) {
        guard depth < 20 else { return }
        let type = part.type, isAttached = part.headers["content-disposition"]?.lowercased().hasPrefix("attachment") == true
        if type.hasPrefix("multipart/") {
            let children = part.children
            guard type == "multipart/alternative" else { return children.forEach { collect($0, into: &message, depth: depth + 1) } }
            // The same words in several ways, best last. Keep the web version, or else the last with anything to show.
            let versions = children.map { child -> Message in
                var version = Message()
                collect(child, into: &version, depth: depth + 1)
                return version
            }
            let best = versions.last { $0.bodies.contains { !$0.hasPrefix("<div class=\"fc-plain\">") } } ?? versions.last { !$0.bodies.isEmpty }
            message.bodies += best?.bodies ?? []
            message.files += versions.flatMap(\.files)
        } else if type == "text/html", !isAttached {
            message.bodies.append(Message.decode(part.decoded, charset: parameter("charset", in: part.headers["content-type"])))
        } else if type == "text/plain", !isAttached, part.name == nil {
            let text = Message.decode(part.decoded, charset: parameter("charset", in: part.headers["content-type"]))
            if text.contains(where: { !$0.isWhitespace }) { message.bodies.append(Message.html(fromPlain: text)) }
        } else {
            let id = part.headers["content-id"]?.trimmingCharacters(in: CharacterSet(charactersIn: "<> "))
            let inner = type == "message/rfc822" ? words(Part(part.body).headers["subject"]) + ".eml" : nil
            message.files.append(.init(name: part.name ?? inner ?? (type == "text/calendar" ? "Invitation.ics" : "Unnamed"), type: type, data: part.decoded, contentID: id))
        }
    }

    // MARK: Headers

    /// Decodes "=?utf-8?B?…?=" words.
    static func words(_ header: String?) -> String {
        guard let header else { return "" }
        let expression = try! NSRegularExpression(pattern: #"=\?([^?*]+)(?:\*[^?]*)?\?([BbQq])\?([^?]*)\?="#)
        var result = "", end = header.startIndex, pending = Data(), pendingCharset = ""
        // A letter may be split over two neighbouring words, so join their bytes first.
        func flush() {
            if !pending.isEmpty { result += Message.decode(pending, charset: pendingCharset) }
            pending = Data()
        }
        for match in expression.matches(in: header, range: NSRange(header.startIndex..., in: header)) {
            let whole = Range(match.range, in: header)!, between = header[end..<whole.lowerBound]
            let charset = String(header[Range(match.range(at: 1), in: header)!]), text = String(header[Range(match.range(at: 3), in: header)!])
            if !(between.allSatisfy(\.isWhitespace) && end != header.startIndex) || charset.lowercased() != pendingCharset.lowercased() {
                flush()
                if !(between.allSatisfy(\.isWhitespace) && end != header.startIndex) { result += between }
            }
            pendingCharset = charset
            pending += header[Range(match.range(at: 2), in: header)!].lowercased() == "b"
                ? Data(base64Encoded: text, options: .ignoreUnknownCharacters) ?? Data() : unquote(Data(text.utf8), inHeader: true)
            end = whole.upperBound
        }
        flush()
        return result + header[end...]
    }

    static func unquote(_ data: Data, inHeader: Bool) -> Data {
        func digit(_ byte: UInt8) -> UInt8? {
            switch byte {
            case 48...57: return byte - 48
            case 65...70: return byte - 55
            case 97...102: return byte - 87
            default: return nil
            }
        }
        let bytes = [UInt8](data)
        var result = Data(capacity: bytes.count), i = 0
        while i < bytes.count {
            if bytes[i] == 61 {
                if i + 2 < bytes.count, let high = digit(bytes[i + 1]), let low = digit(bytes[i + 2]) { result.append(high << 4 | low); i += 3; continue }
                // "=" at the end of a line only joins it to the next.
                var next = i + 1
                while next < bytes.count, bytes[next] == 32 || bytes[next] == 9 || bytes[next] == 13 { next += 1 }
                if next >= bytes.count || bytes[next] == 10 { i = next + 1; continue }
            }
            result.append(inHeader && bytes[i] == 95 ? 32 : bytes[i])
            i += 1
        }
        return result
    }

    /// One parameter of a header such as `attachment; filename="a.pdf"`, also in the newer split and encoded forms.
    static func parameter(_ name: String, in header: String?) -> String? {
        guard let header else { return nil }
        let expression = try! NSRegularExpression(pattern: #";\s*([A-Za-z-]+)(\*\d+)?(\*)?\s*=\s*(?:"((?:[^"\\]|\\.)*)"|([^;]*))"#)
        var pieces: [(order: Int, encoded: Bool, text: String)] = []
        for match in expression.matches(in: header, range: NSRange(header.startIndex..., in: header)) {
            func group(_ index: Int) -> String? { Range(match.range(at: index), in: header).map { String(header[$0]) } }
            guard group(1)?.lowercased() == name else { continue }
            let text = group(4)?.replacingOccurrences(of: #"\\(.)"#, with: "$1", options: .regularExpression) ?? group(5)?.trimmingCharacters(in: .whitespaces) ?? ""
            pieces.append((Int(group(2)?.dropFirst() ?? "") ?? -1, group(3) != nil, text))
        }
        guard !pieces.isEmpty else { return nil }
        // Some programs send both forms; the encoded one is the exact name.
        if let exact = pieces.first(where: { $0.order < 0 && $0.encoded }) { pieces = [exact] }
        else if let plain = pieces.first(where: { $0.order < 0 }) { return words(plain.text) }
        pieces.sort { $0.order < $1.order }
        var charset: String?, bytes = Data()
        for (index, piece) in pieces.enumerated() {
            guard piece.encoded else { bytes += Data(piece.text.utf8); continue }
            var text = Substring(piece.text)
            if index == 0 {
                let parts = piece.text.split(separator: "'", maxSplits: 2, omittingEmptySubsequences: false)
                if parts.count == 3 { charset = String(parts[0]); text = parts[2] }
            }
            bytes += unquote(Data(text.replacingOccurrences(of: "=", with: "=3D").replacingOccurrences(of: "%", with: "=").utf8), inHeader: false)
        }
        return Message.decode(bytes, charset: charset)
    }

    static func date(_ text: String) -> Date? {
        let clean = text.replacingOccurrences(of: #"\([^)]*\)|^\s*[A-Za-z]+,"#, with: "", options: .regularExpression)
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        for format in ["d MMM yyyy HH:mm:ss Z", "d MMM yyyy HH:mm Z", "d MMM yyyy HH:mm:ss zzz", "d MMM yy HH:mm:ss Z", "d MMM yyyy HH:mm:ss"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: clean) { return date }
        }
        return nil
    }
}
