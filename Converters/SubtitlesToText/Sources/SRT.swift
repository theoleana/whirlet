import ConverterCore
import Foundation

enum SRT {
    struct Cue: Equatable { var start: Double, end: Double, lines: [String] }

    // MARK: Reading

    /// Works out the text encoding: older subtitle files are often not UTF-8.
    static func read(_ file: URL) throws -> String {
        let data = try Data(contentsOf: file)
        guard !data.isEmpty else { throw ConversionError.empty }
        let text: String
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) {
            guard let wide = String(data: data, encoding: .utf16) else { throw ConversionError.damaged }
            text = wide
        } else if data.contains(0) {
            throw ConversionError.damaged
        } else if let utf8 = String(data: data, encoding: .utf8) {
            text = utf8
        } else {
            var converted: NSString?
            NSString.stringEncoding(for: data, encodingOptions: [
                .suggestedEncodingsKey: [String.Encoding.windowsCP1252.rawValue], .allowLossyKey: false,
            ], convertedString: &converted, usedLossyConversion: nil)
            guard let converted else { throw ConversionError.damaged }
            text = converted as String
        }
        guard text.contains(where: { !$0.isWhitespace && $0 != "\u{FEFF}" }) else { throw ConversionError.empty }
        return text
    }

    /// Finds subtitles by their time lines, so missing numbers and missing or extra empty lines don't matter.
    static func cues(_ text: String) -> [Cue] {
        var cues: [Cue] = []
        let lines = text.replacingOccurrences(of: "\u{FEFF}", with: "").replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        for (index, line) in lines.enumerated() {
            if let (start, end) = times(line) {
                cues.append(Cue(start: start, end: end, lines: []))
            } else if !cues.isEmpty {
                // The number just above a time line belongs to the next subtitle. Any other number is something people say.
                let isNumber = !line.isEmpty && line.allSatisfy { $0.isASCII && $0.isNumber }
                if isNumber, index + 1 < lines.count, times(lines[index + 1]) != nil { continue }
                let words = plain(line)
                if !words.isEmpty { cues[cues.count - 1].lines.append(words) }
            }
        }
        return cues
    }

    private static let clock = #"(?:(\d+):)?(\d{1,2}):(\d{1,2})(?:[,.](\d{1,3}))?"#
    private static let timeLine = try! NSRegularExpression(pattern: "^\(clock)\\s*-->\\s*\(clock)(?:\\s.*)?$")

    private static func times(_ line: String) -> (Double, Double)? {
        guard line.contains("-->"), let match = timeLine.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) else { return nil }
        func part(_ group: Int) -> String? { Range(match.range(at: group), in: line).map { String(line[$0]) } }
        func seconds(_ first: Int) -> Double {
            let whole = [3600.0, 60, 1].enumerated().reduce(0.0) { $0 + $1.element * (part(first + $1.offset).flatMap(Double.init) ?? 0) }
            return whole + (part(first + 3).flatMap { Double("0." + $0) } ?? 0)
        }
        return (seconds(1), seconds(5))
    }

    /// Without styling. Only known tags go, so "I <3 you" and "<name>" stay.
    private static func plain(_ line: String) -> String {
        var text = line.replacingOccurrences(of: #"\{\\[^}]*\}"#, with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: #"(?i)</?(?:i|b|u|s|font)(?:\s[^>]*)?/?>"#, with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: #"(?i)<br\s*/?>|\\N|\\h"#, with: " ", options: .regularExpression)
        for (code, sign) in [("&nbsp;", " "), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&amp;", "&")] {
            text = text.replacingOccurrences(of: code, with: sign)
        }
        return text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    // MARK: Writing

    /// One line for each sentence, also if it runs over several subtitles. Files without sentence ends get a line for each subtitle.
    static func lines(_ cues: [Cue]) -> [String] {
        let cues = withoutRolling(cues.filter { !$0.lines.isEmpty })
        let ended = cues.filter { endsSentence($0.lines.last!) }.count
        let hasSentences = ended * 5 >= cues.count
        var result: [String] = []
        var previousEnd = -Double.infinity
        for cue in cues {
            for (index, line) in cue.lines.enumerated() {
                let continues = index > 0 || (hasSentences && cue.start - previousEnd < 2)
                if continues, let last = result.last, !(index == 0 && endsSentence(last)), !startsAnew(line) {
                    result[result.count - 1] = last + (needsSpace(last, line) ? " " : "") + line
                } else {
                    result.append(line)
                }
            }
            previousEnd = cue.end
        }
        return result
    }

    /// Automatic captions often scroll: each subtitle starts with the last line of the one before. Those lines are kept once.
    /// Only if most of the file does it, because people do repeat themselves.
    private static func withoutRolling(_ cues: [Cue]) -> [Cue] {
        let repeats = zip(cues, cues.dropFirst()).map { $0.lines.last == $1.lines.first }
        guard cues.count > 3, repeats.filter({ $0 }).count * 3 > repeats.count * 2 else { return cues }
        return cues.enumerated().compactMap { index, cue in
            guard index > 0, repeats[index - 1] else { return cue }
            var rest = cue
            rest.lines.removeFirst()
            return rest.lines.isEmpty ? nil : rest
        }
    }

    private static func endsSentence(_ line: String) -> Bool {
        guard let last = line.last(where: { !"\"'”’»)]♪".contains($0) }) else { return true }
        return ".?!…。？！؟।".contains(last) || "♪)]".contains(line.last!)
    }

    /// Another speaker, a sound or a song.
    private static func startsAnew(_ line: String) -> Bool {
        "-–—‐♪[(".contains(line.first!) || line.hasPrefix(">>")
    }

    /// Chinese and Japanese are written without spaces.
    private static func needsSpace(_ before: String, _ after: String) -> Bool {
        func spaceless(_ character: Character?) -> Bool {
            guard let value = character?.unicodeScalars.first?.value else { return false }
            return (0x3000...0x30FF).contains(value) || (0x3400...0x9FFF).contains(value) || (0xFF00...0xFFEF).contains(value)
        }
        return !(spaceless(before.last) && spaceless(after.first))
    }
}
