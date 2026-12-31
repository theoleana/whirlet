import ConverterCore
import Foundation
import PDFKit
import PDFSupport

public let converters: [any Converter] = [Highlights()]

/// What someone marked in a PDF, as notes: the highlighted words and the comments, page by page.
struct Highlights: FileConverter {
    let info = ConverterInfo(
        id: "highlights",
        option: WheelOption(id: "highlights", title: "Highlights", symbol: "highlighter", order: 370, failureTitle: "Couldn't get the highlights from {files}",
                            group: WheelGroup(id: "extract", title: "Take out", symbol: "tray.and.arrow.up", order: 150)),
        accepts: ["pdf"], produces: ["md"])

    func convert(_ file: URL, job: Job) throws -> Output {
        let document = try PDFSupport.open(file)
        var text = "# Highlights from \(Mark.escaped(file.baseName))\n", highlights = 0, comments = 0, unread = 0
        for index in 0..<document.pageCount {
            guard !job.isCancelled else { throw ConversionError.cancelled }
            job.report(Double(index) / Double(document.pageCount))
            autoreleasepool {
                let marks = document.page(at: index).map(Mark.all) ?? []
                guard !marks.isEmpty else { return }
                text += "\n## Page \(index + 1)\n\n"
                for mark in marks {
                    text += mark.markdown
                    if mark.kind != .comment { highlights += 1 }
                    if mark.comment != nil { comments += 1 }
                    if mark.isUnread { unread += 1 }
                }
            }
        }
        guard highlights + comments > 0 else { throw ConversionError.noHighlights }
        func count(_ number: Int, _ word: String) -> String? { number == 0 ? nil : "\(number) \(word)\(number == 1 ? "" : "s")" }
        var note = [count(highlights, "highlight"), count(comments, "comment")].compactMap { $0 }.joined(separator: ", ")
        if unread > 0 { note += ". \(unread) had no words that can be read (it may be a scan)" }
        return Output(url: try job.save(Data(text.utf8), in: file.deletingLastPathComponent(), name: "\(file.baseName) highlights", type: "md"), note: note)
    }
}

/// One highlight or comment.
struct Mark {
    enum Kind { case highlight, crossedOut, comment }
    let kind: Kind
    let words: String
    let comment: String?
    /// Where it is in the page's text, to list the marks in reading order.
    private let position: Int

    var isUnread: Bool { kind != .comment && words.isEmpty }

    static func all(on page: PDFPage) -> [Mark] {
        page.annotations.compactMap { Mark($0, on: page) }.enumerated()
            .sorted { ($0.element.position, $0.offset) < ($1.element.position, $1.offset) }.map(\.element)
    }

    private init?(_ annotation: PDFAnnotation, on page: PDFPage) {
        let written = (annotation.contents ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        switch annotation.type {
        case "Highlight", "Underline", "Squiggly", "StrikeOut":
            kind = annotation.type == "StrikeOut" ? .crossedOut : .highlight
            let lines = Self.areas(of: annotation).compactMap { area -> PDFSelection? in
                // A little less than the box, because boxes often touch the lines above and below.
                page.selection(for: area.insetBy(dx: min(1, area.width / 4), dy: area.height * 0.3))
            }
            words = Self.joined(lines.map { $0.string ?? "" })
            position = lines.lazy.filter { $0.numberOfTextRanges(on: page) > 0 }.map { $0.range(at: 0, on: page).location }.min() ?? Self.position(of: annotation, on: page)
            // Some apps repeat the marked words as the comment.
            comment = written.isEmpty || Self.joined([written]) == words ? nil : written
        case "Link", "Widget", "Popup", nil: return nil
        default:
            // Sticky notes, words typed on the page, and shapes with a comment.
            guard !written.isEmpty else { return nil }
            (kind, words, comment, position) = (.comment, "", written, Self.position(of: annotation, on: page))
        }
    }

    /// One box for each marked line, in the page's coordinates.
    private static func areas(of annotation: PDFAnnotation) -> [CGRect] {
        let corners = (annotation.quadrilateralPoints ?? []).map(\.pointValue), origin = annotation.bounds.origin
        guard corners.count >= 4 else { return [annotation.bounds] }
        return stride(from: 0, to: corners.count - 3, by: 4).map { start in
            let xs = corners[start..<start + 4].map(\.x), ys = corners[start..<start + 4].map(\.y)
            return CGRect(x: origin.x + xs.min()!, y: origin.y + ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
        }
    }

    /// The first text on the same height, for something that isn't on words itself.
    private static func position(of annotation: PDFAnnotation, on page: PDFPage) -> Int {
        let frame = page.bounds(for: .cropBox), middle = annotation.bounds.midY
        guard let near = page.selection(for: CGRect(x: frame.minX, y: middle - 12, width: frame.width, height: 24)), near.numberOfTextRanges(on: page) > 0
        else { return middle > frame.midY ? -1 : .max }
        return near.range(at: 0, on: page).location
    }

    /// Lines as one passage. A word that was split over two lines is put together again.
    static func joined(_ lines: [String]) -> String {
        lines.flatMap { $0.components(separatedBy: .newlines) }.map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }.filter { !$0.isEmpty }
            .reduce(into: "") { text, line in
                if text.hasSuffix("\u{AD}") || (text.hasSuffix("-") && text.dropLast().last?.isLetter == true && line.first?.isLowercase == true) {
                    text.removeLast()
                    text += line
                } else {
                    text += (text.isEmpty ? "" : " ") + line
                }
            }
    }

    var markdown: String {
        let note = comment.map { $0.components(separatedBy: .newlines).map(Self.escaped).filter { !$0.isEmpty }.joined(separator: "\n  ") }
        guard kind != .comment else { return "- **Comment:** \(note ?? "")\n" }
        let passage = words.isEmpty ? "*(no words that can be read)*" : Self.escaped(words)
        return "- \(kind == .crossedOut ? "**Crossed out:** " : "")\(passage)\n" + (note.map { "  - **Comment:** \($0.replacingOccurrences(of: "\n", with: "\n  "))\n" } ?? "")
    }

    /// Signs that Markdown would take for formatting.
    static func escaped(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespaces).reduce(into: "") { result, sign in
            if "\\`*_[<$".contains(sign) { result.append("\\") }
            result.append(sign)
        }
    }
}

extension ConversionError {
    static let noHighlights = ConversionError("it has no highlights or comments")
}
