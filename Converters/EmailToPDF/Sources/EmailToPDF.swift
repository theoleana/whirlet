import ConverterCore
import Foundation
import WebPDF

public let converters: [any Converter] = [EmailToPDF()]

/// Saved emails, with who, when and what on top. Nothing is loaded from the internet, so the sender doesn't learn
/// that the email was opened. Attachments are listed; attached pictures are shown.
struct EmailToPDF: FileConverter {
    let info = ConverterInfo(id: "email-to-pdf", option: .pdf, accepts: ["eml", "emlx", "msg"], produces: ["pdf"])

    func convert(_ file: URL, job: Job) throws -> Output {
        let data = try Data(contentsOf: file)
        guard !data.isEmpty else { throw ConversionError.empty }
        // Some programs give Outlook files the wrong name, and the other way round.
        let isOutlook = data.starts(with: [0xD0, 0xCF, 0x11, 0xE0])
        if file.pathExtension.lowercased() != "msg", !isOutlook, data.prefix(4096).contains(0) { throw ConversionError.damaged }
        let message = try isOutlook ? Outlook.message(data) : MIME.message(data, isAppleMail: file.pathExtension.lowercased() == "emlx")
        if job.isCancelled { throw ConversionError.cancelled }
        let (html, missing) = Self.page(message)
        let url = try job.save(WebRenderer.pdf(html, folder: nil, job: job), beside: file, type: "pdf")
        return Output(url: url, note: missing ? "Pictures that are only on the internet were left out." : nil)
    }

    static func page(_ message: Message) -> (html: String, leftOutPictures: Bool) {
        let escape = { (text: String) in Message.escape(text.trimmingCharacters(in: .whitespacesAndNewlines)) }
        var used: Set<Int> = [], missing = false
        let bodies = message.bodies.map { body -> String in
            var body = withoutActiveParts(body)
            for (index, file) in message.files.enumerated() where file.contentID?.isEmpty == false {
                let id = file.contentID!, data = "data:\(file.type.hasPrefix("image/") ? file.type : "image/png");base64,\(file.data.base64EncodedString())"
                for written in Set([id, escape(id), id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id])
                where body.range(of: "cid:\(written)", options: .caseInsensitive) != nil {
                    body = body.replacingOccurrences(of: "cid:\(written)", with: data, options: .caseInsensitive)
                    used.insert(index)
                }
            }
            let (clean, left) = withoutRemotePictures(body)
            missing = missing || left
            return "<div>\(clean)</div>"
        }

        var rows = ""
        func row(_ title: String, _ text: String) { if !text.isEmpty { rows += "<div class=\"fc-row\"><b>\(title)</b>\(escape(text))</div>" } }
        row("From", message.from)
        row("To", message.to)
        row("Cc", message.cc)
        row("Date", message.date.map(format) ?? message.dateText)
        let others = message.files.enumerated().filter { !used.contains($0.offset) }.map(\.element)
        row("Attached", others.map { "\($0.name) (\(ByteCountFormatter.string(fromByteCount: Int64($0.data.count), countStyle: .file)))" }.joined(separator: ", "))
        let pictures = others.filter(\.isPicture).map { "<img class=\"fc-picture\" src=\"data:\($0.type);base64,\($0.data.base64EncodedString())\">" }
        let subject = message.subject.trimmingCharacters(in: .whitespacesAndNewlines)
        return ("""
            <!DOCTYPE html><html><head><meta charset="utf-8"><style>
            body { font: 11pt/1.45 -apple-system, "Helvetica Neue", sans-serif; color: #111; margin: 0; overflow-wrap: anywhere; }
            img { max-width: 100%; } .fc-plain { white-space: pre-wrap; } .fc-picture { display: block; margin: 12pt 0 0; max-height: 700pt; }
            blockquote { margin: 0 0 0 4pt; padding-left: 8pt; border-left: 2px solid #ccc; }
            </style></head><body><div class="fc-head"><div class="fc-title">\(subject.isEmpty ? "No subject" : escape(subject))</div>\(rows)</div>
            \(bodies.joined(separator: "\n"))\(pictures.joined())
            <style>
            .fc-head { all: revert; font: 9.5pt/1.5 -apple-system, "Helvetica Neue", sans-serif !important; color: #111; text-align: left; margin: 0 0 14pt; padding: 0 0 8pt; border-bottom: 0.5pt solid #bbb; }
            .fc-head div { all: revert; color: #111 !important; }
            .fc-head .fc-title { font-size: 16pt; font-weight: 700; line-height: 1.25; margin: 0 0 6pt; }
            .fc-head .fc-row { padding-left: 56pt; position: relative; } .fc-head .fc-row b { all: revert; position: absolute; left: 0; color: #777 !important; font-weight: 400 !important; }
            </style></body></html>
            """, missing)
    }

    private static func format(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .full
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    /// The renderer runs no scripts and loads nothing anyway; this keeps their text and frames off the page.
    static func withoutActiveParts(_ html: String) -> String {
        html.replacingOccurrences(of: #"<(script|iframe|object|title|noscript)\b[\s\S]*?</\1\s*>|<!--[\s\S]*?-->|<!\[[^>]*>|<!doctype[^>]*>|</?(iframe|object|embed|link|meta|base|html|head|script|form|xml)\b[^>]*>"#,
                                  with: "", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: #"<body\b"#, with: "<div", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: #"</body\s*>"#, with: "</div>", options: [.regularExpression, .caseInsensitive])
    }

    /// Shows the description instead. Invisible one-dot pictures, which only tell the sender that you read it, don't count as left out.
    static func withoutRemotePictures(_ html: String) -> (String, Bool) {
        let expression = try! NSRegularExpression(pattern: #"<img\b(?:[^>"']|"[^"]*"|'[^']*')*>"#, options: .caseInsensitive)
        var result = "", end = html.startIndex, left = false
        func attribute(_ name: String, _ tag: String) -> String? {
            let found = try! NSRegularExpression(pattern: "\\s\(name)\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s>]+))", options: .caseInsensitive)
            guard let match = found.firstMatch(in: tag, range: NSRange(tag.startIndex..., in: tag)) else { return nil }
            return (1...3).lazy.compactMap { Range(match.range(at: $0), in: tag).map { String(tag[$0]) } }.first
        }
        for match in expression.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
            let whole = Range(match.range, in: html)!, tag = String(html[whole])
            result += html[end..<whole.lowerBound]
            end = whole.upperBound
            if attribute("src", tag)?.lowercased().hasPrefix("data:") == true { result += tag; continue }
            result += attribute("alt", tag).map { Message.escape($0.replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&amp;", with: "&")) } ?? ""
            if !["0", "1"].contains(attribute("width", tag) ?? "") && !["0", "1"].contains(attribute("height", tag) ?? "") { left = true }
        }
        return (result + html[end...], left)
    }
}
